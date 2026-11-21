//go:build darwin && cgo

package viewer

/*
#cgo CFLAGS: -x objective-c -fobjc-arc
#cgo LDFLAGS: -framework AppKit -framework CoreGraphics
#include <stdint.h>

void *observeViewerPointerMotion(uintptr_t window, uintptr_t viewer);
void removeViewerPointerMotionObserver(void *observer);
int viewerPointerInContent(uintptr_t window, double *x, double *y, int move);
*/
import "C"

import (
	"runtime/cgo"
	"time"
	"unsafe"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

func trackNativePointerMotion(r *RemoteSessionWindow) func() {
	window, ok := r.win.(driver.NativeWindow)
	if !ok {
		return nil
	}
	var token unsafe.Pointer
	handle := cgo.NewHandle(r)
	window.RunNative(func(ctx any) {
		if mac, ok := ctx.(driver.MacWindowContext); ok && mac.NSWindow != 0 {
			token = C.observeViewerPointerMotion(C.uintptr_t(mac.NSWindow), C.uintptr_t(handle))
		}
	})
	if token == nil {
		handle.Delete()
		return nil
	}
	r.video.setNativePointerMotion(true)
	return func() {
		C.removeViewerPointerMotionObserver(token)
		handle.Delete()
		r.video.setNativePointerMotion(false)
	}
}

//export letsAssistViewerPointerMoved
func letsAssistViewerPointerMoved(handle C.uintptr_t, x, y, timestamp C.double, buttonNumber C.int) {
	r := cgo.Handle(handle).Value().(*RemoteSessionWindow)
	button := protocol.MouseButtonNone
	if buttonNumber >= 0 {
		switch buttonNumber {
		case 0:
			button = protocol.MouseButtonLeft
		case 1:
			button = protocol.MouseButtonRight
		case 2:
			button = protocol.MouseButtonMiddle
		default:
			return
		}
	}
	// AppKit timestamps preserve input spacing when GLFW drains several events in one poll.
	pos := fyne.NewPos(float32(x), float32(y))
	ts := time.Unix(0, int64(float64(timestamp)*float64(time.Second)))
	fyne.Do(func() {
		r.forwardNativePointerMotion(pos, button, ts)
	})
}

func viewerPointer(win fyne.Window, target *fyne.Position) (fyne.Position, bool) {
	native, ok := win.(driver.NativeWindow)
	scale := win.Canvas().Scale()
	if !ok || scale <= 0 {
		return fyne.Position{}, false
	}
	var x, y C.double
	var move C.int
	if target != nil {
		x, y, move = C.double(target.X*scale), C.double(target.Y*scale), 1
	}
	ok = false
	native.RunNative(func(ctx any) {
		if window, valid := ctx.(driver.MacWindowContext); valid && window.NSWindow != 0 {
			ok = C.viewerPointerInContent(C.uintptr_t(window.NSWindow), &x, &y, move) != 0
		}
	})
	return fyne.NewPos(float32(x)/scale, float32(y)/scale), ok
}
