package settings

import (
	"testing"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/test"

	"github.com/LetsAssistProject/letsassist/internal/config"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	"github.com/LetsAssistProject/letsassist/internal/ui/widgets"
)

func TestDiagnosticsPageOpensLogFolderWithLoggingDisabled(t *testing.T) {
	test.NewTempApp(t)
	opened := 0
	panel := &Panel{
		cfg: config.DefaultAppSettings(),
		cb:  Callbacks{OnOpenLogFolder: func() { opened++ }},
	}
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
		case *widgets.UnderlineLink:
			if object.Text == i18n.T("Open log folder") {
				test.Tap(object)
			}
		}
	}
	visit(panel.buildDiagnosticsPage())
	if opened != 1 || panel.cfg.SaveLocalDiagnosticLogs {
		t.Errorf("opened folder %d times, logging enabled = %t", opened, panel.cfg.SaveLocalDiagnosticLogs)
	}
}
