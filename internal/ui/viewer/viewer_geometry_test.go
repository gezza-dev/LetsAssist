package viewer

import (
	"math"
	"testing"

	"fyne.io/fyne/v2"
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
