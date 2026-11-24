package mainwin

import (
	"image/png"
	"os"
	"path/filepath"
	"runtime"
	"testing"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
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
	saveSnap("06_mqtt.png")

	mw.settingsPanel.SelectPageIndex(5)
	saveSnap("07_diagnostics.png")

	if runtime.GOOS == "darwin" {
		mw.settingsPanel.SelectPermissionsTab()
		saveSnap("08_permissions.png")
	}

	// Return to Home via top-right Home button
	test.Tap(mw.headerBtn)
	if mw.inSettings {
		t.Fatalf("expected inSettings=false after tapping Home button")
	}
}

func TestIncomingSessionReusesConnectButton(t *testing.T) {
	i18n.SetLanguage("en")
	defer i18n.SetLanguage("en")
	app := test.NewApp()
	defer app.Quit()
	thm := uitheme.New(uitheme.ModeDark)
	app.Settings().SetTheme(thm)

	var connected, disconnected int
	mw := NewMainWindow(app, thm, config.DefaultAppSettings(), "", "", Actions{
		OnConnectTarget:      func(string) { connected++ },
		OnDisconnectIncoming: func() { disconnected++ },
	})
	defer mw.Window().Close()
	mw.targetField.SetText("peer")
	mw.openSettings(false, 0)
	mw.SetIncomingSessionActive(true)
	if mw.inSettings || mw.connectBtn.Text != "Disconnect" {
		t.Fatalf("incoming session: settings open=%t, button=%q", mw.inSettings, mw.connectBtn.Text)
	}
	mw.targetField.OnSubmitted("peer")
	i18n.SetLanguage("it")
	if mw.connectBtn.Text != i18n.T("Disconnect") || mw.connectBtn.Text == "Disconnect" {
		t.Fatalf("active button lost state after language change: %q", mw.connectBtn.Text)
	}
	test.Tap(mw.connectBtn)
	if connected != 0 || disconnected != 1 {
		t.Fatalf("active button and Return: connected=%d, disconnected=%d", connected, disconnected)
	}

	mw.SetIncomingSessionActive(false)
	if mw.connectBtn.Text != i18n.T("Connect") {
		t.Fatalf("idle button: %q", mw.connectBtn.Text)
	}
	test.Tap(mw.connectBtn)
	if connected != 1 || disconnected != 1 {
		t.Fatalf("idle button: connected=%d, disconnected=%d", connected, disconnected)
	}
}

func TestMainWindowTooltipsPreserveStatus(t *testing.T) {
	i18n.SetLanguage("en")
	app := test.NewApp()
	defer app.Quit()
	thm := uitheme.New(uitheme.ModeDark)
	app.Settings().SetTheme(thm)
	mw := NewMainWindow(app, thm, config.DefaultAppSettings(), "", "", Actions{})
	defer mw.Window().Close()
	mw.SetNetworkStatus(LEDOnline, "Rendezvous: reachable", LEDError, "LAN: unavailable", "Listening")

	assertTip := func(want string) {
		t.Helper()
		if len(mw.tooltip.Objects) != 1 {
			t.Fatalf("expected one tooltip, got %d", len(mw.tooltip.Objects))
		}
		tip := mw.tooltip.Objects[0].(*fyne.Container)
		label := tip.Objects[1].(*fyne.Container).Objects[0].(*canvas.Text)
		r, g, b, _ := tip.Objects[0].(*canvas.Rectangle).FillColor.RGBA()
		if r != 0xffff || g != 0xffff || b >= g {
			t.Fatalf("tooltip background is not pale yellow")
		}
		r, g, b, _ = label.Color.RGBA()
		if r != 0 || g != 0 || b != 0 {
			t.Fatalf("tooltip text is not black")
		}
		if label.Text != want || mw.statusText.Text != "Listening" {
			t.Fatalf("tooltip=%q, status=%q", label.Text, mw.statusText.Text)
		}
	}
	mw.rvzLED.MouseIn(nil)
	assertTip("Rendezvous: reachable")
	mw.rvzLED.MouseOut()
	mw.lanLED.MouseIn(nil)
	assertTip("LAN: unavailable")
	mw.lanLED.MouseOut()
	mw.headerBtn.MouseIn(nil)
	assertTip("Settings")
	test.Tap(mw.headerBtn)
	if len(mw.tooltip.Objects) != 0 {
		t.Fatal("tooltip stayed visible on click")
	}
	mw.headerBtn.MouseOut()
	mw.headerBtn.MouseIn(nil)
	assertTip("Main page")
}

func TestPermissionsDescriptionFitsAboveButton(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	defer i18n.SetLanguage("en")
	thm := uitheme.New(uitheme.ModeDark)
	app.Settings().SetTheme(thm)
	for _, lang := range i18n.SupportedLanguages {
		if lang.Code == "system" {
			continue
		}
		i18n.SetLanguage(lang.Code)
		for _, deviceControl := range []bool{false, true} {
			mw := NewMainWindow(app, thm, config.DefaultAppSettings(), "", "", Actions{
				GetPermissions: func() settings.PermissionsState {
					return settings.PermissionsState{UseDeviceControlTitle: deviceControl}
				},
			})
			mw.SetPermissionsBannerVisible(true)
			for _, size := range []fyne.Size{fyne.NewSize(640, 480), fyne.NewSize(692, 545)} {
				mw.Window().Resize(size)
				mw.Window().Canvas().Capture()
				desc := mw.permBox.Objects[1]
				button := mw.permBox.Objects[2]
				expectedButtonY := max(float32(30), mw.permBox.Objects[0].MinSize().Height) + 144
				if desc.MinSize().Height > 120 {
					expectedButtonY += desc.MinSize().Height - 120
				}
				if button.Position().Y != expectedButtonY || desc.MinSize().Height > desc.Size().Height || desc.Position().Y+desc.Size().Height+12 > button.Position().Y {
					t.Errorf("%s at %v: description needs %v, has %v at %v, button at %v", lang.Code, size, desc.MinSize(), desc.Size(), desc.Position(), button.Position())
				}
			}
			mw.Window().Close()
		}
	}
}

func TestTopBannerFlushWithHeaderBar(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	thm := uitheme.New(uitheme.ModeLight)
	app.Settings().SetTheme(thm)

	mw := NewMainWindow(app, thm, config.DefaultAppSettings(), "123 456 789 012", "a39k9psr", Actions{})
	defer mw.Window().Close()
	mw.SetElevationBannerVisible(true)
	mw.Window().Resize(fyne.NewSize(692, 545))
	mw.Window().Canvas().Capture()

	border := mw.shellRoot.(*fyne.Container).Objects[0].(*fyne.Container)
	topArea := border.Objects[1].(*fyne.Container)
	elev := topArea.Objects[0]
	header := topArea.Objects[2]
	if !elev.Visible() || elev.Size().Height <= 0 {
		t.Fatalf("expected visible elevation banner, got visible=%t size=%v", elev.Visible(), elev.Size())
	}
	if gap := header.Position().Y - (elev.Position().Y + elev.Size().Height); gap != 0 {
		t.Fatalf("expected zero gap between elevation banner and header bar, got %v", gap)
	}
}
