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
