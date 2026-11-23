package settings

import (
	"testing"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/test"

	"github.com/LetsAssistProject/letsassist/internal/config"
	"github.com/LetsAssistProject/letsassist/internal/ui/widgets"
)

func TestNetworkPageTransportSelectIsEnabled(t *testing.T) {
	test.NewTempApp(t)
	panel := &Panel{
		cfg: config.DefaultAppSettings(),
	}
	var transportSel *widgets.PopupSelect
	var visit func(fyne.CanvasObject)
	visit = func(object fyne.CanvasObject) {
		switch object := object.(type) {
		case *fyne.Container:
			for _, child := range object.Objects {
				visit(child)
			}
		case *container.Scroll:
			visit(object.Content)
		case *widgets.SectionCard:
			visit(object.Content)
		case *widgets.PopupSelect:
			if object.Selected == "Tailcat" {
				transportSel = object
			}
		}
	}
	visit(panel.buildNetworkPage())
	if transportSel == nil {
		t.Fatal("expected Tailcat transport PopupSelect on Network page")
	}
	if transportSel.Disabled() {
		t.Fatal("expected Internet transport selector to be enabled")
	}
}
