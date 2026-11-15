//go:build !cgo || (!darwin && (!(windows || linux || freebsd || openbsd) || ci || test_web_driver))

package mainwin

import "fyne.io/fyne/v2"

func centerMainWindow(win fyne.Window) { win.CenterOnScreen() }
