package media

import (
	"context"
	"errors"
	"fmt"
	"sync"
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

type recordedEncode struct {
	keyFrame bool
	at       time.Time
}

type recordingEncoder struct {
	mockEncoder
	mu    sync.Mutex
	calls []recordedEncode
}

func (e *recordingEncoder) Encode(frame *RawFrame, forceKeyFrame bool) (*EncodedPacket, error) {
	pkt, err := e.mockEncoder.Encode(frame, forceKeyFrame)
	e.mu.Lock()
	e.calls = append(e.calls, recordedEncode{keyFrame: forceKeyFrame, at: time.Now()})
	e.mu.Unlock()
	return pkt, err
}

func (e *recordingEncoder) snapshot() []recordedEncode {
	e.mu.Lock()
	defer e.mu.Unlock()
	return append([]recordedEncode(nil), e.calls...)
}

func TestStaticDesktopRefinementSendsPFramesNotKeyFrames(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		capture := &captureEventProbe{ready: make(chan struct{}, 1)}
		encoder := &recordingEncoder{}
		sender := NewSenderPipeline(capture, encoder, protocol.VideoCodecH264,
			QualityBalanced, 1280, 720, SenderPipelineHooks{ResizeInEncoder: true})
		defer sender.Close()
		sender.Start(t.Context())
		synctest.Wait()

		// Publish one initial frame (encoded as keyframe due to initial configure).
		capture.publish()
		synctest.Wait()
		if got := len(encoder.snapshot()); got != 1 {
			t.Fatalf("initial encoded count = %d, want 1", got)
		}
		if !encoder.snapshot()[0].keyFrame {
			t.Fatal("expected initial frame to be encoded as keyframe")
		}

		// Two healthy idle feedback samples >= 1.5s after motion arm initial static refinement (3 frames).
		time.Sleep(1600 * time.Millisecond)
		sender.OnReceiverFeedback(protocol.VideoReceiverFeedback{})
		time.Sleep(500 * time.Millisecond)
		sender.OnReceiverFeedback(protocol.VideoReceiverFeedback{})
		synctest.Wait()

		// Let all 3 refinement refreshes run (250ms cadence).
		time.Sleep(1 * time.Second)
		synctest.Wait()

		calls := encoder.snapshot()
		if len(calls) != 4 {
			t.Fatalf("expected 1 initial keyframe + 3 refinement P-frames, got %d encodes: %+v", len(calls), calls)
		}
		for i := 1; i < len(calls); i++ {
			if calls[i].keyFrame {
				t.Fatalf("refinement frame %d forced a keyframe; want P-frame", i)
			}
			if i > 1 {
				gap := calls[i].at.Sub(calls[i-1].at)
				if gap < 250*time.Millisecond {
					t.Fatalf("refinement frame %d spaced by %v, want >= 250ms", i, gap)
				}
			}
		}
	})
}

type failingCapturer struct {
	ScreenCapturer
	err error
}

func (f *failingCapturer) Close() error { return nil }
func (f *failingCapturer) CaptureFrame(context.Context) (*RawFrame, protocol.RemoteCursorState, bool, error) {
	return nil, protocol.RemoteCursorState{}, false, f.err
}

func TestFatalCaptureStoppedReportsErrorWithoutOutputControlledCapture(t *testing.T) {
	errCh := make(chan error, 1)
	sender := NewSenderPipeline(
		&failingCapturer{err: fmt.Errorf("linux: Wayland capture stream error: %w", ErrCaptureStopped)},
		&mockEncoder{}, protocol.VideoCodecH264, QualityHigh, 1280, 720,
		SenderPipelineHooks{
			ResizeInEncoder: true,
			OnError:         func(err error) { errCh <- err },
		},
	)
	defer sender.Close()
	sender.Start(t.Context())
	select {
	case err := <-errCh:
		if !errors.Is(err, ErrCaptureStopped) {
			t.Fatalf("expected ErrCaptureStopped, got %v", err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("captureLoop swallowed fatal ErrCaptureStopped instead of reporting OnError")
	}
}
