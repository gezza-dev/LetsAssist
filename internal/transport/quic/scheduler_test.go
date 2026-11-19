package quic

import (
	"context"
	"errors"
	"io"
	"testing"
	"testing/synctest"
	"time"
)

func TestFileChunkWaitsForQueueSpace(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		s := newPriorityScheduler()
		defer s.close()
		release := make(chan struct{})
		released := false
		defer func() {
			if !released {
				close(release)
			}
		}()
		writer := writerFunc(func(p []byte) (int, error) {
			<-release
			return len(p), nil
		})
		ctx := t.Context()
		if err := s.enqueueFile(ctx, writer, make([]byte, MaxPendingFileBytes-fileSignalingReserve), true); err != nil {
			t.Fatal(err)
		}
		waiting, cancel := context.WithCancel(ctx)
		defer cancel()
		result := make(chan error, 1)
		go func() { result <- s.enqueueFile(waiting, io.Discard, []byte("chunk"), true) }()
		synctest.Wait()
		if len(result) != 0 {
			t.Fatal("chunk returned while its queue was full")
		}
		if err := s.enqueueFile(ctx, io.Discard, []byte("ack"), false); err != nil {
			t.Fatalf("full chunk queue blocked file signaling: %v", err)
		}
		if err := s.enqueueControl(ctx, io.Discard, []byte("control"), true); err != nil {
			t.Fatalf("full chunk queue blocked control: %v", err)
		}
		cancel()
		if err := <-result; !errors.Is(err, context.Canceled) {
			t.Fatalf("waiting chunk error = %v, want context.Canceled", err)
		}
		go func() { result <- s.enqueueFile(ctx, io.Discard, []byte("next chunk"), true) }()
		synctest.Wait()
		close(release)
		released = true
		if err := <-result; err != nil {
			t.Fatalf("waiting chunk failed after queue drained: %v", err)
		}
	})
}

type writerFunc func([]byte) (int, error)

func (w writerFunc) Write(p []byte) (int, error) { return w(p) }

func TestBackpressuredVideoDoesNotBlockControl(t *testing.T) {
	s := newPriorityScheduler()
	defer s.close()
	started, release := make(chan struct{}), make(chan struct{})
	video := writerFunc(func(p []byte) (int, error) {
		close(started)
		<-release
		return len(p), nil
	})
	defer func() {
		select {
		case <-release:
		default:
			close(release)
		}
	}()
	if err := s.enqueueVideo(video, []byte("video")); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	select {
	case <-started:
	case <-ctx.Done():
		t.Fatal("video writer did not start")
	}
	if err := s.enqueueControl(ctx, io.Discard, []byte("control"), true); err != nil {
		t.Fatalf("blocked video stalled control: %v", err)
	}
	if got := s.snapshotVideo(); got.PendingSends != 1 || got.CompletedSends != 0 {
		t.Fatalf("video counters while Write is blocked: %+v", got)
	}
	select {
	case <-s.videoProgress:
		t.Fatal("video progress signalled before space was available")
	default:
	}
	close(release)
	select {
	case <-s.videoProgress:
	case <-ctx.Done():
		t.Fatal("video completion did not signal queue progress")
	}
	if got := s.snapshotVideo(); got.PendingSends != 0 || got.PendingBytes != 0 || got.CompletedSends != 1 {
		t.Fatalf("video counters after progress signal: %+v", got)
	}
}

func TestBulkWritePriorityAndBoundedWait(t *testing.T) {
	for _, tc := range []struct {
		name       string
		foreground bool
	}{
		{name: "video before background file"},
		{name: "foreground file before video", foreground: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				s := newPriorityScheduler()
				defer s.close()
				s.setFileForeground(tc.foreground)
				enqueueFile := func(w io.Writer, data []byte) error {
					return s.enqueueFile(t.Context(), w, data, true)
				}
				enqueueHigh, enqueueLow := s.enqueueVideo, enqueueFile
				wait := backgroundFileWait
				if tc.foreground {
					enqueueHigh, enqueueLow = enqueueLow, enqueueHigh
					wait = foregroundVideoWait
				}
				release := make(chan struct{})
				unblocked := false
				defer func() {
					if !unblocked {
						close(release)
					}
				}()
				if err := enqueueHigh(writerFunc(func(p []byte) (int, error) {
					<-release
					return len(p), nil
				}), []byte{1}); err != nil {
					t.Fatal(err)
				}
				synctest.Wait() // The higher-priority queue is empty, but its write is still active.
				chunks := make(chan int, 2)
				if err := enqueueLow(writerFunc(func(p []byte) (int, error) {
					chunks <- len(p)
					return len(p), nil
				}), make([]byte, 2*bulkWriteQuantum)); err != nil {
					t.Fatal(err)
				}
				synctest.Wait()
				if err := s.enqueueControl(t.Context(), io.Discard, []byte("control"), true); err != nil {
					t.Fatal(err)
				}
				time.Sleep(wait - time.Millisecond)
				synctest.Wait()
				if len(chunks) != 0 {
					t.Fatal("lower-priority write passed an active higher-priority stream")
				}
				time.Sleep(time.Millisecond)
				synctest.Wait()
				if len(chunks) != 1 || <-chunks != bulkWriteQuantum {
					t.Fatal("lower-priority stream did not get exactly one write quantum at its deadline")
				}
				if tc.foreground {
					if got := s.snapshotVideo(); got.PendingBytes != bulkWriteQuantum ||
						got.CompletedBytes != bulkWriteQuantum || got.PendingSends != 1 || got.CompletedSends != 0 {
						t.Fatalf("partial video write counters: %+v", got)
					}
				}
				close(release)
				unblocked = true
				synctest.Wait()
				if len(chunks) != 1 || <-chunks != bulkWriteQuantum {
					t.Fatal("lower-priority stream did not resume immediately once the higher-priority write ended")
				}
			})
		})
	}
}

func TestBulkWritePriorityYieldsAfterHigherPriorityBurst(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		s := newPriorityScheduler()
		defer s.close()
		allowChunk := make(chan struct{}, backgroundVideoBurst/bulkWriteQuantum)
		defer close(allowChunk)
		if err := s.enqueueVideo(writerFunc(func(p []byte) (int, error) {
			<-allowChunk
			return len(p), nil
		}), make([]byte, backgroundVideoBurst+1)); err != nil {
			t.Fatal(err)
		}
		synctest.Wait()
		fileStarted := make(chan struct{})
		if err := s.enqueueFile(t.Context(), writerFunc(func(p []byte) (int, error) {
			close(fileStarted)
			return len(p), nil
		}), []byte{1}, true); err != nil {
			t.Fatal(err)
		}
		synctest.Wait()
		for range cap(allowChunk) {
			allowChunk <- struct{}{}
		}
		synctest.Wait()
		select {
		case <-fileStarted:
		default:
			t.Fatal("background file still blocked after video wrote its burst")
		}
	})
}
