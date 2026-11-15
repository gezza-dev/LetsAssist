//go:build (!darwin && !windows) || (darwin && !cgo)

package mainwin

import "fyne.io/fyne/v2"

func minimizeIncomingWindow(fyne.Window) {}

func restoreIncomingWindow(fyne.Window) {}
