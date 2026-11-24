package settings

import (
	"strings"
	"testing"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/test"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/internal/config"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	"github.com/LetsAssistProject/letsassist/internal/ui/widgets"
)

func TestProxyPageTranslations(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	defer i18n.SetLanguage(i18n.Default().RequestedLanguage())

	for _, locale := range []struct {
		code        string
		helpStart   string
		conjunction string
	}{
		{"en", "Direct mode shows empty fields", "or"},
		{"de", "Im Direktmodus", "oder"},
		{"es", "El modo directo", "o"},
		{"fr", "Le mode direct", "ou"},
		{"it", "In modalità diretta", "o"},
		{"pt", "O modo direto", "ou"},
	} {
		t.Run(locale.code, func(t *testing.T) {
			i18n.SetLanguage(locale.code)
			panel := &Panel{cfg: config.DefaultAppSettings()}
			page := panel.buildProxyPage()
			wantPlaceholder := "proxy.example.com " + locale.conjunction + " 192.168.1.10"
			var foundHelp, foundPlaceholder bool
			var visit func(fyne.CanvasObject)
			visit = func(obj fyne.CanvasObject) {
				switch obj := obj.(type) {
				case *fyne.Container:
					for _, child := range obj.Objects {
						visit(child)
					}
				case *container.Scroll:
					visit(obj.Content)
				case *widgets.SectionCard:
					visit(obj.Content)
				case *widget.Entry:
					foundPlaceholder = foundPlaceholder || obj.PlaceHolder == wantPlaceholder
				case *widgets.CompactText:
					foundHelp = foundHelp || strings.HasPrefix(obj.Text, locale.helpStart)
				}
			}
			visit(page)
			if !foundHelp {
				t.Errorf("missing help text starting with %q", locale.helpStart)
			}
			if !foundPlaceholder {
				t.Errorf("missing server placeholder %q", wantPlaceholder)
			}
		})
	}
}

func TestUnsavedManualProxyIsIsolatedFromImmediateSettings(t *testing.T) {
	test.NewTempApp(t)
	cfg := config.DefaultAppSettings()
	saved := cfg
	p := &Panel{cfg: cfg, saved: cfg, cb: Callbacks{OnSave: func(updated config.AppSettings) error { saved = updated; return nil }}}
	var walk func(fyne.CanvasObject)
	walk = func(o fyne.CanvasObject) {
		switch v := o.(type) {
		case *fyne.Container:
			for _, child := range v.Objects {
				walk(child)
			}
		case *container.Scroll:
			walk(v.Content)
		case *widgets.SectionCard:
			walk(v.Content)
		case *widgets.RadioStack:
			rows := test.WidgetRenderer(v).Objects()[0].(*fyne.Container)
			test.Tap(rows.Objects[2].(fyne.Tappable))
		}
	}
	walk(p.buildProxyPage())
	p.cfg.SaveLocalDiagnosticLogs = true
	if !p.saveImmediate() || !saved.SaveLocalDiagnosticLogs || saved.Proxy.Mode != cfg.Proxy.Mode {
		t.Fatal("saving diagnostics included a proxy draft")
	}
}

func TestManualProxyValidationDisplaysStatusInFooter(t *testing.T) {
	app := test.NewTempApp(t)
	defer i18n.SetLanguage(i18n.Default().RequestedLanguage())
	i18n.SetLanguage("it")

	cfg := config.DefaultAppSettings()
	saveCalls := 0
	p := &Panel{
		cfg:   cfg,
		saved: cfg,
		cb: Callbacks{
			OnSaveProxy: func(updated config.AppSettings) error {
				saveCalls++
				return nil
			},
		},
	}

	page := p.buildProxyPage()
	win := app.NewWindow("proxy-test")
	win.Resize(fyne.NewSize(560, 520))
	win.SetContent(page)

	var (
		radios    *widgets.RadioStack
		entries   []*widget.Entry
		saveBtn   *widgets.ActionButton
		statusLbl *widgets.CompactText
	)
	var walk func(fyne.CanvasObject)
	walk = func(o fyne.CanvasObject) {
		switch v := o.(type) {
		case *fyne.Container:
			for _, child := range v.Objects {
				walk(child)
			}
		case *container.Scroll:
			walk(v.Content)
		case *widgets.SectionCard:
			walk(v.Content)
		case *widgets.ThemedBox:
			if v.Content != nil {
				walk(v.Content)
			}
		case *widgets.RadioStack:
			radios = v
		case *widget.Entry:
			entries = append(entries, v)
		case *widgets.ActionButton:
			saveBtn = v
		case *widgets.CompactText:
			if v.Text == "" {
				statusLbl = v
			}
		}
	}
	walk(page)

	if radios == nil || len(entries) < 2 || saveBtn == nil || statusLbl == nil {
		t.Fatalf("missing proxy controls: radios=%v entries=%d saveBtn=%v statusLbl=%v", radios != nil, len(entries), saveBtn != nil, statusLbl != nil)
	}

	// Select Manual proxy mode.
	rows := test.WidgetRenderer(radios).Objects()[0].(*fyne.Container)
	test.Tap(rows.Objects[2].(fyne.Tappable))

	beforeImg := win.Canvas().Capture()

	// Enter an IPv4 address with a comma instead of a dot and click Save.
	entries[0].SetText("192,168.1.1")
	entries[1].SetText("8080")
	test.Tap(saveBtn)

	if saveCalls != 0 {
		t.Fatalf("expected invalid proxy host not to save, got %d save calls", saveCalls)
	}
	wantHostErr := i18n.T("Enter a valid proxy server address (hostname or IP address).")
	if statusLbl.Text != wantHostErr {
		t.Fatalf("proxyStatus.Text = %q; want %q", statusLbl.Text, wantHostErr)
	}
	if statusLbl.Size().Height <= 0 {
		t.Fatalf("proxyStatus was not resized to visible height after SetText: size=%v", statusLbl.Size())
	}
	if objs := test.WidgetRenderer(statusLbl).Objects(); len(objs) == 0 {
		t.Fatal("proxyStatus renderer has no text objects after SetText")
	}

	afterImg := win.Canvas().Capture()
	// Verify pixels in the bottom footer status area actually changed (text was painted).
	b := afterImg.Bounds()
	changed := 0
	for y := b.Max.Y - 68; y < b.Max.Y; y++ {
		for x := b.Min.X; x < b.Max.X-160; x++ {
			if beforeImg.At(x, y) != afterImg.At(x, y) {
				changed++
			}
		}
	}
	if changed == 0 {
		t.Fatal("footer status pixels did not change after showing validation error")
	}

	// Fix host, break port -> should report port error without saving.
	entries[0].SetText("192.168.1.1")
	entries[1].SetText("99999")
	test.Tap(saveBtn)
	if saveCalls != 0 {
		t.Fatalf("expected invalid proxy port not to save, got %d save calls", saveCalls)
	}
	if want := i18n.T("Enter a port from 1 to 65535."); statusLbl.Text != want {
		t.Fatalf("proxyStatus.Text = %q; want %q", statusLbl.Text, want)
	}

	// Valid host + valid port -> should save and show confirmation.
	entries[1].SetText("8080")
	test.Tap(saveBtn)
	if saveCalls != 1 {
		t.Fatalf("expected valid proxy settings to save once, got %d", saveCalls)
	}
	if want := i18n.T("Proxy settings applied."); statusLbl.Text != want {
		t.Fatalf("proxyStatus.Text = %q; want %q", statusLbl.Text, want)
	}
}

func TestVerifyProxyTLSCheckboxDefaultsUncheckedUnlessManualHTTPS(t *testing.T) {
	test.NewTempApp(t)
	cfg := config.DefaultAppSettings()
	p := &Panel{cfg: cfg, saved: cfg}
	page := p.buildProxyPage()

	var (
		radios    *widgets.RadioStack
		typeSel   *widgets.PopupSelect
		verifyChk *widgets.LabeledCheck
	)
	var walk func(fyne.CanvasObject)
	walk = func(o fyne.CanvasObject) {
		switch v := o.(type) {
		case *fyne.Container:
			for _, child := range v.Objects {
				walk(child)
			}
		case *container.Scroll:
			walk(v.Content)
		case *widgets.SectionCard:
			walk(v.Content)
		case *widgets.ThemedBox:
			if v.Content != nil {
				walk(v.Content)
			}
		case *widgets.RadioStack:
			radios = v
		case *widgets.PopupSelect:
			typeSel = v
		case *widgets.LabeledCheck:
			verifyChk = v
		}
	}
	walk(page)

	if radios == nil || typeSel == nil || verifyChk == nil {
		t.Fatalf("missing controls: radios=%v typeSel=%v verifyChk=%v", radios != nil, typeSel != nil, verifyChk != nil)
	}

	// Default Direct mode: unchecked and disabled.
	if verifyChk.Checked {
		t.Fatal("expected Verify proxy TLS certificate to be unchecked in Direct mode")
	}

	// Switch to Manual (default Http): still unchecked.
	rows := test.WidgetRenderer(radios).Objects()[0].(*fyne.Container)
	test.Tap(rows.Objects[2].(fyne.Tappable))
	if verifyChk.Checked {
		t.Fatal("expected Verify proxy TLS certificate to be unchecked for Manual Http")
	}

	// Switch proxy type to Https: enabled and checked by default.
	typeSel.Selected = "Https"
	typeSel.OnChanged("Https")
	if !verifyChk.Checked {
		t.Fatal("expected Verify proxy TLS certificate to be checked by default for Manual Https")
	}

	// Switch proxy type to Socks5: unchecked again.
	typeSel.Selected = "Socks5"
	typeSel.OnChanged("Socks5")
	if verifyChk.Checked {
		t.Fatal("expected Verify proxy TLS certificate to be unchecked for Manual Socks5")
	}

	// Return to Https and explicitly uncheck; verify preference sticks across mode switch.
	typeSel.Selected = "Https"
	typeSel.OnChanged("Https")
	if !verifyChk.Checked {
		t.Fatal("expected Verify proxy TLS certificate to restore checked state for Manual Https")
	}
	test.Tap(verifyChk)
	if verifyChk.Checked {
		t.Fatal("expected tapping Verify proxy TLS certificate to uncheck it")
	}
	test.Tap(rows.Objects[0].(fyne.Tappable)) // Direct
	test.Tap(rows.Objects[2].(fyne.Tappable)) // Back to Manual (Https)
	if verifyChk.Checked {
		t.Fatal("expected explicit unchecked preference for Manual Https to be preserved")
	}
}
