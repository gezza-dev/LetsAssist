package media

import (
	"math"
	"time"
)

// captureAdmission samples local QUIC write completions while video is queued.
// A drained queue ends the measurement epoch.
type captureAdmission struct {
	start, last, windowStart, progress time.Time
	lastCompleted, windowCompleted     uint64
	rate                               uint64
	elevatedWindows, severeWindows     int
	stalled                            time.Duration
}

func videoQueueBudget(bitrate uint32, constrained bool) uint64 {
	if constrained {
		return 48 * 1024
	}
	return min(512*1024, max(96*1024, uint64(bitrate)*300/8000))
}

func (s *captureAdmission) observe(now time.Time, pending, completed uint64) {
	if s.start.IsZero() {
		s.start = now
	}
	if now.Before(s.last) {
		return
	}
	if pending == 0 || s.windowStart.IsZero() || now.Sub(s.last) > StartupMaxWindowGap || completed < s.lastCompleted {
		s.rate = 0
		s.elevatedWindows, s.severeWindows, s.stalled = 0, 0, 0
		s.windowStart, s.progress, s.windowCompleted = now, now, completed
		if pending == 0 {
			s.windowStart = time.Time{}
		}
	} else {
		if completed > s.lastCompleted {
			s.progress = now
		}
		s.stalled = now.Sub(s.progress)
		if elapsed := now.Sub(s.windowStart); elapsed >= 250*time.Millisecond {
			s.rate = 0
			if bytes := completed - s.windowCompleted; (bytes >= StartupMinSentBytes || (bytes > 0 && pending >= StartupMinSentBytes)) && bytes <= math.MaxUint64/1000 {
				s.rate = bytes * 1000 / uint64(elapsed.Milliseconds())
			}
			delayMs := s.delayMs(pending)
			s.elevatedWindows = consecutiveSlowWindows(s.elevatedWindows, delayMs >= StartupGoodPendingMs)
			s.severeWindows = consecutiveSlowWindows(s.severeWindows, delayMs >= StartupBadPendingMs)
			s.windowStart, s.windowCompleted = now, completed
		}
		if s.stalled >= time.Second {
			s.rate = 0
		}
	}
	s.last, s.lastCompleted = now, completed
}

func consecutiveSlowWindows(previous int, slow bool) int {
	if !slow {
		return 0
	}
	return min(previous+1, 2)
}

func (s *captureAdmission) delayMs(pending uint64) uint64 {
	if s.rate == 0 || pending > math.MaxUint64/1000 {
		return 0
	}
	return pending * 1000 / s.rate
}

func (s *captureAdmission) congestion(pending uint64) CongestionLevel {
	if pending == 0 {
		return CongestionClear
	}
	delayMs := s.delayMs(pending)
	switch {
	case s.stalled >= 2*time.Second, s.severeWindows >= 2 && delayMs >= StartupBadPendingMs:
		return CongestionSevere
	case s.stalled >= time.Second, s.elevatedWindows >= 2 && delayMs >= StartupGoodPendingMs:
		return CongestionElevated
	default:
		return CongestionClear
	}
}

func (s *captureAdmission) budget(now time.Time, pending, completed, normal uint64) uint64 {
	s.observe(now, pending, completed)
	if s.congestion(pending) != CongestionClear {
		// Keep only a short queue under sustained pressure. A full keyframe
		// of any size can still be submitted when the queue drains.
		target := min(s.rate, math.MaxUint64/StartupGoodPendingMs) * StartupGoodPendingMs / 1000
		return min(normal, max(32*1024, target))
	}
	if now.Sub(s.start) >= StartupHorizon {
		return normal
	}
	if s.rate > math.MaxUint64/350 {
		return normal
	}
	return min(normal, max(128*1024, s.rate*350/1000))
}
