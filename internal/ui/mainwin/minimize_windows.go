package mainwin

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
	"golang.org/x/sys/windows"
)

var (
	user32     = windows.NewLazySystemDLL("user32.dll")
	showWindow = user32.NewProc("ShowWindow")
	isIconic   = user32.NewProc("IsIconic")
)

func minimizeIncomingWindow(window fyne.Window) {
	if native, ok := window.(driver.NativeWindow); ok {
		native.RunNative(func(ctx any) {
			if wc, ok := ctx.(driver.WindowsWindowContext); ok && wc.HWND != 0 {
				showWindow.Call(wc.HWND, 6)
			}
		})
	}
}

func restoreIncomingWindow(window fyne.Window) {
	if native, ok := window.(driver.NativeWindow); ok {
		native.RunNative(func(ctx any) {
			if wc, ok := ctx.(driver.WindowsWindowContext); ok && wc.HWND != 0 {
				if icon, _, _ := isIconic.Call(wc.HWND); icon != 0 {
					showWindow.Call(wc.HWND, 9)
				}
			}
		})
	}
}
