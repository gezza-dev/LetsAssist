//go:build linux && cgo && !ci && !test_web_driver

package viewer

import (
	"fyne.io/fyne/v2"
	"github.com/go-gl/glfw/v3.4/glfw"
)

func getX11WindowPos(win fyne.Window) (int, int, bool) {
	if ctx, ok := win.(interface{ RunWithContext(func()) }); ok {
		var x, y int
		var valid bool
		ctx.RunWithContext(func() {
			if gw := glfw.GetCurrentContext(); gw != nil && glfw.GetPlatform() == glfw.PlatformX11 {
				x, y = gw.GetPos()
				valid = true
			}
		})
		return x, y, valid
	}
	return 0, 0, false
}

func setX11WindowPos(win fyne.Window, x, y int) {
	if ctx, ok := win.(interface{ RunWithContext(func()) }); ok {
		ctx.RunWithContext(func() {
			if gw := glfw.GetCurrentContext(); gw != nil && glfw.GetPlatform() == glfw.PlatformX11 {
				gw.SetPos(x, y)
			}
		})
	}
}
