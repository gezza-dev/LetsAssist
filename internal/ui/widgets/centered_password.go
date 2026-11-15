package widgets

import (
	"strings"
	"unicode/utf8"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/theme"
	"fyne.io/fyne/v2/widget"

	uitheme "github.com/LetsAssistProject/letsassist/internal/ui/theme"
)

// CenteredPassword preserves Fyne's editing and masking while centering the
// edit area inside a fixed visual frame.
type CenteredPassword struct {
	widget.BaseWidget
	entry   *focusNotifyEntry
	input   fyne.CanvasObject
	focused bool
}

func NewCenteredPassword() *CenteredPassword {
	p := &CenteredPassword{}
	p.entry = newFocusNotifyEntry(func(focused bool) {
		p.focused = focused
		p.Refresh()
	})
	p.entry.Password = true
	p.ExtendBaseWidget(p)
	reveal := widget.NewButtonWithIcon("", theme.VisibilityOffIcon(), nil)
	reveal.Importance = widget.LowImportance
	reveal.OnTapped = func() {
		p.entry.Password = !p.entry.Password
		if p.entry.Password {
			reveal.SetIcon(theme.VisibilityOffIcon())
		} else {
			reveal.SetIcon(theme.VisibilityIcon())
		}
		p.entry.Refresh()
		p.Refresh()
		p.Tapped(nil)
	}
	p.entry.ActionItem = reveal
	p.input = container.NewThemeOverride(p.entry, borderlessInputTheme{base: uitheme.Current(), password: &p.entry.Entry})
	return p
}

func (p *CenteredPassword) Entry() *widget.Entry   { return &p.entry.Entry }
func (p *CenteredPassword) Cursor() desktop.Cursor { return desktop.TextCursor }
func (p *CenteredPassword) Tapped(*fyne.PointEvent) {
	if cv := fyne.CurrentApp().Driver().CanvasForObject(p); cv != nil {
		p.Focus(cv)
	}
}

func (p *CenteredPassword) Focus(cv fyne.Canvas) {
	cv.Focus(p.entry)
}

func (p *CenteredPassword) CreateRenderer() fyne.WidgetRenderer {
	frame := canvas.NewRectangle(uitheme.CurrentPalette().Field)
	frame.CornerRadius = 3
	refreshInputFrame(frame, p.focused)
	content := container.New(centeredPasswordLayout{&p.entry.Entry}, frame, p.input)
	return &centeredPasswordRenderer{widget.NewSimpleRenderer(content), p, frame}
}

type centeredPasswordRenderer struct {
	fyne.WidgetRenderer
	field *CenteredPassword
	frame *canvas.Rectangle
}

func (r *centeredPasswordRenderer) Refresh() {
	refreshInputFrame(r.frame, r.field.focused)
	r.WidgetRenderer.Refresh()
}

func refreshInputFrame(frame *canvas.Rectangle, focused bool) {
	pal := uitheme.CurrentPalette()
	frame.FillColor = pal.Field
	frame.StrokeColor = pal.FieldBorder
	frame.StrokeWidth = 1
	if focused {
		frame.StrokeColor = pal.Accent
		frame.StrokeWidth = 1.5
	}
	frame.Refresh()
}

type centeredPasswordLayout struct{ entry *widget.Entry }

func (l centeredPasswordLayout) Layout(objects []fyne.CanvasObject, size fyne.Size) {
	objects[0].Resize(size)
	layoutCenteredEntry(objects[1], l.entry, size, 2)
}
func (centeredPasswordLayout) MinSize([]fyne.CanvasObject) fyne.Size {
	return fyne.NewSize(280, 40)
}

func layoutCenteredEntry(input fyne.CanvasObject, entry *widget.Entry, size fyne.Size, trailing float32) {
	th := entry.Theme()
	value := entry.Text
	if entry.Password {
		value = strings.Repeat("•", utf8.RuneCountInString(value))
	}
	width := fyne.MeasureText(value, th.Size(theme.SizeNameText), entry.TextStyle).Width
	pad := th.Size(theme.SizeNameInnerPadding)
	right := max(0, size.Width-trailing)
	reserved := 2 * pad
	if entry.ActionItem != nil {
		reserved += entry.ActionItem.MinSize().Width + th.Size(theme.SizeNameLineSpacing)
	}
	x := max(0, min((size.Width-width)/2-pad, right-width-reserved))
	h := min(size.Height, input.MinSize().Height)
	input.Move(fyne.NewPos(x, (size.Height-h)/2))
	input.Resize(fyne.NewSize(right-x, h))
}
