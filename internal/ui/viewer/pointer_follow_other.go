//go:build !windows && (!darwin || !cgo) && (!linux || !cgo || (wayland && !x11))

package viewer

import "fyne.io/fyne/v2"

func viewerPointer(fyne.Window, *fyne.Position) (fyne.Position, bool) {
	return fyne.Position{}, false
}
