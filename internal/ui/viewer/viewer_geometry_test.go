package viewer

import (
	"math"
	"testing"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/test"
)

func TestViewerOpensAtFirstFrameAspectAndKeepsManualSize(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	r := NewRemoteSessionWindow(app, "Remote", false, RemoteSessionActions{})
	defer r.Close()
	r.WaitForVideo(fyne.NewSize(1600, 1000))
	if r.win != nil {
		t.Fatal("viewer opened before the first frame")
	}
	r.onVideoFrame(1920, 1200)
	want := fyne.NewSize(1280, 800)
	if r.win == nil || r.win.Padded() || r.win.Canvas().Size() != want {
		t.Fatalf("expected unpadded initial canvas %v, got %v", want, r.content.Size())
	}
	if pos, size := r.video.viewportBounds(want); !pos.IsZero() || size != want {
		t.Fatalf("initial image does not fill the canvas: %v %v", pos, size)
	}

	manual := fyne.NewSize(850, 600)
	r.win.Resize(manual)
	r.onVideoFrame(600, 900)
	if got := r.win.Canvas().Size(); got != manual {
		t.Fatalf("later portrait frame resized user window to %v", got)
	}
	if pos, size := r.video.viewportBounds(manual); pos.X <= 0 || size != fyne.NewSize(400, 600) {
		t.Fatalf("portrait video after resize: %v %v", pos, size)
	}
}

func TestInitialViewerSizeFitsPortraitAndUltrawide(t *testing.T) {
	const width, height = 1440, 900
	for _, p := range []struct{ w, h int }{{1080, 1920}, {5120, 1440}, {1920, 1080}} {
		got := initialViewerSize(fyne.NewSize(width, height), p.w, p.h)
		if got.Width > width*0.90+0.01 || got.Height > height*0.80+0.01 ||
			math.Abs(float64(got.Width/got.Height)-float64(p.w)/float64(p.h)) > 0.0001 {
			t.Fatalf("frame %d x %d did not fit work area: %v", p.w, p.h, got)
		}
	}
}

func TestClosingBeforeFirstFrameDoesNotOpenViewer(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	r := NewRemoteSessionWindow(app, "Remote", false, RemoteSessionActions{})
	r.WaitForVideo(fyne.NewSize(1600, 1000))
	r.Close()
	r.onVideoFrame(1920, 1200)
	if r.win != nil {
		t.Fatal("late frame reopened closed viewer")
	}
}

func TestActualSizeAndEdgeAutoScroll(t *testing.T) {
	app := test.NewTempApp(t)
	r := NewRemoteSessionWindow(app, "Remote", true, RemoteSessionActions{})
	defer r.Close()
	r.onVideoFrame(1920, 1080)
	r.win.Resize(fyne.NewSize(800, 600))

	r.setActualSize(true)
	pos, size := r.video.viewportBounds(fyne.NewSize(800, 600))
	if !pos.IsZero() || size != fyne.NewSize(1920, 1080) {
		t.Fatalf("100%% viewport = %v %v, want (0,0) 1920x1080", pos, size)
	}

	// Hover near bottom-right edge: should pan right and down.
	r.video.MouseMoved(&desktop.MouseEvent{PointEvent: fyne.PointEvent{Position: fyne.NewPos(799, 599)}})
	if !r.video.stepEdgeScroll(0.5, true) {
		t.Fatal("expected edge auto-scroll toward bottom-right")
	}
	pos, _ = r.video.viewportBounds(fyne.NewSize(800, 600))
	if pos.X >= 0 || pos.Y >= 0 {
		t.Fatalf("expected negative scrolled offset, got %v", pos)
	}

	// Hover in the center: no scroll.
	r.video.MouseMoved(&desktop.MouseEvent{PointEvent: fyne.PointEvent{Position: fyne.NewPos(400, 300)}})
	if r.video.stepEdgeScroll(0.5, true) {
		t.Fatal("center pointer should not trigger edge scroll")
	}

	// Hover near top-left edge: should pan back toward (0,0) and clamp at 0.
	r.video.MouseMoved(&desktop.MouseEvent{PointEvent: fyne.PointEvent{Position: fyne.NewPos(0, 0)}})
	if !r.video.stepEdgeScroll(1.0, true) {
		t.Fatal("expected edge auto-scroll back toward top-left")
	}
	pos, _ = r.video.viewportBounds(fyne.NewSize(800, 600))
	if pos.X != 0 || pos.Y != 0 {
		t.Fatalf("expected scroll clamped to (0,0), got %v", pos)
	}

	// Hovering outside or disabling actual size stops scrolling.
	r.video.MouseMoved(&desktop.MouseEvent{PointEvent: fyne.PointEvent{Position: fyne.NewPos(799, 599)}})
	r.video.MouseOut()
	if r.video.stepEdgeScroll(0.5, true) {
		t.Fatal("MouseOut must stop edge auto-scroll")
	}

	// Smaller remote desktop stays centered at 100% without upscaling.
	r.onVideoFrame(640, 480)
	pos, size = r.video.viewportBounds(fyne.NewSize(800, 600))
	if pos != fyne.NewPos(80, 60) || size != fyne.NewSize(640, 480) {
		t.Fatalf("smaller remote at 100%% = %v %v, want (80,60) 640x480", pos, size)
	}

	r.setActualSize(false)
	if r.video.ActualSize() {
		t.Fatal("failed to disable actual size mode")
	}
}

func TestActualSizeUsesLogicalPointsOnHiDPI(t *testing.T) {
	app := test.NewTempApp(t)
	r := NewRemoteSessionWindow(app, "Remote", true, RemoteSessionActions{})
	defer r.Close()
	r.onVideoFrame(2560, 1440)
	r.win.Canvas().(interface{ SetScale(float32) }).SetScale(2.0)
	r.win.Resize(fyne.NewSize(1920, 1080))

	r.setActualSize(true)
	pos, size := r.video.viewportBounds(fyne.NewSize(1920, 1080))
	if !pos.IsZero() || size != fyne.NewSize(2560, 1440) {
		t.Fatalf("HiDPI 100%% logical viewport = %v %v, want (0,0) 2560x1440", pos, size)
	}
}
