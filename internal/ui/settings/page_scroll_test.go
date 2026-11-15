package settings

import (
	"strings"
	"testing"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/test"
	"fyne.io/fyne/v2/widget"
)

func TestPageScrollOverEntries(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()

	for _, entry := range []*widget.Entry{widget.NewEntry(), widget.NewMultiLineEntry()} {
		win := app.NewWindow("")
		entry.Wrapping = fyne.TextWrapOff
		if entry.MultiLine {
			entry.SetText(strings.Repeat("relay\n", 16))
		}
		var route inputPageScroll
		wrapped := route.wrap(entry)
		page := route.wrapPage("", container.NewVBox(wrapped, fixedSpacer(1, 400)))
		win.SetContent(page)
		win.Resize(fyne.NewSize(500, 240))
		win.Show()

		pos := app.Driver().AbsolutePositionForObject(wrapped).AddXY(15, 15)
		test.Scroll(win.Canvas(), pos, 0, -25)
		if page.Offset.Y == 0 {
			t.Fatalf("page did not scroll over entry (multiline=%t)", entry.MultiLine)
		}
		win.Close()
	}
}
