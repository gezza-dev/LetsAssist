//go:build (!darwin && !windows && !linux && !freebsd && !openbsd) || test_web_driver || ci

package viewer

import "fyne.io/fyne/v2"

func WorkArea(fyne.Window) fyne.Size { return fyne.Size{} }
