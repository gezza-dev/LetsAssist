//go:build !linux || !cgo || ci || test_web_driver

package viewer

import "fyne.io/fyne/v2"

func getX11WindowPos(fyne.Window) (int, int, bool) { return 0, 0, false }

func setX11WindowPos(fyne.Window, int, int) {}
