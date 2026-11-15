package widgets

import (
	"testing"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/layout"
	"fyne.io/fyne/v2/test"
	"fyne.io/fyne/v2/widget"
)

func TestRemoteTargetDropdownShowsFiveRowsAndScrolls(t *testing.T) {
	app := test.NewTempApp(t)
	win := app.NewWindow("Remote ID")
	defer win.Close()

	targets := []string{"111111111111", "222222222222", "333333333333", "444444444444", "555555555555", "666666666666", "777777777777"}
	field := NewRemoteTargetField(win, "Remote ID", targets, nil)
	win.SetContent(container.NewBorder(field, nil, nil, nil))
	win.Resize(fyne.NewSize(400, 420))
	win.Show()
	field.openDropdown()
	defer win.Canvas().Overlays().Top().Hide()

	overlay := win.Canvas().Overlays().Top().(fyne.Widget)
	var scroll *container.Scroll
	for _, object := range test.WidgetRenderer(overlay).Objects() {
		if popup, ok := object.(*widget.PopUp); ok {
			scroll = popup.Content.(*container.Scroll)
		}
	}
	if scroll == nil {
		t.Fatal("remote ID dropdown has no scrollable list")
	}
	rows := scroll.Content.(*fyne.Container).Objects
	if len(rows) != len(targets) {
		t.Fatalf("list has %d IDs, want %d", len(rows), len(targets))
	}
	want := layout.NewVBoxLayout().MinSize(rows[:5]).Height
	if scroll.Size().Height != want {
		t.Errorf("visible height = %v, want %v for five rows", scroll.Size().Height, want)
	}
	scroll.ScrollToBottom()
	if scroll.Offset.Y <= 0 {
		t.Fatal("cannot scroll to the older IDs")
	}
}
