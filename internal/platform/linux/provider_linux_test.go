package linux

import (
	"bytes"
	"context"
	"errors"
	"testing"

	"github.com/LetsAssistProject/letsassist/internal/media"
)

func TestWaylandCaptureRequiresDesktopConsent(t *testing.T) {
	t.Setenv("LETSASSIST_LINUX_BACKEND", "")
	t.Setenv("XDG_SESSION_TYPE", "wayland")
	provider := NewProvider()
	defer provider.EndDesktopSession()
	if !provider.RequiresDesktopConsent() {
		t.Fatal("Wayland should defer startup capture until the desktop portal grants consent")
	}
	if capture, err := provider.NewCapturer(); capture != nil || err == nil {
		t.Fatal("capture should fail before Wayland desktop consent, even with an XWayland display")
	}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if err := provider.PrepareDesktopSession(ctx, nil); !errors.Is(err, context.Canceled) {
		t.Fatalf("preparing with a closed transport: %v", err)
	}
}

func TestReadWaylandFramesWithSameDimensions(t *testing.T) {
	const width, height = 4, 2
	const size = width * height * 4
	first := bytes.Repeat([]byte{0x11}, size)
	second := bytes.Repeat([]byte{0x22}, size)
	frames := [][]byte{first, second}
	var next int
	read := func(dst []byte) (int64, uint32, uint32, uint64) {
		if next == len(frames) {
			return 0, 0, 0, 0
		}
		timestamp := uint64(100 + next*16)
		if len(dst) >= size {
			copy(dst, frames[next])
			next++
		}
		return size, width, height, timestamp
	}

	var retained *media.RawFrame
	for i, want := range frames {
		frame, err := readWaylandFrame(read)
		if err != nil || frame == nil {
			t.Fatalf("frame %d missing: %v", i, err)
		}
		if frame.Width != width || frame.Height != height || frame.BGRAStride != width*4 ||
			frame.TimestampMs != uint64(100+i*16) || !bytes.Equal(frame.BGRA, want) {
			t.Fatalf("unexpected metadata or pixels for frame %d", i)
		}
		if i == 0 {
			retained = frame
		}
	}
	if !bytes.Equal(retained.BGRA, first) {
		t.Fatalf("reading the second frame overwrote the first frame")
	}
	if frame, err := readWaylandFrame(read); frame != nil || err != nil {
		t.Fatalf("empty mailbox returned frame %v, error %v", frame, err)
	}
}

func TestReadWaylandFrameGrowsWhenResolutionChangesBeforeCopy(t *testing.T) {
	const width, height = 8, 4
	const size = width * height * 4
	pixels := bytes.Repeat([]byte{0x33}, size)
	frame, err := readWaylandFrame(func(dst []byte) (int64, uint32, uint32, uint64) {
		if len(dst) == 0 {
			return 32, 4, 2, 100
		}
		if len(dst) >= size {
			copy(dst, pixels)
		}
		return size, width, height, 116
	})
	if err != nil || frame == nil {
		t.Fatalf("resized frame missing: %v", err)
	}
	if frame.Width != width || frame.Height != height || frame.TimestampMs != 116 || !bytes.Equal(frame.BGRA, pixels) {
		t.Fatal("unexpected resized frame")
	}
}
