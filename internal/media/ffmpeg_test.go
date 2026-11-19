package media

import (
	"errors"
	"slices"
	"testing"
	"testing/synctest"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

func TestSubmitFFmpegFrameDrainsAndRetries(t *testing.T) {
	var calls []string
	sends := 0
	err := SubmitFFmpegFrame(func() int32 {
		sends++
		calls = append(calls, "send")
		if sends == 1 {
			return 1
		}
		return 0
	}, func() error {
		calls = append(calls, "drain")
		return nil
	})
	if err != nil || !slices.Equal(calls, []string{"drain", "send", "drain", "send", "drain"}) {
		t.Fatalf("calls=%v, err=%v", calls, err)
	}
	if err := SubmitFFmpegFrame(func() int32 { return 1 }, func() error { return nil }); err == nil {
		t.Fatal("expected an error after a retry without input progress")
	}
}

func TestRejectedVideoBatchDoesNotConsumeSequence(t *testing.T) {
	w := &VideoStreamWriter{}
	p := &EncodedPacket{Width: 640, Height: 360, Codec: protocol.VideoCodecHEVC, KeyFrame: true, Payload: []byte{1}}
	rejected := errors.New("queue full")
	if _, err := w.packFrame(p, 30, 2_000_000, func([][]byte) error { return rejected }); err != rejected {
		t.Fatalf("enqueue error=%v", err)
	}
	chunks, err := w.PackFrame(p, 30, 2_000_000)
	if err != nil || len(chunks) != 2 {
		t.Fatalf("expected configuration and frame after rejection: chunks=%d, err=%v", len(chunks), err)
	}
	var parser protocol.VideoStreamParser
	validator := protocol.VideoStreamStateValidator{AllowCodecChanges: true}
	for _, chunk := range chunks {
		parser.Append(chunk)
		msg, ok, err := parser.TryRead()
		if !ok || err != nil {
			t.Fatalf("read video frame: ok=%t, err=%v", ok, err)
		}
		if err := validator.Accept(msg); err != nil {
			t.Fatal(err)
		}
	}
}

func TestStartupQueueBudgetForgetsAnEmptyQueue(t *testing.T) {
	start := time.Unix(100, 0)
	const normal = 256 * 1024
	var s captureAdmission
	if got := s.budget(start, 64*1024, 0, normal); got != 128*1024 {
		t.Fatalf("initial startup budget=%d", got)
	}
	if got := s.budget(start.Add(250*time.Millisecond), 64*1024, 256*1024, normal); got != normal {
		t.Fatalf("busy completion window budget=%d", got)
	}
	s.budget(start.Add(300*time.Millisecond), 0, 256*1024, normal)
	if got := s.budget(start.Add(310*time.Millisecond), 128*1024, 256*1024, normal); got != 128*1024 {
		t.Fatalf("new busy epoch retained stale rate: budget=%d", got)
	}
	if got := s.budget(start.Add(30*time.Second), 128*1024, 256*1024, normal); got != normal {
		t.Fatalf("post-startup budget=%d", got)
	}
}

func TestVideoQueueCongestionAfterStartup(t *testing.T) {
	start := time.Unix(100, 0)
	late := start.Add(StartupHorizon + time.Second)
	const pending, normal = 64 * 1024, 256 * 1024
	var admission captureAdmission
	admission.observe(start, 0, 0)

	bc := NewBitrateController(QualityHigh, 1920, 1080, start)
	bc.ObserveStartup(StartupWindowSample{Now: late})
	initialBitrate := bc.BitrateBps()
	if changed, _ := bc.ObserveFeedback(protocol.VideoReceiverFeedback{}, pending, 0); changed {
		t.Fatal("test backlog is below the legacy bitrate-based pressure threshold")
	}

	admission.observe(late, pending, 0)
	if got := admission.budget(late.Add(250*time.Millisecond), pending, 32*1024, normal); got != normal {
		t.Fatalf("a single slow window capped the budget: %d", got)
	}
	now := late.Add(500 * time.Millisecond)
	if got := admission.budget(now, pending, 64*1024, normal); got != 32*1024 {
		t.Fatalf("slow completion rate did not cap admission after startup: %d", got)
	}
	if pressure := admission.congestion(pending); pressure != CongestionSevere {
		t.Fatalf("persistent 500 ms queue estimate: pressure=%v", pressure)
	} else if changed, _ := bc.observeFeedback(protocol.VideoReceiverFeedback{}, pending, 0, pressure); !changed || bc.BitrateBps() >= initialBitrate {
		t.Fatal("measured pressure did not reduce bitrate after startup")
	}
	reducedBitrate := bc.BitrateBps()
	if got := admission.budget(now.Add(10*time.Millisecond), 0, 128*1024, normal); got != normal {
		t.Fatalf("draining the queue did not restore normal admission: %d", got)
	}
	for range 3 {
		bc.observeFeedback(protocol.VideoReceiverFeedback{}, 0, 0, admission.congestion(0))
	}
	if bc.BitrateBps() <= reducedBitrate {
		t.Fatal("bitrate did not recover after the queue drained")
	}
}

func TestVideoQueueStallClearsOnProgress(t *testing.T) {
	now := time.Unix(100, 0)
	const pending = 16 * 1024
	var admission captureAdmission
	admission.observe(now, pending, 0)
	admission.observe(now.Add(time.Second), pending, 0)
	if got := admission.congestion(pending); got != CongestionElevated {
		t.Fatalf("expected elevated pressure after 1 s without progress, got %v", got)
	}
	admission.observe(now.Add(2*time.Second), pending, 0)
	if got := admission.congestion(pending); got != CongestionSevere {
		t.Fatalf("expected severe pressure after 2 s without progress, got %v", got)
	}
	admission.observe(now.Add(2100*time.Millisecond), pending, 4096)
	if got := admission.congestion(pending); got != CongestionClear {
		t.Fatalf("completion failed to clear the stall, got %v", got)
	}
}

func TestSenderFeedbackUsesTransportSamplesAfterStartup(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var sample SenderTransportSample
		sender := NewSenderPipeline(&singleFrameCapture{}, &mockEncoder{}, protocol.VideoCodecH264,
			QualityHigh, 1920, 1080, SenderPipelineHooks{
				TransportSample: func() SenderTransportSample { return sample },
			})
		defer sender.Close()
		time.Sleep(StartupHorizon + time.Second)
		sample.PendingBytes = 64 * 1024
		sample.SubmittedBytes = sample.PendingBytes
		feedback := protocol.VideoReceiverFeedback{}
		sender.OnReceiverFeedback(feedback)
		initial := sender.bc.BitrateBps()
		for range 2 {
			time.Sleep(250 * time.Millisecond)
			sample.CompletedBytes += 32 * 1024
			sample.SubmittedBytes += 32 * 1024
			sender.OnReceiverFeedback(feedback)
		}
		if got := sender.bc.BitrateBps(); got >= initial {
			t.Fatalf("sender bitrate did not respond to the slow queue after startup: %d → %d", initial, got)
		}
	})
}
