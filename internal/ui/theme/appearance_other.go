//go:build (!darwin || !cgo) && !windows && (!linux || !cgo)

package theme

import "fyne.io/fyne/v2"

// ApplyNativeAppearance is a no-op on platforms without AppKit window appearance sync.
func ApplyNativeAppearance(Mode) {}

// ConfigureNativeWindow is a no-op on platforms without AppKit title bar configuration.
func ConfigureNativeWindow(fyne.Window) {}
