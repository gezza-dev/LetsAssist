package windows

import (
	"testing"
	"time"

	"fyne.io/fyne/v2/test"

	"github.com/LetsAssistProject/letsassist/internal/media"
)

type blockingVideoFallback struct {
	pictures chan *media.DecodedFrame
	resume   chan struct{}
	closed   chan struct{}
}

func (f *blockingVideoFallback) Present(frame *media.DecodedFrame) {
	f.pictures <- frame
	<-f.resume
	frame.Release()
}
func (f *blockingVideoFallback) Stats() media.PresenterStats { return media.PresenterStats{} }
func (f *blockingVideoFallback) Close()                      { close(f.closed) }

func TestWindowsPresenterKeepsLatestWhileWorkerIsBusy(t *testing.T) {
	t.Run("1080p", func(t *testing.T) { testWindowsPresenterLatest(t, 1920, 1080) })
	t.Run("4K", func(t *testing.T) { testWindowsPresenterLatest(t, 3840, 2160) })
}

func testWindowsPresenterLatest(t *testing.T, width, height int) {
	t.Helper()
	app := test.NewApp()
	t.Cleanup(app.Quit)

	fallback := &blockingVideoFallback{
		pictures: make(chan *media.DecodedFrame, 3),
		resume:   make(chan struct{}, 2),
		closed:   make(chan struct{}),
	}
	p := newWinVideoPresenter(nil, fallback)
	t.Cleanup(func() {
		p.Close()
		close(fallback.resume)
		select {
		case <-fallback.closed:
		case <-time.After(5 * time.Second):
			t.Error("presenter worker did not shut down")
		}
	})
	// Use the layout of a bound software view without creating an HWND.
	p.uiQueued.Store(true)
	p.mu.Lock()
	p.view = winVideoView{width: width, height: height}
	p.mu.Unlock()

	released := make(chan uint64, 3)
	submit := func(id uint64) {
		p.Present(&media.DecodedFrame{
			Width: width, Height: height, TimestampMs: id,
			ReleaseFn: func() { released <- id },
		})
	}
	next := func() uint64 {
		t.Helper()
		select {
		case frame := <-fallback.pictures:
			return frame.TimestampMs
		case <-time.After(5 * time.Second):
			t.Fatal("no frame reached the fallback")
			return 0
		}
	}
	submit(1)
	if got := next(); got != 1 {
		t.Fatalf("first frame = %d, want 1", got)
	}
	submit(2)
	submit(3)
	if got := p.Stats().StaleFramesReplaced; got != 1 {
		t.Fatalf("frames replaced = %d, want 1", got)
	}
	fallback.resume <- struct{}{}
	if got := next(); got != 3 {
		t.Fatalf("next frame = %d, want 3", got)
	}
	p.Close()
	fallback.resume <- struct{}{}

	freed := make(map[uint64]bool)
	for range 3 {
		select {
		case id := <-released:
			if freed[id] {
				t.Fatalf("frame %d released twice", id)
			}
			freed[id] = true
		case <-time.After(5 * time.Second):
			t.Fatal("an input frame was not released")
		}
	}
}
