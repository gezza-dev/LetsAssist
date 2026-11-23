//go:build darwin && cgo

package theme

/*
#cgo CFLAGS: -fobjc-arc -mmacosx-version-min=13.0
#cgo LDFLAGS: -framework AppKit -framework Foundation

#include <stdint.h>

void laThemeApplyAppearance(int mode);
void laThemeConfigureWindow(uintptr_t nsWindow);
*/
import "C"

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
)

func modeToNativeCode(mode Mode) int {
	switch mode {
	case ModeLight:
		return 0
	case ModeSystem:
		return 2
	default:
		return 1
	}
}

// ApplyNativeAppearance syncs macOS NSApplication and titled window chrome
// (title bars, native panels) with the selected LetsAssist theme mode.
func ApplyNativeAppearance(mode Mode) {
	C.laThemeApplyAppearance(C.int(modeToNativeCode(mode)))
}

// ConfigureNativeWindow applies the active appearance and ensures centered
// title bar text (including on macOS 26+ where AppKit left-aligns titles by default).
func ConfigureNativeWindow(win fyne.Window) {
	if win == nil {
		return
	}
	if native, ok := win.(driver.NativeWindow); ok {
		native.RunNative(func(ctx any) {
			if mac, ok := ctx.(driver.MacWindowContext); ok && mac.NSWindow != 0 {
				C.laThemeConfigureWindow(C.uintptr_t(mac.NSWindow))
			}
		})
	}
}
