// Package quic implements LetsAssist's QUIC/TLS 1.3 transport over quic-go,
// maintaining 100% wire compatibility with LetsAssist 1.0.0 MsQuic peers:
// ALPN "letsassist-1.0.0", SHA-256 server-leaf channel binding, independent
// stream writers with application-level admission for background traffic,
// Tailcat 1232-byte UDP payload MTU clamping, and connection path telemetry.
package quic

import (
	"context"
	"errors"
	"io"
	"sync"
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
	laneVideo
	laneFile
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

// Each stream has an ordered writer so flow control on video or files cannot
// block control. quic-go has no MsQuic-style packet-level stream priority.
type priorityScheduler struct {
	mu             sync.Mutex
	cond           *sync.Cond
	closed         bool
	fileForeground bool

	qControl []writeJob
	qVideo   []writeJob
	qFile    []writeJob
	qDiag    []writeJob

	videoStats    VideoSendStats
	videoProgress chan struct{}
	controlStats  ControlSendStats
	pendingFile   uint64

	wg sync.WaitGroup
}

func newPriorityScheduler() *priorityScheduler {
	s := &priorityScheduler{videoProgress: make(chan struct{}, 1)}
	s.cond = sync.NewCond(&s.mu)
	for _, lane := range []writeLane{laneControl, laneVideo, laneFile} {
		s.wg.Add(1)
		go s.run(lane)
	}
	return s
}

func (s *priorityScheduler) setFileForeground(fg bool) {
	s.mu.Lock()
	s.fileForeground = fg
	s.cond.Broadcast()
	s.mu.Unlock()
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
	s.cond.Broadcast()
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
	s.cond.Broadcast()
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
	s.cond.Broadcast()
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
	s.qFile = append(s.qFile, writeJob{writer: w, data: payload, lane: laneFile})
	s.cond.Broadcast()
	s.mu.Unlock()
	return nil
}

func popJob(queue *[]writeJob) (writeJob, bool) {
	if len(*queue) == 0 {
		return writeJob{}, false
	}
	job := (*queue)[0]
	(*queue)[0] = writeJob{}
	*queue = (*queue)[1:]
	return job, true
}

func (s *priorityScheduler) popLocked(lane writeLane) (writeJob, bool) {
	switch lane {
	case laneControl:
		if job, ok := popJob(&s.qControl); ok {
			return job, true
		}
		return popJob(&s.qDiag)
	case laneVideo:
		return popJob(&s.qVideo)
	case laneFile:
		if s.fileForeground || len(s.qVideo) == 0 {
			return popJob(&s.qFile)
		}
	}
	return writeJob{}, false
}

func (s *priorityScheduler) run(lane writeLane) {
	defer s.wg.Done()
	for {
		s.mu.Lock()
		for !s.closed {
			if job, ok := s.popLocked(lane); ok {
				s.cond.Broadcast()
				s.mu.Unlock()
				written, err := job.writer.Write(job.data)
				if err == nil && written != len(job.data) {
					err = io.ErrShortWrite
				}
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
					s.notifyVideoProgress()
				case laneFile:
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

func (s *priorityScheduler) notifyVideoProgress() {
	select {
	case s.videoProgress <- struct{}{}:
	default:
	}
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
	if len(s.qVideo) > 0 {
		s.notifyVideoProgress()
	}
	s.qVideo = nil
	s.cond.Broadcast()
	s.mu.Unlock()
}

func (s *priorityScheduler) close() {
	s.mu.Lock()
	if !s.closed {
		s.closed = true
		for _, q := range [][]writeJob{s.qControl, s.qDiag, s.qVideo, s.qFile} {
			for _, job := range q {
				clear(job.data)
				if job.errCh != nil {
					job.errCh <- ErrTransportClosed
				}
			}
		}
		s.videoStats.CanceledSends += uint64(len(s.qVideo))
		s.qControl, s.qDiag, s.qVideo, s.qFile = nil, nil, nil, nil
		s.videoStats.PendingBytes = 0
		s.videoStats.PendingSends = 0
		s.pendingFile = 0
		s.controlStats.PendingBytes = 0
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
