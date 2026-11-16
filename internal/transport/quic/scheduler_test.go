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
	defer close(release)
	video := writerFunc(func(p []byte) (int, error) {
		close(started)
		<-release
		return len(p), nil
	})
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
}
