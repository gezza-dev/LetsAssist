//go:build (darwin || windows || linux || freebsd || openbsd) && !test_web_driver && !ci

package viewer

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
	"github.com/go-gl/glfw/v3.4/glfw"
)

// WorkArea returns the desktop work area in the same units as a Fyne window.
// GLFW screen coordinates are already in points on macOS.
func WorkArea(owner fyne.Window) fyne.Size {
	if _, ok := owner.(driver.NativeWindow); !ok {
		return fyne.Size{}
	}
	monitor := glfw.GetPrimaryMonitor()
	if monitor == nil {
		return fyne.Size{}
	}
	_, _, width, height := monitor.GetWorkarea()
	scale := owner.Canvas().Scale()
	if scale <= 0 {
		scale = 1
	}
	return fyne.NewSize(float32(width)/scale, float32(height)/scale)
}
