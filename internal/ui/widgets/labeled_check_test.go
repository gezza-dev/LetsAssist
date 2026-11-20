package widgets

import (
	"testing"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/test"
)

func TestLabeledCheckCentersLabelAndBox(t *testing.T) {
	test.NewTempApp(t)
	check := NewLabeledCheck("Save local diagnostic logs to files", false, nil)
	renderer := test.WidgetRenderer(check).(*labeledCheckRenderer)

	var singleLineHeight float32
	for _, width := range []float32{400, 160} {
		check.Resize(fyne.NewSize(width, 100))
		boxMid := renderer.box.Position().Y + renderer.box.Size().Height/2
		labelHeight := renderer.lbl.Size().Height
		labelMid := renderer.lbl.Position().Y + labelHeight/2
		if boxMid != 50 || labelMid != boxMid || labelHeight >= check.Size().Height {
			t.Errorf("width %g: box center %g, label center %g, label height %g", width, boxMid, labelMid, labelHeight)
		}
		if width == 400 {
			singleLineHeight = labelHeight
		} else if labelHeight <= singleLineHeight {
			t.Errorf("wrapped label height %g, want more than %g", labelHeight, singleLineHeight)
		}
	}
}
