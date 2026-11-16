package media

import (
	"math"
	"time"
)

// captureAdmission mirrors the Pascal startup admission window. Only
// completions measured while the queue stays busy can raise the startup cap.
type captureAdmission struct {
	start, last, windowStart, progress time.Time
	lastCompleted, windowCompleted     uint64
	rate                               uint64
	finished                           bool
}

func videoQueueBudget(bitrate uint32, constrained bool) uint64 {
	if constrained {
		return 48 * 1024
	}
	return min(512*1024, max(96*1024, uint64(bitrate)*300/8000))
}

func (s *captureAdmission) budget(now time.Time, pending, completed, normal uint64) uint64 {
	if s.finished {
		return normal
	}
	if s.start.IsZero() {
		s.start = now
	}
	if now.Before(s.last) || now.Sub(s.start) >= 30*time.Second {
		s.finished = true
		return normal
	}
	if pending == 0 || s.windowStart.IsZero() || now.Sub(s.last) > 1500*time.Millisecond || completed < s.lastCompleted {
		s.rate = 0
		s.windowStart, s.progress, s.windowCompleted = now, now, completed
		if pending == 0 {
			s.windowStart = time.Time{}
		}
	} else if now.Sub(s.last) >= time.Millisecond {
		if completed > s.lastCompleted {
			s.progress = now
		}
		if elapsed := now.Sub(s.windowStart); elapsed >= 250*time.Millisecond {
			s.rate = 0
			if bytes := completed - s.windowCompleted; bytes >= 16384 && bytes <= math.MaxUint64/1000 {
				s.rate = bytes * 1000 / uint64(elapsed.Milliseconds())
			}
			s.windowStart, s.windowCompleted = now, completed
		}
		if now.Sub(s.progress) >= time.Second {
			s.rate = 0
		}
	}
	s.last, s.lastCompleted = now, completed
	if s.rate > math.MaxUint64/350 {
		return normal
	}
	return min(normal, max(128*1024, s.rate*350/1000))
}
