// Package quic implements LetsAssist's QUIC/TLS 1.3 transport over quic-go,
// maintaining 100% wire compatibility with LetsAssist 1.0.0 MsQuic peers:
// ALPN "letsassist-1.0.0", SHA-256 server-leaf channel binding, priority
// stream scheduling (Control > File FG > Video > File BG > Diagnostics),
// Tailcat 1232-byte UDP payload MTU clamping, and connection path telemetry.
package quic

import (
	"context"
	"errors"
	"io"
	"sync"
	"sync/atomic"
	"time"
)

const (
	MaxPendingVideoBytes    = 16 * 1024 * 1024
	MaxPendingVideoSends    = 64
	MaxPendingFileBytes     = 8 * 1024 * 1024
	DiagnosticPendingVidCap = 512 * 1024
)

var (
	ErrTransportClosed    = errors.New("quic transport closed")
	ErrVideoBackpressure  = errors.New("quic video backpressure limit reached")
	ErrFileBackpressure   = errors.New("quic file backpressure limit reached")
	ErrDiagnosticDeferred = errors.New("quic diagnostic send deferred under load")
)

type writeLane uint8

const (
	laneControl writeLane = iota
	laneFileFG
	laneVideo
	laneFileBG
	laneDiagnostic
)

type writeJob struct {
	writer io.Writer
	data   []byte
	lane   writeLane
	errCh  chan error // optional synchronous completion notification
}

// VideoSendStats mirrors TVideoTransportSendStatistics from MsQuicTransport.pas.
type VideoSendStats struct {
	PendingBytes        uint64
	PendingSends        int
	SubmittedBytes      uint64
	SubmittedSends      uint64
	CompletedBytes      uint64
	CompletedSends      uint64
	CanceledSends       uint64
	MaximumPendingBytes uint64
	MaximumPendingSends int
}

// ControlSendStats mirrors TControlTransportStatistics from MsQuicTransport.pas.
type ControlSendStats struct {
	PendingBytes        uint64
	SubmittedBytes      uint64
	CompletedBytes      uint64
	MaximumPendingBytes uint64
	FailedSends         uint64
	DiagnosticDeferrals uint64
}

// priorityScheduler serializes outgoing stream writes in strict priority order
// so high-frequency input/control frames never sit behind large video keyframes
// or background file chunks when pacing into the underlying QUIC send window.
type priorityScheduler struct {
	mu             sync.Mutex
	cond           *sync.Cond
	closed         bool
	fileForeground atomic.Bool

	qControl []writeJob
	qFileFG  []writeJob
	qVideo   []writeJob
	qFileBG  []writeJob
	qDiag    []writeJob

	videoStats   VideoSendStats
	controlStats ControlSendStats
	pendingFile  uint64

	wg sync.WaitGroup
}

func newPriorityScheduler() *priorityScheduler {
	s := &priorityScheduler{}
	s.cond = sync.NewCond(&s.mu)
	s.wg.Add(1)
	go s.run()
	return s
}

func (s *priorityScheduler) setFileForeground(fg bool) {
	s.fileForeground.Store(fg)
}

func (s *priorityScheduler) enqueueControl(ctx context.Context, w io.Writer, data []byte, syncWait bool) error {
	payload := append([]byte(nil), data...)
	var errCh chan error
	if syncWait {
		errCh = make(chan error, 1)
	}
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return ErrTransportClosed
	}
	n := uint64(len(payload))
	s.controlStats.PendingBytes += n
	s.controlStats.SubmittedBytes += n
	if s.controlStats.PendingBytes > s.controlStats.MaximumPendingBytes {
		s.controlStats.MaximumPendingBytes = s.controlStats.PendingBytes
	}
	s.qControl = append(s.qControl, writeJob{writer: w, data: payload, lane: laneControl, errCh: errCh})
	s.cond.Signal()
	s.mu.Unlock()
	if errCh != nil {
		select {
		case err := <-errCh:
			return err
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	return nil
}

func (s *priorityScheduler) enqueueDiagnostic(w io.Writer, data []byte) error {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return ErrTransportClosed
	}
	if s.controlStats.PendingBytes > 0 || s.videoStats.PendingBytes > DiagnosticPendingVidCap || len(s.qDiag) >= 8 {
		s.controlStats.DiagnosticDeferrals++
		s.mu.Unlock()
		return ErrDiagnosticDeferred
	}
	payload := append([]byte(nil), data...)
	n := uint64(len(payload))
	s.controlStats.PendingBytes += n
	s.controlStats.SubmittedBytes += n
	s.qDiag = append(s.qDiag, writeJob{writer: w, data: payload, lane: laneDiagnostic})
	s.cond.Signal()
	s.mu.Unlock()
	return nil
}

func (s *priorityScheduler) enqueueVideo(w io.Writer, data []byte) error {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return ErrTransportClosed
	}
	n := uint64(len(data))
	if s.videoStats.PendingSends >= MaxPendingVideoSends || s.videoStats.PendingBytes+n > MaxPendingVideoBytes {
		s.mu.Unlock()
		return ErrVideoBackpressure
	}
	payload := append([]byte(nil), data...)
	s.videoStats.PendingSends++
	s.videoStats.PendingBytes += n
	s.videoStats.SubmittedSends++
	s.videoStats.SubmittedBytes += n
	if s.videoStats.PendingBytes > s.videoStats.MaximumPendingBytes {
		s.videoStats.MaximumPendingBytes = s.videoStats.PendingBytes
	}
	if s.videoStats.PendingSends > s.videoStats.MaximumPendingSends {
		s.videoStats.MaximumPendingSends = s.videoStats.PendingSends
	}
	s.qVideo = append(s.qVideo, writeJob{writer: w, data: payload, lane: laneVideo})
	s.cond.Signal()
	s.mu.Unlock()
	return nil
}

func (s *priorityScheduler) enqueueFile(w io.Writer, data []byte) error {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return ErrTransportClosed
	}
	n := uint64(len(data))
	if s.pendingFile+n > MaxPendingFileBytes {
		s.mu.Unlock()
		return ErrFileBackpressure
	}
	payload := append([]byte(nil), data...)
	s.pendingFile += n
	if s.fileForeground.Load() {
		s.qFileFG = append(s.qFileFG, writeJob{writer: w, data: payload, lane: laneFileFG})
	} else {
		s.qFileBG = append(s.qFileBG, writeJob{writer: w, data: payload, lane: laneFileBG})
	}
	s.cond.Signal()
	s.mu.Unlock()
	return nil
}

func (s *priorityScheduler) popLocked() (writeJob, bool) {
	pop := func(q *[]writeJob) (writeJob, bool) {
		if len(*q) == 0 {
			return writeJob{}, false
		}
		j := (*q)[0]
		(*q)[0] = writeJob{}
		*q = (*q)[1:]
		return j, true
	}
	if j, ok := pop(&s.qControl); ok {
		return j, true
	}
	if j, ok := pop(&s.qFileFG); ok {
		return j, true
	}
	if j, ok := pop(&s.qVideo); ok {
		return j, true
	}
	if j, ok := pop(&s.qFileBG); ok {
		return j, true
	}
	if j, ok := pop(&s.qDiag); ok {
		return j, true
	}
	return writeJob{}, false
}

func (s *priorityScheduler) run() {
	defer s.wg.Done()
	for {
		s.mu.Lock()
		for !s.closed {
			if job, ok := s.popLocked(); ok {
				s.mu.Unlock()
				_, err := job.writer.Write(job.data)
				n := uint64(len(job.data))
				clear(job.data)

				s.mu.Lock()
				switch job.lane {
				case laneControl, laneDiagnostic:
					if s.controlStats.PendingBytes >= n {
						s.controlStats.PendingBytes -= n
					} else {
						s.controlStats.PendingBytes = 0
					}
					if err != nil {
						s.controlStats.FailedSends++
					} else {
						s.controlStats.CompletedBytes += n
					}
				case laneVideo:
					if s.videoStats.PendingSends > 0 {
						s.videoStats.PendingSends--
					}
					if s.videoStats.PendingBytes >= n {
						s.videoStats.PendingBytes -= n
					} else {
						s.videoStats.PendingBytes = 0
					}
					if err != nil {
						s.videoStats.CanceledSends++
					} else {
						s.videoStats.CompletedSends++
						s.videoStats.CompletedBytes += n
					}
				case laneFileFG, laneFileBG:
					if s.pendingFile >= n {
						s.pendingFile -= n
					} else {
						s.pendingFile = 0
					}
				}
				s.mu.Unlock()
				if job.errCh != nil {
					job.errCh <- err
				}
				s.mu.Lock()
				continue
			}
			s.cond.Wait()
		}
		// Drain remaining queued jobs on close.
		for {
			job, ok := s.popLocked()
			if !ok {
				break
			}
			clear(job.data)
			if job.errCh != nil {
				job.errCh <- ErrTransportClosed
			}
		}
		s.videoStats.PendingBytes = 0
		s.videoStats.PendingSends = 0
		s.controlStats.PendingBytes = 0
		s.pendingFile = 0
		s.mu.Unlock()
		return
	}
}

func (s *priorityScheduler) snapshotVideo() VideoSendStats {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.videoStats
}

func (s *priorityScheduler) snapshotControl() ControlSendStats {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.controlStats
}

func (s *priorityScheduler) pendingVideoBytes() uint64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.videoStats.PendingBytes
}

func (s *priorityScheduler) resetVideoQueue() {
	s.mu.Lock()
	for _, job := range s.qVideo {
		n := uint64(len(job.data))
		if s.videoStats.PendingBytes >= n {
			s.videoStats.PendingBytes -= n
		}
		if s.videoStats.PendingSends > 0 {
			s.videoStats.PendingSends--
		}
		s.videoStats.CanceledSends++
		clear(job.data)
	}
	s.qVideo = nil
	s.mu.Unlock()
}

func (s *priorityScheduler) close() {
	s.mu.Lock()
	if !s.closed {
		s.closed = true
		s.cond.Broadcast()
	}
	s.mu.Unlock()
	done := make(chan struct{})
	go func() {
		s.wg.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
	}
}
