package media

import (
	"context"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

type captureEventProbe struct {
	ScreenCapturer
	ready chan struct{}
	frame atomic.Bool
	reads atomic.Int64
}

func (c *captureEventProbe) CaptureEvents() <-chan struct{} { return c.ready }
func (c *captureEventProbe) Close() error                   { return nil }

func (c *captureEventProbe) CaptureFrame(context.Context) (*RawFrame, protocol.RemoteCursorState, bool, error) {
	c.reads.Add(1)
	if !c.frame.Swap(false) {
		return nil, protocol.RemoteCursorState{}, false, nil
	}
	return &RawFrame{Width: 1280, Height: 720, TimestampMs: uint64(time.Now().UnixMilli())},
		protocol.RemoteCursorState{}, true, nil
}

func (c *captureEventProbe) publish() {
	c.frame.Store(true)
	select {
	case c.ready <- struct{}{}:
	default:
	}
}

func TestCaptureEventsWakeTheSenderAndRespectTheFPSLimit(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		capture := &captureEventProbe{ready: make(chan struct{}, 1)}
		encoder := &mockEncoder{}
		sender := NewSenderPipeline(capture, encoder, protocol.VideoCodecH264,
			QualityBalanced, 1280, 720, SenderPipelineHooks{ResizeInEncoder: true})
		defer sender.Close()
		sender.Start(t.Context())
		time.Sleep(100 * time.Millisecond)
		synctest.Wait()
		if got := capture.reads.Load(); got != 1 {
			t.Fatalf("parked capture reads = %d, want 1", got)
		}

		capture.publish()
		synctest.Wait()
		if got := encoder.encodedID.Load(); got != 1 {
			t.Fatalf("notification did not wake capture immediately, got %d frames", got)
		}
		capture.publish()
		capture.publish()
		time.Sleep(32 * time.Millisecond)
		synctest.Wait()
		if got := capture.reads.Load(); got != 2 {
			t.Fatalf("notifications bypassed the 30 fps limit, got %d reads", got)
		}
		time.Sleep(2 * time.Millisecond)
		synctest.Wait()
		if got := encoder.encodedID.Load(); got != 2 {
			t.Fatalf("notification was lost during pacing, got %d frames", got)
		}
	})
}

func TestCaptureWithoutNotificationsStillPolls(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		capture := &captureEventProbe{}
		encoder := &mockEncoder{}
		sender := NewSenderPipeline(capture, encoder, protocol.VideoCodecH264,
			QualityBalanced, 1280, 720, SenderPipelineHooks{ResizeInEncoder: true})
		defer sender.Close()
		sender.Start(t.Context())
		synctest.Wait()
		capture.publish()
		time.Sleep(34 * time.Millisecond)
		synctest.Wait()
		if got := encoder.encodedID.Load(); got != 1 {
			t.Fatalf("polling did not capture the new frame, got %d frames", got)
		}
	})
}
