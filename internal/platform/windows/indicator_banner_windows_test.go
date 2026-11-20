package windows

import (
	"runtime"
	"testing"

	"github.com/LetsAssistProject/letsassist/internal/ui/theme"
)

func TestSessionIndicatorAcceptsOnlyLocalEscapeKeyDown(t *testing.T) {
	for _, tc := range []struct {
		message, key, flags uint32
		accepted            bool
	}{
		{0x100, 0x1B, 0, true},
		{0x104, 0x1B, 0, true},
		{0x101, 0x1B, 0, false},
		{0x100, 0x1B, 0x10, false},
		{0x100, 0x1B, 0x02, false},
		{0x100, 0x41, 0, false},
	} {
		key := kbdllHookStruct{vkCode: tc.key, flags: tc.flags}
		if got := localEscapeKeyDown(uintptr(tc.message), key); got != tc.accepted {
			t.Errorf("local Escape test %+v = %t", tc, got)
		}
	}
}

func TestSessionBannerUsesMonitorPaletteAndFitsAtHighDPI(t *testing.T) {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	const caption = "Drücken Sie die ESC-Taste, um die Remote-Sitzung zu beenden"
	for _, width := range []int32{260, 1920} {
		banner := indicatorBannerPixels(caption, width, 144)
		if banner == nil || banner.Bounds().Dx() > int(width) {
			t.Fatalf("banner did not fit within %d pixels", width)
		}
		if got := banner.NRGBAAt(0, 0); got != theme.SessionOverlayBackground {
			t.Errorf("background = %v, want %v", got, theme.SessionOverlayBackground)
		}
		ink := false
		for y := range banner.Bounds().Dy() {
			for x := range banner.Bounds().Dx() {
				pixel := banner.NRGBAAt(x, y)
				ink = ink || (pixel.R >= 200 && pixel.A > theme.SessionOverlayBackground.A)
			}
		}
		if !ink {
			t.Fatal("banner bitmap is missing the light text")
		}
	}
}
