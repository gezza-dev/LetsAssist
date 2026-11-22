//go:build linux && cgo && !ci && !test_web_driver

package mainwin

import (
	"fyne.io/fyne/v2"
	"github.com/go-gl/glfw/v3.4/glfw"
)

// Called on the Fyne UI thread. Fyne exposes the owning GLFW window through
// the current context for the duration of RunWithContext.
func withIncomingWindow(win fyne.Window, run func(*glfw.Window)) {
	if context, ok := win.(interface{ RunWithContext(func()) }); ok {
		context.RunWithContext(func() {
			if window := glfw.GetCurrentContext(); window != nil {
				run(window)
			}
		})
	}
}

func (mw *MainWindow) minimizeIncomingWindow() {
	withIncomingWindow(mw.win, func(window *glfw.Window) {
		if glfw.GetPlatform() == glfw.PlatformWayland {
			window.Iconify()
			return
		}
		if mw.minimizePending || window.GetAttrib(glfw.Iconified) == glfw.True {
			return
		}
		// X11 applies the request asynchronously. If the session ends first,
		// restore the window once the window manager confirms iconification.
		mw.minimizePending = true
		var previous glfw.IconifyCallback
		previous = window.SetIconifyCallback(func(window *glfw.Window, iconified bool) {
			if iconified {
				mw.minimizePending = false
				window.SetIconifyCallback(previous)
			}
			if previous != nil {
				previous(window, iconified)
			}
			if iconified && !mw.closed && !mw.incomingActive && window.GetAttrib(glfw.Iconified) == glfw.True {
				window.Restore()
				window.Focus()
			}
		})
		window.Iconify()
	})
}

func (mw *MainWindow) restoreIncomingWindow() {
	remap := false
	withIncomingWindow(mw.win, func(window *glfw.Window) {
		if glfw.GetPlatform() == glfw.PlatformWayland {
			remap = true
		} else if window.GetAttrib(glfw.Iconified) == glfw.True {
			mw.minimizePending = false
			// On GNOME/Mutter XWayland, XMapWindow (Restore) alone leaves the
			// window in IconicState; _NET_ACTIVE_WINDOW (Focus) unminimizes it.
			window.Restore()
			window.Focus()
		}
	})
	if remap {
		// xdg-shell cannot undo minimization on the existing toplevel.
		// Remap it through Fyne to keep the window and its content alive.
		mw.win.Hide()
		mw.win.Show()
	}
}
