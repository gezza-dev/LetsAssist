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
	fileSignalingReserve    = 256 * 1024

	bulkWriteQuantum     = 32 * 1024
	foregroundVideoWait  = 40 * time.Millisecond
	foregroundFileBurst  = 2 * bulkWriteQuantum
	backgroundFileWait   = 150 * time.Millisecond
	backgroundVideoBurst = 8 * bulkWriteQuantum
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
	CompletedBytes      uint64 // Bytes accepted by the local stream writer, including partial sends.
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
	controlWriting bool

	qControl []writeJob
	qVideo   []writeJob
	qFile    []writeJob
	qDiag    []writeJob

	videoStats    VideoSendStats
	videoProgress chan struct{}
	controlStats  ControlSendStats
	pendingFile   uint64
	fileWritten   uint64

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

func (s *priorityScheduler) enqueueFile(ctx context.Context, w io.Writer, data []byte, chunk bool) error {
	n := uint64(len(data))
	limit := uint64(MaxPendingFileBytes)
	if chunk {
		// Leave space for acknowledgments and other file messages when
		// both peers are uploading. The receive worker must not wait for
		// the outgoing chunks to drain before it can acknowledge a chunk.
		limit -= fileSignalingReserve
	}
	if n > limit {
		return ErrFileBackpressure
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if chunk && !s.closed && ctx.Err() == nil && s.pendingFile+n > limit {
		stop := context.AfterFunc(ctx, func() {
			s.mu.Lock()
			s.cond.Broadcast()
			s.mu.Unlock()
		})
		defer stop()
		for !s.closed && ctx.Err() == nil && s.pendingFile+n > limit {
			s.cond.Wait()
		}
	}
	if s.closed {
		return ErrTransportClosed
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	if s.pendingFile+n > limit {
		return ErrFileBackpressure
	}
	payload := append([]byte(nil), data...)
	s.pendingFile += n
	s.qFile = append(s.qFile, writeJob{writer: w, data: payload, lane: laneFile})
	s.cond.Broadcast()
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
		if len(s.qVideo) != 0 && s.waitForBulkTurnLocked(lane) {
			return popJob(&s.qVideo)
		}
	case laneFile:
		if len(s.qFile) != 0 && s.waitForBulkTurnLocked(lane) {
			return popJob(&s.qFile)
		}
	}
	return writeJob{}, false
}

func (s *priorityScheduler) higherBulkProgress(lane writeLane) (pending bool, written uint64) {
	if lane == laneVideo {
		return s.fileForeground && s.pendingFile != 0, s.fileWritten
	}
	return !s.fileForeground && s.videoStats.PendingSends != 0, s.videoStats.CompletedBytes
}

// Keep stream writers independent and give the higher-priority stream first
// use of the connection. Allow a lower-priority quantum after a bulk burst,
// or after a bounded wait if the higher-priority stream is flow-controlled.
func (s *priorityScheduler) waitForBulkTurnLocked(lane writeLane) bool {
	pending, start := s.higherBulkProgress(lane)
	if s.closed || (!s.controlWriting && len(s.qControl) == 0 && !pending) {
		return !s.closed
	}
	wait, burst := foregroundVideoWait, uint64(foregroundFileBurst)
	if lane == laneFile {
		// Background transfers can wait longer to leave room for video.
		wait, burst = backgroundFileWait, backgroundVideoBurst
	}
	deadline := time.Now().Add(wait)
	timer := time.AfterFunc(wait, func() {
		s.mu.Lock()
		s.cond.Broadcast()
		s.mu.Unlock()
	})
	defer timer.Stop()
	for !s.closed && time.Now().Before(deadline) {
		pending, written := s.higherBulkProgress(lane)
		if !s.controlWriting && len(s.qControl) == 0 && (!pending || written-start >= burst) {
			break
		}
		s.cond.Wait()
	}
	return !s.closed
}

func (s *priorityScheduler) write(job writeJob) (int, error) {
	if job.lane == laneControl || job.lane == laneDiagnostic {
		n, err := job.writer.Write(job.data)
		if err == nil && n != len(job.data) {
			err = io.ErrShortWrite
		}
		return n, err
	}
	written := 0
	for written < len(job.data) {
		chunk := job.data[written:min(written+bulkWriteQuantum, len(job.data))]
		n, err := job.writer.Write(chunk)
		written += n
		if err == nil && n != len(chunk) {
			err = io.ErrShortWrite
		}
		s.mu.Lock()
		if job.lane == laneVideo {
			s.videoStats.PendingBytes -= min(s.videoStats.PendingBytes, uint64(n))
			s.videoStats.CompletedBytes += uint64(n)
		} else {
			s.pendingFile -= min(s.pendingFile, uint64(n))
			s.fileWritten += uint64(n)
		}
		if err != nil || written == len(job.data) {
			s.mu.Unlock()
			return written, err
		}
		if job.lane == laneVideo {
			s.notifyVideoProgress()
		}
		s.cond.Broadcast()
		canWrite := s.waitForBulkTurnLocked(job.lane)
		s.mu.Unlock()
		if !canWrite {
			return written, ErrTransportClosed
		}
	}
	return written, nil
}

func (s *priorityScheduler) run(lane writeLane) {
	defer s.wg.Done()
	for {
		s.mu.Lock()
		for !s.closed {
			if job, ok := s.popLocked(lane); ok {
				if job.lane == laneControl {
					s.controlWriting = true
				}
				s.mu.Unlock()
				written, err := s.write(job)
				n := uint64(len(job.data))
				clear(job.data)

				s.mu.Lock()
				switch job.lane {
				case laneControl, laneDiagnostic:
					s.controlWriting = false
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
					s.videoStats.PendingBytes -= min(s.videoStats.PendingBytes, n-uint64(written))
					if err != nil {
						s.videoStats.CanceledSends++
					} else {
						s.videoStats.CompletedSends++
					}
					s.notifyVideoProgress()
				case laneFile:
					s.pendingFile -= min(s.pendingFile, n-uint64(written))
				}
				s.cond.Broadcast()
				s.mu.Unlock()
				if job.errCh != nil {
					job.errCh <- err
				}
				s.mu.Lock()
				continue
			}
			if s.closed {
				break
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
