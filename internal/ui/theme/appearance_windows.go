//go:build windows

package theme

import (
	"sync"
	"unsafe"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

var (
	dwmapi                  = windows.NewLazySystemDLL("dwmapi.dll")
	procDwmSetWindowAttr    = dwmapi.NewProc("DwmSetWindowAttribute")
	winUser32               = windows.NewLazySystemDLL("user32.dll")
	procIsWindow            = winUser32.NewProc("IsWindow")
	winAppearanceMu         sync.Mutex
	winAppearanceMode       = ModeDark
	winTrackedHWNDs         = map[uintptr]struct{}{}
)

const (
	dwmwaUseImmersiveDarkModeOld = 19
	dwmwaUseImmersiveDarkMode    = 20
	dwmwaCaptionColor            = 35
	dwmwaTextColor               = 36
	dwmwaColorDefault            = 0xFFFFFFFF
	// LetsAssist DarkPalette Chrome (#121417 -> BGR 0x00171412) and ChromeText (#D4D8DC -> BGR 0x00DCD8D4)
	letsAssistDarkCaptionBGR = 0x00171412
	letsAssistDarkTextBGR    = 0x00DCD8D4
)

func windowsSystemIsDark() bool {
	k, err := registry.OpenKey(registry.CURRENT_USER,
		`Software\Microsoft\Windows\CurrentVersion\Themes\Personalize`, registry.QUERY_VALUE)
	if err != nil {
		return false
	}
	defer k.Close()
	val, _, err := k.GetIntegerValue("AppsUseLightTheme")
	if err != nil {
		return false
	}
	return val == 0
}

func applyWindowTitleBar(hwnd uintptr, mode Mode) {
	if hwnd == 0 || procDwmSetWindowAttr.Find() != nil {
		return
	}
	dark := mode == ModeDark || (mode == ModeSystem && windowsSystemIsDark())
	var darkFlag uint32
	if dark {
		darkFlag = 1
	}
	r, _, _ := procDwmSetWindowAttr.Call(hwnd, dwmwaUseImmersiveDarkMode,
		uintptr(unsafe.Pointer(&darkFlag)), unsafe.Sizeof(darkFlag))
	if r != 0 {
		procDwmSetWindowAttr.Call(hwnd, dwmwaUseImmersiveDarkModeOld,
			uintptr(unsafe.Pointer(&darkFlag)), unsafe.Sizeof(darkFlag))
	}
	caption := uint32(dwmwaColorDefault)
	text := uint32(dwmwaColorDefault)
	if dark {
		caption = letsAssistDarkCaptionBGR
		text = letsAssistDarkTextBGR
	}
	procDwmSetWindowAttr.Call(hwnd, dwmwaCaptionColor, uintptr(unsafe.Pointer(&caption)), unsafe.Sizeof(caption))
	procDwmSetWindowAttr.Call(hwnd, dwmwaTextColor, uintptr(unsafe.Pointer(&text)), unsafe.Sizeof(text))
}

// ApplyNativeAppearance updates all tracked Windows title bars to match LetsAssist's theme.
func ApplyNativeAppearance(mode Mode) {
	winAppearanceMu.Lock()
	winAppearanceMode = mode
	hwnds := make([]uintptr, 0, len(winTrackedHWNDs))
	for h := range winTrackedHWNDs {
		if r, _, _ := procIsWindow.Call(h); r == 0 {
			delete(winTrackedHWNDs, h)
			continue
		}
		hwnds = append(hwnds, h)
	}
	winAppearanceMu.Unlock()
	for _, h := range hwnds {
		applyWindowTitleBar(h, mode)
	}
}

// ConfigureNativeWindow tracks a Windows HWND and applies LetsAssist's dark/light title bar styling.
func ConfigureNativeWindow(win fyne.Window) {
	if win == nil {
		return
	}
	if native, ok := win.(driver.NativeWindow); ok {
		native.RunNative(func(ctx any) {
			if wc, ok := ctx.(driver.WindowsWindowContext); ok && wc.HWND != 0 {
				winAppearanceMu.Lock()
				winTrackedHWNDs[wc.HWND] = struct{}{}
				mode := winAppearanceMode
				winAppearanceMu.Unlock()
				applyWindowTitleBar(wc.HWND, mode)
			}
		})
	}
}
