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
