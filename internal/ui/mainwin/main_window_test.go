package mainwin

import (
	"image/png"
	"os"
	"path/filepath"
	"runtime"
	"testing"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/test"

	"github.com/LetsAssistProject/letsassist/internal/config"
	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	"github.com/LetsAssistProject/letsassist/internal/ui/settings"
	uitheme "github.com/LetsAssistProject/letsassist/internal/ui/theme"
)

func TestMainWindowShellAndSettingsNavigation(t *testing.T) {
	i18n.SetLanguage("en")
	app := test.NewApp()
	defer app.Quit()

	cfg := config.DefaultAppSettings()
	cfg.Theme = config.ThemeDark
	cfg.Language = "en"
	cfg.ListeningPort = 45820

	thm := uitheme.New(uitheme.ModeDark)
	app.Settings().SetTheme(thm)

	mw := NewMainWindow(app, thm, cfg, "049 443 012 253", "a39k9psr", Actions{
		GetOverlayStatus: func() string {
			return "Tailcat Direct P2P / Peer-Relay / DERP (UDP 45820 + HTTPS 443)"
		},
		GetPermissions: func() settings.PermissionsState {
			return settings.PermissionsState{
				ScreenRecording:       true,
				Accessibility:         true,
				FullDiskAccess:        true,
				UseDeviceControlTitle: true,
			}
		},
	})
	mw.SetMonitors([]media.MonitorInfo{
		{Index: 0, Width: 5120, Height: 2880, Primary: true},
	})
	mw.SetNetworkStatus(
		LEDOnline,
		"Rendezvous: reachable",
		LEDError,
		"LAN: no other LetsAssist peer available",
		"Listening - UDP port 45820",
	)

	win := mw.Window()
	win.Resize(fyne.NewSize(692, 545))

	previewDir := os.Getenv("LA_SAVE_UI_PREVIEW_DIR")
	saveSnap := func(name string) {
		if previewDir == "" {
			return
		}
		_ = os.MkdirAll(previewDir, 0o755)
		img := win.Canvas().Capture()
		f, err := os.Create(filepath.Join(previewDir, name))
		if err != nil {
			t.Fatalf("create preview %s: %v", name, err)
		}
		defer f.Close()
		if err := png.Encode(f, img); err != nil {
			t.Fatalf("encode preview %s: %v", name, err)
		}
	}

	saveSnap("01_home.png")

	// Open Settings via top-right Gear button
	test.Tap(mw.headerBtn)
	if !mw.inSettings {
		t.Fatalf("expected inSettings=true after tapping Gear button")
	}
	saveSnap("02_general.png")

	mw.settingsPanel.SelectPageIndex(1)
	saveSnap("03_network.png")

	mw.settingsPanel.SelectPageIndex(2)
	saveSnap("04_proxy.png")

	mw.settingsPanel.SelectPageIndex(3)
	saveSnap("05_nostr.png")

	mw.settingsPanel.SelectPageIndex(4)
	saveSnap("06_diagnostics.png")

	if runtime.GOOS == "darwin" {
		mw.settingsPanel.SelectPermissionsTab()
		saveSnap("07_permissions.png")
	}

	// Return to Home via top-right Home button
	test.Tap(mw.headerBtn)
	if mw.inSettings {
		t.Fatalf("expected inSettings=false after tapping Home button")
	}
}
