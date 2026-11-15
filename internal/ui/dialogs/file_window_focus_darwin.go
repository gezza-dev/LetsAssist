//go:build darwin && cgo

package dialogs

/*
#cgo CFLAGS: -x objective-c -fobjc-arc
#cgo LDFLAGS: -framework AppKit
#include <stdint.h>

void *observeFileWindowFocus(uintptr_t window, uintptr_t observer);
void removeFileWindowFocusObserver(void *observer);
*/
import "C"

import (
	"runtime/cgo"
	"unsafe"

	"fyne.io/fyne/v2/driver"
)

// Observe only the actual NSWindow, with callbacks delivered on the AppKit thread.
func trackFileWindowFocus(ft *FileTransferWindow) func() {
	native, ok := ft.win.(driver.NativeWindow)
	if !ok {
		ft.setForeground(true)
		return nil
	}
	var token unsafe.Pointer
	handle := cgo.NewHandle(ft)
	native.RunNative(func(ctx any) {
		if mac, ok := ctx.(driver.MacWindowContext); ok && mac.NSWindow != 0 {
			token = C.observeFileWindowFocus(C.uintptr_t(mac.NSWindow), C.uintptr_t(handle))
		}
	})
	if token == nil {
		handle.Delete()
		return nil
	}
	return func() {
		C.removeFileWindowFocusObserver(token)
		handle.Delete()
	}
}

//export letsAssistFileWindowFocusChanged
func letsAssistFileWindowFocusChanged(handle C.uintptr_t, focused C.int) {
	ft := cgo.Handle(handle).Value().(*FileTransferWindow)
	ft.setForeground(focused != 0)
}
