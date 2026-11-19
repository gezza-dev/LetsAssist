//go:build (darwin || windows || linux || freebsd || openbsd) && !test_web_driver && !ci

package viewer

import (
	"math"
	"testing"

	"fyne.io/fyne/v2"
)

type workAreaTestCanvas struct {
	fyne.Canvas
	scale, textureScale float32
}

func (c workAreaTestCanvas) Scale() float32 { return c.scale }

func (c workAreaTestCanvas) PixelCoordinateForPosition(pos fyne.Position) (int, int) {
	x := math.Round(float64(pos.X * c.scale * c.textureScale))
	y := math.Round(float64(pos.Y * c.scale * c.textureScale))
	return int(x), int(y)
}

func TestWaylandViewerStartsWithinFractionallyScaledScreen(t *testing.T) {
	for _, test := range []struct {
		name         string
		uiScale      float32
		textureScale float32
	}{
		{"fractional output", 1, 1.25},
		{"fractional output and scaled UI", 1.5, 1.25},
		{"integer HiDPI output", 1, 2},
	} {
		t.Run(test.name, func(t *testing.T) {
			canvas := workAreaTestCanvas{scale: test.uiScale, textureScale: test.textureScale}
			area := workAreaInCanvasUnits(1920, 1200, canvas, true)
			combined := test.uiScale * test.textureScale
			if want := fyne.NewSize(1920/combined, 1200/combined); area != want {
				t.Fatalf("work area = %v, want %v", area, want)
			}
			view := initialViewerSize(area, 1920, 1080)
			width, height := canvas.PixelCoordinateForPosition(fyne.NewPos(view.Width, view.Height))
			if width > 1728 || height > 960 {
				t.Fatalf("initial window = %dx%d physical pixels, outside the work area margins", width, height)
			}
		})
	}
}

func TestLogicalWorkAreaUsesCanvasScaleOnly(t *testing.T) {
	canvas := workAreaTestCanvas{scale: 1.5, textureScale: 2}
	if got, want := workAreaInCanvasUnits(1920, 1200, canvas, false), fyne.NewSize(1280, 800); got != want {
		t.Fatalf("work area = %v, want %v", got, want)
	}
}
