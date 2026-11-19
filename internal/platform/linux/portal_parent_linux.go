//go:build linux

package linux

/*
#include "linux_dl.h"
*/
import "C"

import (
	"fmt"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
)

// Called on the Fyne UI thread while the portal's parent is visible. Keep the
// exported surface alive until the response is received.
func portalParentWindow(window fyne.Window) (identifier string, release func()) {
	native, ok := window.(driver.NativeWindow)
	if !ok {
		return "", nil
	}
	window.Show()
	window.RequestFocus()
	native.RunNative(func(ctx any) {
		switch w := ctx.(type) {
		case driver.WaylandWindowContext:
			if display := waylandDisplay(); display != nil && w.WaylandSurface != 0 {
				var id [256]C.char
				handle := C.la_lnx_wayland_export_parent(display, C.uintptr_t(w.WaylandSurface), &id[0], C.uint32_t(len(id)))
				if handle != nil {
					identifier = "wayland:" + C.GoString(&id[0])
					release = func() { C.la_lnx_wayland_unexport_parent(handle) }
				}
			}
		case driver.X11WindowContext:
			if w.WindowHandle != 0 {
				identifier = fmt.Sprintf("x11:%x", w.WindowHandle)
			}
		}
	})
	return identifier, release
}
