package viewer

import (
	"math"
	"unsafe"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
	"golang.org/x/sys/windows"
)

var (
	pointerUser32           = windows.NewLazySystemDLL("user32.dll")
	pointerForegroundWindow = pointerUser32.NewProc("GetForegroundWindow")
	pointerGetPos           = pointerUser32.NewProc("GetCursorPos")
	pointerSetPos           = pointerUser32.NewProc("SetCursorPos")
	pointerScreenToClient   = pointerUser32.NewProc("ScreenToClient")
	pointerClientToScreen   = pointerUser32.NewProc("ClientToScreen")
	pointerWindowFromPoint  = pointerUser32.NewProc("WindowFromPoint")
	pointerGetAncestor      = pointerUser32.NewProc("GetAncestor")
	pointerAsyncKeyState    = pointerUser32.NewProc("GetAsyncKeyState")
)

type pointerPoint struct{ x, y int32 }

func pointerIsOverWindow(hwnd uintptr, p pointerPoint) bool {
	// POINT is passed by value.
	var hit uintptr
	if unsafe.Sizeof(uintptr(0)) == 8 {
		hit, _, _ = pointerWindowFromPoint.Call(uintptr(uint64(uint32(p.x)) | uint64(uint32(p.y))<<32))
	} else {
		hit, _, _ = pointerWindowFromPoint.Call(uintptr(p.x), uintptr(p.y))
	}
	root, _, _ := pointerGetAncestor.Call(hit, 2) // GA_ROOT also accepts the native video child.
	return root == hwnd
}

func viewerPointer(win fyne.Window, target *fyne.Position) (fyne.Position, bool) {
	native, ok := win.(driver.NativeWindow)
	scale := win.Canvas().Scale()
	if !ok || scale <= 0 {
		return fyne.Position{}, false
	}
	var position fyne.Position
	ok = false
	native.RunNative(func(ctx any) {
		window, valid := ctx.(driver.WindowsWindowContext)
		foreground, _, _ := pointerForegroundWindow.Call()
		if !valid || window.HWND == 0 || window.HWND != foreground {
			return
		}
		for _, button := range []uintptr{1, 2, 4, 5, 6} {
			if state, _, _ := pointerAsyncKeyState.Call(button); state&0x8000 != 0 {
				return
			}
		}
		var point pointerPoint
		if result, _, _ := pointerGetPos.Call(uintptr(unsafe.Pointer(&point))); result == 0 || !pointerIsOverWindow(window.HWND, point) {
			return
		}
		if target == nil {
			if result, _, _ := pointerScreenToClient.Call(window.HWND, uintptr(unsafe.Pointer(&point))); result == 0 {
				return
			}
			position, ok = fyne.NewPos(float32(point.x)/scale, float32(point.y)/scale), true
			return
		}
		point = pointerPoint{
			x: int32(math.Round(float64(target.X * scale))),
			y: int32(math.Round(float64(target.Y * scale))),
		}
		if result, _, _ := pointerClientToScreen.Call(window.HWND, uintptr(unsafe.Pointer(&point))); result == 0 || !pointerIsOverWindow(window.HWND, point) {
			return
		}
		result, _, _ := pointerSetPos.Call(uintptr(point.x), uintptr(point.y))
		position, ok = *target, result != 0
	})
	return position, ok
}
