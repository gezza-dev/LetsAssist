package media

import (
	"errors"
	"slices"
	"testing"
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
