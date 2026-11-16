package quic

import (
	"context"
	"io"
	"testing"
	"time"
)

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
