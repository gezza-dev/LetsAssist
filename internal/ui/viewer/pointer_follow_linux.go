//go:build linux && cgo && (!wayland || x11)

package viewer

/*
#cgo pkg-config: x11
#include <X11/Xlib.h>

static int viewerPointerX11(Display *display, Window window, int *x, int *y, int move) {
    Window focused, root, child;
    int revert, root_x, root_y, current_x, current_y;
    unsigned mask;
    XWindowAttributes bounds;
    XGetInputFocus(display, &focused, &revert);
    if (focused != window ||
        !XGetWindowAttributes(display, window, &bounds) || bounds.map_state != IsViewable ||
        !XQueryPointer(display, window, &root, &child, &root_x, &root_y, &current_x, &current_y, &mask) ||
        (mask & (Button1Mask | Button2Mask | Button3Mask | Button4Mask | Button5Mask)) ||
        current_x < 0 || current_y < 0 || current_x >= bounds.width || current_y >= bounds.height)
        return 0;

    if (!move) {
        *x = current_x;
        *y = current_y;
        return 1;
    }
    if (*x < 0 || *y < 0 || *x >= bounds.width || *y >= bounds.height)
        return 0;
    XWarpPointer(display, window, window, 0, 0, 0, 0, *x, *y);
    XFlush(display);
    return 1;
}
*/
import "C"

import (
	"math"
	"unsafe"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
	"github.com/go-gl/glfw/v3.4/glfw"
)

func viewerPointer(win fyne.Window, target *fyne.Position) (fyne.Position, bool) {
	native, ok := win.(driver.NativeWindow)
	scale := win.Canvas().Scale()
	if !ok || scale <= 0 {
		return fyne.Position{}, false
	}
	var x, y C.int
	var move C.int
	if target != nil {
		x = C.int(math.Round(float64(target.X * scale)))
		y = C.int(math.Round(float64(target.Y * scale)))
		move = 1
	}
	ok = false
	native.RunNative(func(ctx any) {
		window, valid := ctx.(driver.X11WindowContext)
		if !valid || window.WindowHandle == 0 {
			return
		}
		display := (*C.Display)(unsafe.Pointer(glfw.GetX11Display()))
		if display != nil {
			ok = C.viewerPointerX11(display, C.Window(window.WindowHandle), &x, &y, move) != 0
		}
	})
	return fyne.NewPos(float32(x)/scale, float32(y)/scale), ok
}
