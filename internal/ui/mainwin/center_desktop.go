//go:build (windows || linux || freebsd || openbsd) && cgo && !ci && !test_web_driver

package mainwin

import (
	"math"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
	"fyne.io/fyne/v2/driver/desktop"
	"github.com/go-gl/glfw/v3.4/glfw"
)

func centerMainWindow(win fyne.Window) {
	desktopWindow, ok := win.(desktop.Window)
	if !ok {
		return
	}
	if _, ok := win.(driver.NativeWindow); !ok {
		return
	}
	// Wayland leaves placement to the compositor.
	if glfw.GetPlatform() == glfw.PlatformWayland {
		return
	}
	monitor := glfw.GetPrimaryMonitor()
	if monitor == nil {
		return
	}
	x, y, width, height := monitor.GetWorkarea()
	size, scale := win.Canvas().Size(), win.Canvas().Scale()
	desktopWindow.RequestPosition(
		x+int(math.Round((float64(width)-float64(size.Width*scale))/2)),
		y+int(math.Round((float64(height)-float64(size.Height*scale))/2)),
	)
}
