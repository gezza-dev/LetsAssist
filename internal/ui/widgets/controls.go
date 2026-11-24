package widgets

import (
	"image"
	"image/color"
	"math"
	"strings"
	"sync"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/layout"
	fynetheme "fyne.io/fyne/v2/theme"
	"fyne.io/fyne/v2/widget"

	uitheme "github.com/LetsAssistProject/letsassist/internal/ui/theme"
)

// HeaderIconKind selects which glyph HeaderCircleButton renders.
type HeaderIconKind uint8

const (
	IconGear HeaderIconKind = iota
	IconHome
)

// HeaderCircleButton renders the 36x36 circular Gear / Home button in the top chrome bar,
// replicating SettingsIconPaint in MainFormRendering.inc with 4x supersampled antialiasing.
type HeaderCircleButton struct {
	widget.BaseWidget
	kind    HeaderIconKind
	hovered bool
	onTap   func()
	OnHover func(bool)
}

func NewHeaderCircleButton(kind HeaderIconKind, onTap func()) *HeaderCircleButton {
	b := &HeaderCircleButton{kind: kind, onTap: onTap}
	b.ExtendBaseWidget(b)
	return b
}

func (b *HeaderCircleButton) SetIconKind(k HeaderIconKind) {
	if b.kind == k {
		return
	}
	b.kind = k
	b.Refresh()
}

func (b *HeaderCircleButton) Cursor() desktop.Cursor { return desktop.PointerCursor }

func (b *HeaderCircleButton) MouseIn(*desktop.MouseEvent) {
	b.hovered = true
	b.Refresh()
	if b.OnHover != nil {
		b.OnHover(true)
	}
}

func (b *HeaderCircleButton) MouseMoved(*desktop.MouseEvent) {}

func (b *HeaderCircleButton) MouseOut() {
	b.hovered = false
	b.Refresh()
	if b.OnHover != nil {
		b.OnHover(false)
	}
}

func (b *HeaderCircleButton) Tapped(*fyne.PointEvent) {
	if b.onTap != nil {
		b.onTap()
	}
}

func (b *HeaderCircleButton) MinSize() fyne.Size {
	return fyne.NewSize(36, 36)
}

func (b *HeaderCircleButton) CreateRenderer() fyne.WidgetRenderer {
	r := canvas.NewRaster(func(w, h int) image.Image {
		return renderHeaderCircleIcon(w, h, b.kind, b.hovered, uitheme.CurrentPalette())
	})
	return widget.NewSimpleRenderer(r)
}

type point2f struct{ x, y float64 }

func pointInPoly(px, py float64, poly []point2f) bool {
	inside := false
	j := len(poly) - 1
	for i := 0; i < len(poly); i++ {
		xi, yi := poly[i].x, poly[i].y
		xj, yj := poly[j].x, poly[j].y
		if ((yi > py) != (yj > py)) && (px < (xj-xi)*(py-yi)/(yj-yi+1e-12)+xi) {
			inside = !inside
		}
		j = i
	}
	return inside
}

func renderHeaderCircleIcon(w, h int, kind HeaderIconKind, hovered bool, pal uitheme.Palette) image.Image {
	if w <= 0 || h <= 0 {
		return image.NewNRGBA(image.Rect(0, 0, 1, 1))
	}
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	d := math.Min(float64(w), float64(h))
	cx, cy := float64(w)*0.5, float64(h)*0.5
	outerR := d*0.5 - 1.0
	strokeW := math.Max(1.0, d/34.0)
	innerR := outerR - strokeW

	bgCol := pal.CircleBtnBg
	if hovered {
		bgCol = pal.CircleBtnHover
	}
	borderCol := pal.FieldBorder
	fgCol := pal.ChromeText

	// Build exact gear / home polygons from SettingsIconPaint in MainFormRendering.inc.
	var gearTeeth []point2f
	var holeR float64
	var housePoly []point2f
	var doorMinX, doorMaxX, doorMinY, doorMaxY float64

	glyphScale := d - 2.0
	if kind == IconGear {
		gearTeeth = make([]point2f, 32)
		for i := 0; i < 32; i++ {
			ang := float64(i)*math.Pi/16.0 - math.Pi/2.0 - 3.0*math.Pi/32.0
			rad := glyphScale * 0.24
			if i%4 == 1 || i%4 == 2 {
				rad = glyphScale * 0.31
			}
			gearTeeth[i] = point2f{x: cx + math.Cos(ang)*rad, y: cy + math.Sin(ang)*rad}
		}
		holeR = math.Max(1.5, glyphScale*0.105)
	} else {
		rad := math.Max(2.0, glyphScale*0.30)
		housePoly = []point2f{
			{cx, cy - rad},
			{cx + rad, cy},
			{cx + rad*0.65, cy},
			{cx + rad*0.65, cy + rad*0.80},
			{cx - rad*0.65, cy + rad*0.80},
			{cx - rad*0.65, cy},
			{cx - rad, cy},
		}
		doorMinX = cx - rad*0.24
		doorMaxX = cx + rad*0.24
		doorMinY = cy + rad*0.20
		doorMaxY = cy + rad*0.82
	}

	const samples = 4
	const invSamples = 1.0 / float64(samples*samples)

	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			var rSum, gSum, bSum, aSum float64
			for sy := 0; sy < samples; sy++ {
				py := float64(y) + (float64(sy)+0.5)/float64(samples)
				for sx := 0; sx < samples; sx++ {
					px := float64(x) + (float64(sx)+0.5)/float64(samples)
					dx, dy := px-cx, py-cy
					dist := math.Hypot(dx, dy)
					if dist > outerR {
						continue
					}
					col := bgCol
					if dist > innerR {
						col = borderCol
					} else if kind == IconGear {
						if dist > holeR && pointInPoly(px, py, gearTeeth) {
							col = fgCol
						}
					} else {
						inDoor := px >= doorMinX && px <= doorMaxX && py >= doorMinY && py <= doorMaxY
						if !inDoor && pointInPoly(px, py, housePoly) {
							col = fgCol
						}
					}
					rSum += float64(col.R)
					gSum += float64(col.G)
					bSum += float64(col.B)
					aSum += 255.0
				}
			}
			a := uint8(math.Round(aSum * invSamples))
			if a == 0 {
				continue
			}
			cov := aSum / (255.0 * float64(samples*samples))
			if cov > 0 {
				img.SetNRGBA(x, y, color.NRGBA{
					R: uint8(math.Round((rSum * invSamples) / cov)),
					G: uint8(math.Round((gSum * invSamples) / cov)),
					B: uint8(math.Round((bSum * invSamples) / cov)),
					A: a,
				})
			}
		}
	}
	return img
}

// ActionButton renders LetsAssist's primary blue rounded button (#1F73BD normal,
// #328AD2 hover, #145999 pressed, white semibold label).
type ActionButton struct {
	widget.BaseWidget
	Text     string
	MinW     float32
	Height   float32
	TextSize float32
	OnTapped func()

	disabled bool
	danger   bool
	hovered  bool
	pressed  bool
}

func NewActionButton(text string, minW, height float32, onTapped func()) *ActionButton {
	ts := float32(13.5)
	if height >= 40 {
		ts = 14.5
	}
	b := &ActionButton{
		Text:     text,
		MinW:     minW,
		Height:   height,
		TextSize: ts,
		OnTapped: onTapped,
	}
	b.ExtendBaseWidget(b)
	return b
}

func (b *ActionButton) SetText(s string) {
	b.Text = s
	b.Refresh()
}

func (b *ActionButton) AccessibilityLabel() string { return b.Text }
func (b *ActionButton) AccessibilityRole() fyne.AccessibleRole {
	return fyne.AccessibleRoleButton
}

func (b *ActionButton) SetDanger(danger bool) {
	b.danger = danger
	b.Refresh()
}

func (b *ActionButton) Enable() {
	if !b.disabled {
		return
	}
	b.disabled = false
	b.Refresh()
}

func (b *ActionButton) Disable() {
	if b.disabled {
		return
	}
	b.disabled = true
	b.hovered = false
	b.pressed = false
	b.Refresh()
}

func (b *ActionButton) Disabled() bool { return b.disabled }

func (b *ActionButton) Cursor() desktop.Cursor {
	if b.disabled {
		return desktop.DefaultCursor
	}
	return desktop.PointerCursor
}

func (b *ActionButton) MouseIn(*desktop.MouseEvent) {
	if !b.disabled {
		b.hovered = true
		b.Refresh()
	}
}

func (b *ActionButton) MouseMoved(*desktop.MouseEvent) {}

func (b *ActionButton) MouseOut() {
	if b.hovered || b.pressed {
		b.hovered = false
		b.pressed = false
		b.Refresh()
	}
}

func (b *ActionButton) MouseDown(*desktop.MouseEvent) {
	if !b.disabled {
		b.pressed = true
		b.Refresh()
	}
}

func (b *ActionButton) MouseUp(*desktop.MouseEvent) {
	if b.pressed {
		b.pressed = false
		b.Refresh()
	}
}

func (b *ActionButton) Tapped(*fyne.PointEvent) {
	if !b.disabled && b.OnTapped != nil {
		b.OnTapped()
	}
}

type actionButtonRenderer struct {
	btn *ActionButton
	bg  *canvas.Rectangle
	txt *canvas.Text
}

func (b *ActionButton) CreateRenderer() fyne.WidgetRenderer {
	bg := canvas.NewRectangle(uitheme.CurrentPalette().ButtonNormal)
	bg.CornerRadius = 5
	txt := canvas.NewText(b.Text, color.White)
	txt.Alignment = fyne.TextAlignCenter
	txt.TextStyle = fyne.TextStyle{Bold: true}
	txt.TextSize = b.TextSize
	r := &actionButtonRenderer{btn: b, bg: bg, txt: txt}
	r.Refresh()
	return r
}

func (r *actionButtonRenderer) Layout(sz fyne.Size) {
	r.bg.Resize(sz)
	centerFieldText(r.txt, sz, 0, r.txt.TextSize*0.68)
	if r.btn.danger {
		// Optically center the Disconnect caption, including its descenders
		// in translations, within the red button.
		r.txt.Move(r.txt.Position().AddXY(0, -0.75))
	}
}

func (r *actionButtonRenderer) MinSize() fyne.Size {
	tm := r.txt.MinSize()
	w := tm.Width + 28
	if r.btn.MinW > w {
		w = r.btn.MinW
	}
	h := r.btn.Height
	if h <= 0 {
		h = 36
	}
	return fyne.NewSize(w, h)
}

func (r *actionButtonRenderer) Refresh() {
	pal := uitheme.CurrentPalette()
	normal, hover, pressed := pal.ButtonNormal, pal.ButtonHover, pal.ButtonPressed
	if r.btn.danger {
		normal = color.NRGBA{R: 0xB8, G: 0x28, B: 0x28, A: 0xFF}
		hover = color.NRGBA{R: 0xCC, G: 0x36, B: 0x36, A: 0xFF}
		pressed = color.NRGBA{R: 0x94, G: 0x1D, B: 0x1D, A: 0xFF}
	}
	switch {
	case r.btn.disabled:
		r.bg.FillColor = pal.ButtonDisabled
		r.txt.Color = color.NRGBA{R: 0xDF, G: 0xE6, B: 0xED, A: 0xCC}
	case r.btn.pressed:
		r.bg.FillColor = pressed
		r.txt.Color = color.White
	case r.btn.hovered:
		r.bg.FillColor = hover
		r.txt.Color = color.White
	default:
		r.bg.FillColor = normal
		r.txt.Color = color.White
	}
	r.txt.Text = r.btn.Text
	if r.btn.TextSize > 0 {
		r.txt.TextSize = r.btn.TextSize
	}
	r.Layout(r.btn.Size())
	r.bg.Refresh()
	r.txt.Refresh()
}

func (r *actionButtonRenderer) Objects() []fyne.CanvasObject { return []fyne.CanvasObject{r.bg, r.txt} }
func (r *actionButtonRenderer) Destroy()                     {}

func centerFieldText(txt *canvas.Text, size fyne.Size, inset, visibleHeight float32) {
	line, baseline := fyne.CurrentApp().Driver().RenderedTextSize(txt.Text, txt.TextSize, txt.TextStyle, txt.FontSource)
	txt.Move(fyne.NewPos(inset, (size.Height+visibleHeight)/2-baseline))
	txt.Resize(fyne.NewSize(max(0, size.Width-2*inset), line.Height))
}

// ProminentField renders the read-only centered 42dp ID and One-time password boxes on Home.
type ProminentField struct {
	widget.BaseWidget
	Value   string
	OnClick func()
}

func NewProminentField(value string, onClick func()) *ProminentField {
	f := &ProminentField{Value: value, OnClick: onClick}
	f.ExtendBaseWidget(f)
	return f
}

func (f *ProminentField) SetValue(v string) {
	f.Value = v
	f.Refresh()
}

func (f *ProminentField) Tapped(*fyne.PointEvent) {
	if f.OnClick != nil {
		f.OnClick()
	}
}

type prominentFieldRenderer struct {
	fld *ProminentField
	bg  *canvas.Rectangle
	txt *canvas.Text
}

func (f *ProminentField) CreateRenderer() fyne.WidgetRenderer {
	pal := uitheme.CurrentPalette()
	bg := canvas.NewRectangle(pal.Field)
	bg.StrokeColor = pal.FieldBorder
	bg.StrokeWidth = 1
	bg.CornerRadius = 3

	txt := canvas.NewText(f.Value, pal.Prominent)
	txt.Alignment = fyne.TextAlignCenter
	txt.TextSize = 19
	return &prominentFieldRenderer{fld: f, bg: bg, txt: txt}
}

func (r *prominentFieldRenderer) Layout(sz fyne.Size) {
	r.bg.Resize(sz)
	centerFieldText(r.txt, sz, 8, r.txt.TextSize*0.68)
}

func (r *prominentFieldRenderer) MinSize() fyne.Size {
	return fyne.NewSize(220, 42)
}

func (r *prominentFieldRenderer) Refresh() {
	pal := uitheme.CurrentPalette()
	r.bg.FillColor = pal.Field
	r.bg.StrokeColor = pal.FieldBorder
	r.txt.Color = pal.Prominent
	r.txt.Text = r.fld.Value
	r.Layout(r.fld.Size())
	r.bg.Refresh()
	r.txt.Refresh()
}

func (r *prominentFieldRenderer) Objects() []fyne.CanvasObject {
	return []fyne.CanvasObject{r.bg, r.txt}
}

func (r *prominentFieldRenderer) Destroy() {}

// borderlessInputTheme leaves the outer frame to the enclosing widget.
// Fyne also uses the input border width for the native blinking caret.
type borderlessInputTheme struct {
	base     fyne.Theme
	password *widget.Entry
}

func (t borderlessInputTheme) Color(n fyne.ThemeColorName, v fyne.ThemeVariant) color.Color {
	switch n {
	case fynetheme.ColorNameInputBackground, fynetheme.ColorNameInputBorder:
		return color.Transparent
	default:
		return t.base.Color(n, v)
	}
}

func (t borderlessInputTheme) Font(s fyne.TextStyle) fyne.Resource { return t.base.Font(s) }
func (t borderlessInputTheme) Icon(n fyne.ThemeIconName) fyne.Resource {
	return t.base.Icon(n)
}
func (t borderlessInputTheme) Size(n fyne.ThemeSizeName) float32 {
	switch n {
	case fynetheme.SizeNameText:
		if t.password != nil && t.password.Password {
			return 20
		}
		return 18
	default:
		return t.base.Size(n)
	}
}

type focusNotifyEntry struct {
	widget.Entry
	onFocusChange func(focused bool)
}

func newFocusNotifyEntry(onFocusChange func(bool)) *focusNotifyEntry {
	e := &focusNotifyEntry{onFocusChange: onFocusChange}
	e.ExtendBaseWidget(e)
	return e
}

func (e *focusNotifyEntry) CreateRenderer() fyne.WidgetRenderer {
	renderer := e.Entry.CreateRenderer()
	// Fyne 2.8 draws the entry background and border as its first two
	// objects. Hide the inner border while retaining its width for the caret.
	objects := renderer.Objects()
	if len(objects) >= 2 {
		if border, ok := objects[1].(*canvas.Rectangle); ok {
			border.Hide()
		}
	}
	return renderer
}

func (e *focusNotifyEntry) FocusGained() {
	e.Entry.FocusGained()
	if e.onFocusChange != nil {
		e.onFocusChange(true)
	}
}

func (e *focusNotifyEntry) FocusLost() {
	e.Entry.FocusLost()
	if e.onFocusChange != nil {
		e.onFocusChange(false)
	}
}

type chevronButton struct {
	widget.BaseWidget
	onTap func()
}

func newChevronButton(onTap func()) *chevronButton {
	c := &chevronButton{onTap: onTap}
	c.ExtendBaseWidget(c)
	return c
}

func (c *chevronButton) Cursor() desktop.Cursor { return desktop.PointerCursor }
func (c *chevronButton) Tapped(*fyne.PointEvent) {
	if c.onTap != nil {
		c.onTap()
	}
}
func (c *chevronButton) MinSize() fyne.Size { return fyne.NewSize(26, 40) }
func (c *chevronButton) CreateRenderer() fyne.WidgetRenderer {
	r := canvas.NewRaster(func(w, h int) image.Image {
		if w <= 0 || h <= 0 {
			return image.NewNRGBA(image.Rect(0, 0, 1, 1))
		}
		img := image.NewNRGBA(image.Rect(0, 0, w, h))
		pal := uitheme.CurrentPalette()
		fg := pal.Text
		cx, cy := float64(w)*0.45, float64(h)*0.52
		span := math.Min(float64(w), float64(h)) * 0.16
		thick := math.Max(1.2, math.Min(float64(w), float64(h))*0.045)
		// Draw crisp 'v' chevron (two line segments: (cx-span, cy-span*0.55) -> (cx, cy+span*0.55) -> (cx+span, cy-span*0.55))
		x0, y0 := cx-span, cy-span*0.5
		x1, y1 := cx, cy+span*0.55
		x2, y2 := cx+span, cy-span*0.5
		for py := 0; py < h; py++ {
			for px := 0; px < w; px++ {
				fx, fy := float64(px)+0.5, float64(py)+0.5
				d := math.Min(distToSegment(fx, fy, x0, y0, x1, y1), distToSegment(fx, fy, x1, y1, x2, y2))
				if d <= thick+0.8 {
					alpha := 1.0
					if d > thick-0.4 {
						alpha = math.Max(0, 1.0-(d-(thick-0.4))/1.2)
					}
					img.SetNRGBA(px, py, color.NRGBA{R: fg.R, G: fg.G, B: fg.B, A: uint8(math.Round(alpha * 255))})
				}
			}
		}
		return img
	})
	return widget.NewSimpleRenderer(r)
}

func distToSegment(px, py, x1, y1, x2, y2 float64) float64 {
	dx, dy := x2-x1, y2-y1
	l2 := dx*dx + dy*dy
	if l2 == 0 {
		return math.Hypot(px-x1, py-y1)
	}
	t := ((px-x1)*dx + (py-y1)*dy) / l2
	if t < 0 {
		t = 0
	} else if t > 1 {
		t = 1
	}
	return math.Hypot(px-(x1+t*dx), py-(y1+t*dy))
}

// RemoteTargetField renders the centered "Remote ID or address" combo field on Home.
type RemoteTargetField struct {
	widget.BaseWidget
	placeholder string
	options     []string
	entry       *focusNotifyEntry
	entryWrap   fyne.CanvasObject
	chevron     *chevronButton
	focused     bool
	win         fyne.Window
	OnSubmitted func(text string)
}

func NewRemoteTargetField(win fyne.Window, placeholder string, options []string, onSubmitted func(string)) *RemoteTargetField {
	f := &RemoteTargetField{
		placeholder: placeholder,
		options:     append([]string(nil), options...),
		win:         win,
		OnSubmitted: onSubmitted,
	}
	f.entry = newFocusNotifyEntry(func(foc bool) {
		f.focused = foc
		f.Refresh()
	})
	f.entry.OnChanged = func(_ string) {
		f.Refresh()
	}
	f.entry.OnSubmitted = func(s string) {
		if f.OnSubmitted != nil {
			f.OnSubmitted(s)
		}
	}
	f.entryWrap = container.NewThemeOverride(f.entry, borderlessInputTheme{base: uitheme.Current()})
	f.chevron = newChevronButton(f.openDropdown)
	f.ExtendBaseWidget(f)
	return f
}

func (f *RemoteTargetField) Text() string { return f.entry.Text }

func (f *RemoteTargetField) SetText(s string) {
	f.entry.SetText(s)
	f.Refresh()
}

func (f *RemoteTargetField) SetPlaceholder(s string) {
	f.placeholder = s
	f.Refresh()
}

func (f *RemoteTargetField) SetOptions(opts []string) {
	f.options = append([]string(nil), opts...)
}

func (f *RemoteTargetField) Tapped(*fyne.PointEvent) {
	if f.win != nil && f.win.Canvas() != nil {
		f.win.Canvas().Focus(f.entry)
	}
}

func (f *RemoteTargetField) openDropdown() {
	if len(f.options) == 0 || f.win == nil || f.win.Canvas() == nil {
		if f.win != nil && f.win.Canvas() != nil {
			f.win.Canvas().Focus(f.entry)
		}
		return
	}
	cv := f.win.Canvas()
	var popup *widget.PopUp
	rows := make([]fyne.CanvasObject, 0, len(f.options))
	for _, value := range f.options {
		rows = append(rows, widget.NewButton(value, func() {
			popup.Hide()
			f.SetText(value)
			cv.Focus(f.entry)
		}))
	}
	const maxVisibleTargets = 5
	rowLayout := layout.NewVBoxLayout()
	visibleHeight := rowLayout.MinSize(rows[:min(maxVisibleTargets, len(rows))]).Height
	scroll := container.NewVScroll(container.New(rowLayout, rows...))
	popup = widget.NewPopUp(scroll, cv)
	pos := fyne.CurrentApp().Driver().AbsolutePositionForObject(f)
	below := pos.Y + f.Size().Height + 2
	height := min(visibleHeight, max(cv.Size().Height-below, pos.Y-2))
	if below+height > cv.Size().Height {
		below = pos.Y - height - 2
	}
	popup.Resize(fyne.NewSize(f.Size().Width, height))
	popup.ShowAtPosition(fyne.NewPos(pos.X, below))
}

type remoteTargetRenderer struct {
	fld *RemoteTargetField
	bg  *canvas.Rectangle
	ph  *canvas.Text
}

func (f *RemoteTargetField) CreateRenderer() fyne.WidgetRenderer {
	pal := uitheme.CurrentPalette()
	bg := canvas.NewRectangle(pal.Field)
	bg.StrokeColor = pal.FieldBorder
	bg.StrokeWidth = 1
	bg.CornerRadius = 3

	ph := canvas.NewText(f.placeholder, pal.Muted)
	ph.Alignment = fyne.TextAlignCenter
	ph.TextSize = 18

	return &remoteTargetRenderer{fld: f, bg: bg, ph: ph}
}

func (r *remoteTargetRenderer) Layout(sz fyne.Size) {
	r.bg.Resize(sz)
	chevW := float32(28)
	r.fld.chevron.Move(fyne.NewPos(sz.Width-chevW-2, 1))
	r.fld.chevron.Resize(fyne.NewSize(chevW, sz.Height-2))

	phH := r.ph.MinSize().Height
	r.ph.Move(fyne.NewPos(0, (sz.Height-phH)/2))
	r.ph.Resize(fyne.NewSize(sz.Width, phH))

	layoutCenteredEntry(r.fld.entryWrap, &r.fld.entry.Entry, sz, chevW+2)
}

func (r *remoteTargetRenderer) MinSize() fyne.Size {
	return fyne.NewSize(220, 42)
}

func (r *remoteTargetRenderer) Refresh() {
	refreshInputFrame(r.bg, r.fld.focused)
	r.ph.Text = r.fld.placeholder
	r.ph.Color = uitheme.CurrentPalette().Muted
	r.ph.Hidden = r.fld.entry.Text != "" || r.fld.focused
	r.Layout(r.fld.Size())
	r.ph.Refresh()
	r.fld.entryWrap.Refresh()
	r.fld.chevron.Refresh()
}

func (r *remoteTargetRenderer) Objects() []fyne.CanvasObject {
	return []fyne.CanvasObject{r.bg, r.ph, r.fld.entryWrap, r.fld.chevron}
}

func (r *remoteTargetRenderer) Destroy() {}

// UnderlineLink renders a clickable underlined sky-blue link ("Copy ID and password").
type UnderlineLink struct {
	widget.BaseWidget
	Text     string
	OnTapped func()
	hovered  bool
}

func NewUnderlineLink(text string, onTapped func()) *UnderlineLink {
	l := &UnderlineLink{Text: text, OnTapped: onTapped}
	l.ExtendBaseWidget(l)
	return l
}

func (l *UnderlineLink) SetText(s string) {
	l.Text = s
	l.Refresh()
}

func (l *UnderlineLink) Cursor() desktop.Cursor         { return desktop.PointerCursor }
func (l *UnderlineLink) MouseIn(*desktop.MouseEvent)    { l.hovered = true; l.Refresh() }
func (l *UnderlineLink) MouseMoved(*desktop.MouseEvent) {}
func (l *UnderlineLink) MouseOut()                      { l.hovered = false; l.Refresh() }
func (l *UnderlineLink) Tapped(*fyne.PointEvent) {
	if l.OnTapped != nil {
		l.OnTapped()
	}
}

type underlineLinkRenderer struct {
	lnk  *UnderlineLink
	txt  *canvas.Text
	line *canvas.Rectangle
}

func (l *UnderlineLink) CreateRenderer() fyne.WidgetRenderer {
	pal := uitheme.CurrentPalette()
	txt := canvas.NewText(l.Text, pal.Link)
	txt.TextSize = 13.5
	line := canvas.NewRectangle(pal.Link)
	return &underlineLinkRenderer{lnk: l, txt: txt, line: line}
}

func (r *underlineLinkRenderer) Layout(_ fyne.Size) {
	tm := r.txt.MinSize()
	r.txt.Move(fyne.NewPos(0, 0))
	r.txt.Resize(tm)
	r.line.Move(fyne.NewPos(0, tm.Height-2))
	r.line.Resize(fyne.NewSize(tm.Width, 1))
}

func (r *underlineLinkRenderer) MinSize() fyne.Size {
	tm := r.txt.MinSize()
	return fyne.NewSize(tm.Width, tm.Height+2)
}

func (r *underlineLinkRenderer) Refresh() {
	pal := uitheme.CurrentPalette()
	col := pal.Link
	if r.lnk.hovered {
		col = color.NRGBA{
			R: uint8(math.Min(255, float64(col.R)+24)),
			G: uint8(math.Min(255, float64(col.G)+24)),
			B: uint8(math.Min(255, float64(col.B)+24)),
			A: 0xFF,
		}
	}
	r.txt.Text = r.lnk.Text
	r.txt.Color = col
	r.line.FillColor = col
	r.txt.Refresh()
	r.line.Refresh()
}

func (r *underlineLinkRenderer) Objects() []fyne.CanvasObject {
	return []fyne.CanvasObject{r.txt, r.line}
}
func (r *underlineLinkRenderer) Destroy() {}

// SidebarMenu renders the Settings left navigation column matching SettingsMenuDrawItem
// in MainFormRendering.inc (blue #1F73BD 1dp rounded outline + bold text when selected).
type SidebarMenu struct {
	widget.BaseWidget
	items     []string
	selected  int
	hoverIdx  int
	onChanged func(index int)
}

func NewSidebarMenu(items []string, selected int, onChanged func(index int)) *SidebarMenu {
	m := &SidebarMenu{
		items:     append([]string(nil), items...),
		selected:  selected,
		hoverIdx:  -1,
		onChanged: onChanged,
	}
	m.ExtendBaseWidget(m)
	return m
}

func (m *SidebarMenu) SetItems(items []string) {
	m.items = append([]string(nil), items...)
	if m.selected >= len(m.items) {
		m.selected = 0
	}
	m.Refresh()
}

func (m *SidebarMenu) Select(idx int) {
	if idx < 0 || idx >= len(m.items) {
		return
	}
	m.selected = idx
	m.Refresh()
	if m.onChanged != nil {
		m.onChanged(idx)
	}
}

func (m *SidebarMenu) Selected() int { return m.selected }

func (m *SidebarMenu) Cursor() desktop.Cursor {
	if m.hoverIdx >= 0 {
		return desktop.PointerCursor
	}
	return desktop.DefaultCursor
}

const (
	sidebarTopInset  = float32(12)
	sidebarRowHeight = float32(43)
)

func (m *SidebarMenu) itemAtY(y float32) int {
	if y < sidebarTopInset {
		return -1
	}
	idx := int((y - sidebarTopInset) / sidebarRowHeight)
	if idx < 0 || idx >= len(m.items) {
		return -1
	}
	return idx
}

func (m *SidebarMenu) MouseIn(ev *desktop.MouseEvent) {
	m.MouseMoved(ev)
}

func (m *SidebarMenu) MouseMoved(ev *desktop.MouseEvent) {
	idx := m.itemAtY(ev.Position.Y)
	if idx != m.hoverIdx {
		m.hoverIdx = idx
		m.Refresh()
	}
}

func (m *SidebarMenu) MouseOut() {
	if m.hoverIdx != -1 {
		m.hoverIdx = -1
		m.Refresh()
	}
}

func (m *SidebarMenu) Tapped(ev *fyne.PointEvent) {
	idx := m.itemAtY(ev.Position.Y)
	if idx >= 0 && idx != m.selected {
		m.Select(idx)
	}
}

type sidebarMenuRenderer struct {
	menu    *SidebarMenu
	bg      *canvas.Rectangle
	outline *canvas.Rectangle
	labels  []*canvas.Text
}

func (m *SidebarMenu) CreateRenderer() fyne.WidgetRenderer {
	pal := uitheme.CurrentPalette()
	bg := canvas.NewRectangle(pal.Surface)
	outline := canvas.NewRectangle(color.Transparent)
	outline.StrokeColor = pal.Accent
	outline.StrokeWidth = 1
	outline.CornerRadius = 3
	r := &sidebarMenuRenderer{menu: m, bg: bg, outline: outline}
	r.syncLabels()
	return r
}

func (r *sidebarMenuRenderer) syncLabels() {
	pal := uitheme.CurrentPalette()
	for len(r.labels) < len(r.menu.items) {
		t := canvas.NewText("", pal.Text)
		t.TextSize = 14
		r.labels = append(r.labels, t)
	}
	r.labels = r.labels[:len(r.menu.items)]
	for i, txt := range r.menu.items {
		lbl := r.labels[i]
		lbl.Text = txt
		lbl.Color = pal.Text
		lbl.TextStyle = fyne.TextStyle{Bold: i == r.menu.selected || i == r.menu.hoverIdx}
	}
}

func (r *sidebarMenuRenderer) Layout(sz fyne.Size) {
	r.bg.Resize(sz)
	for i, lbl := range r.labels {
		rowY := sidebarTopInset + float32(i)*sidebarRowHeight
		th := lbl.MinSize().Height
		lbl.Move(fyne.NewPos(18, rowY+(sidebarRowHeight-th)/2))
		lbl.Resize(fyne.NewSize(sz.Width-24, th))
	}
	if r.menu.selected >= 0 && r.menu.selected < len(r.labels) {
		rowY := sidebarTopInset + float32(r.menu.selected)*sidebarRowHeight
		r.outline.Hidden = false
		r.outline.Move(fyne.NewPos(6, rowY+3))
		r.outline.Resize(fyne.NewSize(sz.Width-12, sidebarRowHeight-6))
	} else {
		r.outline.Hidden = true
	}
}

func (r *sidebarMenuRenderer) MinSize() fyne.Size {
	return fyne.NewSize(172, sidebarTopInset+float32(len(r.menu.items))*sidebarRowHeight+12)
}

func (r *sidebarMenuRenderer) Refresh() {
	pal := uitheme.CurrentPalette()
	r.bg.FillColor = pal.Surface
	r.outline.StrokeColor = pal.Accent
	r.syncLabels()
	r.Layout(r.menu.Size())
	r.bg.Refresh()
	r.outline.Refresh()
	for _, lbl := range r.labels {
		lbl.Refresh()
	}
}

func (r *sidebarMenuRenderer) Objects() []fyne.CanvasObject {
	objs := make([]fyne.CanvasObject, 0, 2+len(r.labels))
	objs = append(objs, r.bg, r.outline)
	for _, l := range r.labels {
		objs = append(objs, l)
	}
	return objs
}

func (r *sidebarMenuRenderer) Destroy() {}

// SectionCard renders a flat theme-reactive section card (#292D33 in Dark, #EEEEEE in Light)
// with 18dp internal padding on all sides, matching Section* panels in MainForm.lfm.
type SectionCard struct {
	widget.BaseWidget
	Content fyne.CanvasObject
	Pad     float32
}

func NewSectionCard(content fyne.CanvasObject) *SectionCard {
	c := &SectionCard{Content: content, Pad: 14}
	c.ExtendBaseWidget(c)
	return c
}

type sectionCardRenderer struct {
	card *SectionCard
	bg   *canvas.Rectangle
}

func (c *SectionCard) CreateRenderer() fyne.WidgetRenderer {
	bg := canvas.NewRectangle(uitheme.CurrentPalette().Section)
	return &sectionCardRenderer{card: c, bg: bg}
}

func (r *sectionCardRenderer) Layout(sz fyne.Size) {
	r.bg.Resize(sz)
	if r.card.Content != nil {
		p := r.card.Pad
		r.card.Content.Move(fyne.NewPos(p, p))
		r.card.Content.Resize(fyne.NewSize(
			float32(math.Max(0, float64(sz.Width-2*p))),
			float32(math.Max(0, float64(sz.Height-2*p))),
		))
	}
}

func (r *sectionCardRenderer) MinSize() fyne.Size {
	p := r.card.Pad
	if r.card.Content == nil {
		return fyne.NewSize(2*p, 2*p)
	}
	cm := r.card.Content.MinSize()
	return fyne.NewSize(cm.Width+2*p, cm.Height+2*p)
}

func (r *sectionCardRenderer) Refresh() {
	r.bg.FillColor = uitheme.CurrentPalette().Section
	r.bg.Refresh()
	if r.card.Content != nil {
		r.card.Content.Refresh()
	}
}

func (r *sectionCardRenderer) Objects() []fyne.CanvasObject {
	if r.card.Content == nil {
		return []fyne.CanvasObject{r.bg}
	}
	return []fyne.CanvasObject{r.bg, r.card.Content}
}

func (r *sectionCardRenderer) Destroy() {}

// ThemedBox paints a theme-reactive background role ("chrome", "surface", "window", "divider-v", "divider-h").
type ThemedBox struct {
	widget.BaseWidget
	Role    string
	Content fyne.CanvasObject
	MinSz   fyne.Size
}

func NewThemedBox(role string, minSz fyne.Size, content fyne.CanvasObject) *ThemedBox {
	b := &ThemedBox{Role: role, Content: content, MinSz: minSz}
	b.ExtendBaseWidget(b)
	return b
}

type themedBoxRenderer struct {
	box *ThemedBox
	bg  *canvas.Rectangle
}

func (b *ThemedBox) roleColor() color.Color {
	pal := uitheme.CurrentPalette()
	switch b.Role {
	case "chrome":
		return pal.Chrome
	case "window":
		return pal.Window
	case "section":
		return pal.Section
	case "divider":
		return pal.Divider
	default:
		return pal.Surface
	}
}

func (b *ThemedBox) CreateRenderer() fyne.WidgetRenderer {
	bg := canvas.NewRectangle(b.roleColor())
	return &themedBoxRenderer{box: b, bg: bg}
}

func (r *themedBoxRenderer) Layout(sz fyne.Size) {
	r.bg.Resize(sz)
	if r.box.Content != nil {
		r.box.Content.Move(fyne.NewPos(0, 0))
		r.box.Content.Resize(sz)
	}
}

func (r *themedBoxRenderer) MinSize() fyne.Size {
	w, h := r.box.MinSz.Width, r.box.MinSz.Height
	if r.box.Content != nil {
		cm := r.box.Content.MinSize()
		if cm.Width > w {
			w = cm.Width
		}
		if cm.Height > h {
			h = cm.Height
		}
	}
	return fyne.NewSize(w, h)
}

func (r *themedBoxRenderer) Refresh() {
	r.bg.FillColor = r.box.roleColor()
	r.bg.Refresh()
	if r.box.Content != nil {
		r.box.Content.Refresh()
	}
}

func (r *themedBoxRenderer) Objects() []fyne.CanvasObject {
	if r.box.Content == nil {
		return []fyne.CanvasObject{r.bg}
	}
	return []fyne.CanvasObject{r.bg, r.box.Content}
}

func (r *themedBoxRenderer) Destroy() {}

// StatusLED renders a status circle (10x10 or 11x11dp)
// with optional hover notification for status bar hints.
type StatusLED struct {
	widget.BaseWidget
	mu      sync.Mutex
	col     color.NRGBA
	size    float32
	hint    string
	onHover func(hovered bool, hint string)
}

func NewStatusLED(col color.NRGBA, diameter float32, onHover func(hovered bool, hint string)) *StatusLED {
	l := &StatusLED{col: col, size: diameter, onHover: onHover}
	l.ExtendBaseWidget(l)
	return l
}

func (l *StatusLED) SetState(col color.NRGBA, hint string) {
	l.mu.Lock()
	changed := l.col != col || l.hint != hint
	l.col = col
	l.hint = hint
	l.mu.Unlock()
	if changed {
		l.Refresh()
	}
}

func (l *StatusLED) MouseIn(*desktop.MouseEvent) {
	l.mu.Lock()
	h := l.hint
	cb := l.onHover
	l.mu.Unlock()
	if cb != nil {
		cb(true, h)
	}
}

func (l *StatusLED) MouseMoved(*desktop.MouseEvent) {}

func (l *StatusLED) MouseOut() {
	l.mu.Lock()
	cb := l.onHover
	l.mu.Unlock()
	if cb != nil {
		cb(false, "")
	}
}

func (l *StatusLED) MinSize() fyne.Size {
	return fyne.NewSize(l.size, l.size)
}

func (l *StatusLED) CreateRenderer() fyne.WidgetRenderer {
	return &statusLEDRenderer{led: l, dot: canvas.NewCircle(l.col)}
}

type statusLEDRenderer struct {
	led *StatusLED
	dot *canvas.Circle
}

func (r *statusLEDRenderer) MinSize() fyne.Size           { return r.led.MinSize() }
func (r *statusLEDRenderer) Objects() []fyne.CanvasObject { return []fyne.CanvasObject{r.dot} }
func (r *statusLEDRenderer) Destroy()                     {}
func (r *statusLEDRenderer) Layout(size fyne.Size) {
	d := min(r.led.size, size.Width, size.Height)
	r.dot.Move(fyne.NewPos((size.Width-d)/2, (size.Height-d)/2))
	r.dot.Resize(fyne.NewSquareSize(d))
}
func (r *statusLEDRenderer) Refresh() {
	r.led.mu.Lock()
	r.dot.FillColor = r.led.col
	r.led.mu.Unlock()
	r.dot.Refresh()
}

// RadioStack renders a clean vertical radio button group matching macOS dark/light appearance
// (#1F73BD blue circle with white center dot when selected, muted slate circle when unselected).
type RadioStack struct {
	widget.BaseWidget
	options   []string
	selected  int
	onChanged func(index int, value string)
	rows      []*radioRow
}

type radioRow struct {
	widget.BaseWidget
	label    string
	selected bool
	onTap    func()
}

func newRadioRow(label string, selected bool, onTap func()) *radioRow {
	r := &radioRow{label: label, selected: selected, onTap: onTap}
	r.ExtendBaseWidget(r)
	return r
}

func (r *radioRow) Cursor() desktop.Cursor { return desktop.PointerCursor }
func (r *radioRow) Tapped(*fyne.PointEvent) {
	if r.onTap != nil {
		r.onTap()
	}
}

type radioRowRenderer struct {
	row  *radioRow
	icon *canvas.Raster
	txt  *canvas.Text
}

func (r *radioRow) CreateRenderer() fyne.WidgetRenderer {
	icon := canvas.NewRaster(func(w, h int) image.Image {
		return renderRadioCircle(w, h, r.selected, uitheme.CurrentPalette())
	})
	txt := canvas.NewText(r.label, uitheme.CurrentPalette().Text)
	txt.TextSize = 13.5
	return &radioRowRenderer{row: r, icon: icon, txt: txt}
}

func (rr *radioRowRenderer) Layout(sz fyne.Size) {
	d := float32(16)
	rr.icon.Move(fyne.NewPos(0, (sz.Height-d)/2))
	rr.icon.Resize(fyne.NewSize(d, d))
	th := rr.txt.MinSize().Height
	rr.txt.Move(fyne.NewPos(d+8, (sz.Height-th)/2))
	rr.txt.Resize(fyne.NewSize(sz.Width-d-8, th))
}

func (rr *radioRowRenderer) MinSize() fyne.Size {
	tm := rr.txt.MinSize()
	h := tm.Height + 6
	if h < 24 {
		h = 24
	}
	return fyne.NewSize(16+8+tm.Width, h)
}

func (rr *radioRowRenderer) Refresh() {
	rr.txt.Text = rr.row.label
	rr.txt.Color = uitheme.CurrentPalette().Text
	rr.icon.Refresh()
	rr.txt.Refresh()
}

func (rr *radioRowRenderer) Objects() []fyne.CanvasObject {
	return []fyne.CanvasObject{rr.icon, rr.txt}
}
func (rr *radioRowRenderer) Destroy() {}

func renderRadioCircle(w, h int, selected bool, pal uitheme.Palette) image.Image {
	if w <= 0 || h <= 0 {
		return image.NewNRGBA(image.Rect(0, 0, 1, 1))
	}
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	d := math.Min(float64(w), float64(h))
	cx, cy := float64(w)*0.5, float64(h)*0.5
	outerR := d*0.5 - 0.5
	borderW := math.Max(1.0, d/15.0)
	innerR := outerR - borderW
	dotR := d * 0.19

	const samples = 4
	const invSamples = 1.0 / float64(samples*samples)

	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			var rSum, gSum, bSum, aSum float64
			for sy := 0; sy < samples; sy++ {
				py := float64(y) + (float64(sy)+0.5)/float64(samples) - cy
				for sx := 0; sx < samples; sx++ {
					px := float64(x) + (float64(sx)+0.5)/float64(samples) - cx
					dist := math.Hypot(px, py)
					if dist > outerR {
						continue
					}
					var col color.NRGBA
					if selected {
						if dist <= dotR {
							col = color.NRGBA{R: 0xFF, G: 0xFF, B: 0xFF, A: 0xFF}
						} else {
							col = pal.Accent
						}
					} else {
						if dist > innerR {
							col = pal.ControlBorder
						} else {
							col = pal.ControlBg
						}
					}
					rSum += float64(col.R)
					gSum += float64(col.G)
					bSum += float64(col.B)
					aSum += 255.0
				}
			}
			a := uint8(math.Round(aSum * invSamples))
			if a == 0 {
				continue
			}
			cov := aSum / (255.0 * float64(samples*samples))
			img.SetNRGBA(x, y, color.NRGBA{
				R: uint8(math.Round((rSum * invSamples) / cov)),
				G: uint8(math.Round((gSum * invSamples) / cov)),
				B: uint8(math.Round((bSum * invSamples) / cov)),
				A: a,
			})
		}
	}
	return img
}

func NewRadioStack(options []string, selected int, onChanged func(index int, value string)) *RadioStack {
	rs := &RadioStack{
		options:   append([]string(nil), options...),
		selected:  selected,
		onChanged: onChanged,
	}
	rs.rebuildRows()
	rs.ExtendBaseWidget(rs)
	return rs
}

func (rs *RadioStack) rebuildRows() {
	rs.rows = make([]*radioRow, len(rs.options))
	for i, opt := range rs.options {
		idx := i
		rs.rows[i] = newRadioRow(opt, i == rs.selected, func() {
			if rs.selected == idx {
				return
			}
			rs.selected = idx
			for j, r := range rs.rows {
				r.selected = j == idx
				r.Refresh()
			}
			if rs.onChanged != nil {
				rs.onChanged(idx, rs.options[idx])
			}
		})
	}
}

func (rs *RadioStack) SetSelected(idx int) {
	if idx < 0 || idx >= len(rs.rows) {
		return
	}
	rs.selected = idx
	for j, r := range rs.rows {
		r.selected = j == idx
		r.Refresh()
	}
}

func (rs *RadioStack) CreateRenderer() fyne.WidgetRenderer {
	objs := make([]fyne.CanvasObject, len(rs.rows))
	for i, r := range rs.rows {
		objs[i] = r
	}
	return widget.NewSimpleRenderer(container.NewVBox(objs...))
}

// LabeledCheck renders a crisp rounded-square checkbox matching the original screenshots.
type LabeledCheck struct {
	disabled bool
	widget.BaseWidget
	Text      string
	Checked   bool
	OnChanged func(checked bool)
}

func NewLabeledCheck(text string, checked bool, onChanged func(bool)) *LabeledCheck {
	c := &LabeledCheck{Text: text, Checked: checked, OnChanged: onChanged}
	c.ExtendBaseWidget(c)
	return c
}

func (c *LabeledCheck) SetChecked(v bool) {
	if c.Checked == v {
		return
	}
	c.Checked = v
	c.Refresh()
}

func (c *LabeledCheck) SetDisabled(v bool) { c.disabled = v; c.Refresh() }
func (c *LabeledCheck) Cursor() desktop.Cursor {
	if c.disabled {
		return desktop.DefaultCursor
	}
	return desktop.PointerCursor
}

func (c *LabeledCheck) Tapped(*fyne.PointEvent) {
	if c.disabled {
		return
	}
	c.Checked = !c.Checked
	c.Refresh()
	if c.OnChanged != nil {
		c.OnChanged(c.Checked)
	}
}

type labeledCheckRenderer struct {
	chk *LabeledCheck
	box *canvas.Raster
	lbl *widget.Label
}

func (c *LabeledCheck) CreateRenderer() fyne.WidgetRenderer {
	box := canvas.NewRaster(func(w, h int) image.Image {
		return renderCheckSquare(w, h, c.Checked, uitheme.CurrentPalette())
	})
	lbl := widget.NewLabel(c.Text)
	lbl.Wrapping = fyne.TextWrapWord
	return &labeledCheckRenderer{chk: c, box: box, lbl: lbl}
}

func (r *labeledCheckRenderer) Layout(sz fyne.Size) {
	const boxSize, labelX = 16, 20
	r.box.Move(fyne.NewPos(0, max(0, (sz.Height-boxSize)/2)))
	r.box.Resize(fyne.NewSize(boxSize, boxSize))

	width := max(0, sz.Width-labelX)
	// Set the width before measuring the height of wrapped text.
	r.lbl.Resize(fyne.NewSize(width, sz.Height))
	height := min(sz.Height, r.lbl.MinSize().Height)
	r.lbl.Move(fyne.NewPos(labelX, (sz.Height-height)/2))
	r.lbl.Resize(fyne.NewSize(width, height))
}

func (r *labeledCheckRenderer) MinSize() fyne.Size {
	lm := r.lbl.MinSize()
	h := lm.Height
	if h < 26 {
		h = 26
	}
	return fyne.NewSize(20+lm.Width, h)
}

func (r *labeledCheckRenderer) Refresh() {
	if r.chk.disabled {
		r.lbl.Importance = widget.LowImportance
	} else {
		r.lbl.Importance = widget.MediumImportance
	}
	r.lbl.SetText(r.chk.Text)
	r.Layout(r.chk.Size())
	r.box.Refresh()
}

func (r *labeledCheckRenderer) Objects() []fyne.CanvasObject {
	return []fyne.CanvasObject{r.box, r.lbl}
}
func (r *labeledCheckRenderer) Destroy() {}

func renderCheckSquare(w, h int, checked bool, pal uitheme.Palette) image.Image {
	if w <= 0 || h <= 0 {
		return image.NewNRGBA(image.Rect(0, 0, 1, 1))
	}
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	s := math.Min(float64(w), float64(h))
	rad := s * 0.22
	borderW := math.Max(1.0, s/15.0)
	strokeT := math.Max(1.2, s*0.09)

	// Checkmark points: (0.24, 0.53) -> (0.43, 0.72) -> (0.77, 0.30)
	x0, y0 := s*0.24, s*0.53
	x1, y1 := s*0.43, s*0.72
	x2, y2 := s*0.77, s*0.30

	for py := 0; py < h; py++ {
		for px := 0; px < w; px++ {
			fx, fy := float64(px)+0.5, float64(py)+0.5
			sd := roundedRectSDF(fx-s*0.5, fy-s*0.5, s*0.5-0.5, s*0.5-0.5, rad)
			if sd > 0.6 {
				continue
			}
			alpha := 1.0
			if sd > -0.4 {
				alpha = math.Max(0, 1.0-(sd+0.4))
			}
			var col color.NRGBA
			if checked {
				dMark := math.Min(distToSegment(fx, fy, x0, y0, x1, y1), distToSegment(fx, fy, x1, y1, x2, y2))
				if dMark <= strokeT {
					col = color.NRGBA{R: 0xFF, G: 0xFF, B: 0xFF, A: 0xFF}
				} else {
					col = pal.Accent
				}
			} else {
				if sd > -borderW {
					col = pal.ControlBorder
				} else {
					col = pal.ControlBg
				}
			}
			img.SetNRGBA(px, py, color.NRGBA{
				R: col.R,
				G: col.G,
				B: col.B,
				A: uint8(math.Round(alpha * 255)),
			})
		}
	}
	return img
}

func roundedRectSDF(px, py, bx, by, r float64) float64 {
	qx := math.Abs(px) - (bx - r)
	qy := math.Abs(py) - (by - r)
	ox := math.Max(qx, 0)
	oy := math.Max(qy, 0)
	return math.Hypot(ox, oy) + math.Min(math.Max(qx, qy), 0) - r
}

// CompactText renders flush-left single-line or word-wrapped text without Fyne's InnerPadding bloat,
// dynamically tracking the active dark/light palette on Refresh().
type CompactText struct {
	widget.BaseWidget
	Text     string
	Bold     bool
	Muted    bool
	TextSize float32
	Wrap     bool
	wrapW    float32
}

func NewCompactText(text string, bold, muted, wrap bool) *CompactText {
	t := &CompactText{
		Text:     text,
		Bold:     bold,
		Muted:    muted,
		TextSize: 13.5,
		Wrap:     wrap,
		wrapW:    450,
	}
	t.ExtendBaseWidget(t)
	return t
}

func (t *CompactText) SetText(s string) {
	t.Text = s
	t.Refresh()
}

func (t *CompactText) Resize(sz fyne.Size) {
	prev := t.wrapW
	if sz.Width > 20 {
		t.wrapW = sz.Width
	}
	t.BaseWidget.Resize(sz)
	if t.Wrap && math.Abs(float64(t.wrapW-prev)) > 1 {
		t.Refresh()
	}
}

func (t *CompactText) splitLines(maxW float32) []string {
	if t.Text == "" {
		return nil
	}
	if !t.Wrap || maxW <= 20 {
		return strings.Split(t.Text, "\n")
	}
	style := fyne.TextStyle{Bold: t.Bold}
	sz := t.TextSize
	if sz <= 0 {
		sz = 13.5
	}
	paragraphs := strings.Split(t.Text, "\n")
	var out []string
	for _, para := range paragraphs {
		if strings.TrimSpace(para) == "" {
			out = append(out, "")
			continue
		}
		words := strings.Fields(para)
		if len(words) == 0 {
			out = append(out, "")
			continue
		}
		cur := words[0]
		for _, w := range words[1:] {
			cand := cur + " " + w
			if fyne.MeasureText(cand, sz, style).Width <= maxW {
				cur = cand
			} else {
				out = append(out, cur)
				cur = w
			}
		}
		out = append(out, cur)
	}
	return out
}

type compactTextRenderer struct {
	ct    *CompactText
	lines []*canvas.Text
}

func (t *CompactText) CreateRenderer() fyne.WidgetRenderer {
	r := &compactTextRenderer{ct: t}
	r.sync()
	return r
}

func (r *compactTextRenderer) textColor() color.Color {
	pal := uitheme.CurrentPalette()
	if r.ct.Muted {
		return pal.Muted
	}
	return pal.Text
}

func (r *compactTextRenderer) sync() {
	w := r.ct.wrapW
	if w <= 0 {
		w = 450
	}
	raw := r.ct.splitLines(w)
	col := r.textColor()
	sz := r.ct.TextSize
	if sz <= 0 {
		sz = 13.5
	}
	style := fyne.TextStyle{Bold: r.ct.Bold}
	for len(r.lines) < len(raw) {
		r.lines = append(r.lines, canvas.NewText("", col))
	}
	r.lines = r.lines[:len(raw)]
	for i, s := range raw {
		ln := r.lines[i]
		ln.Text = s
		ln.Color = col
		ln.TextSize = sz
		ln.TextStyle = style
	}
}

func (r *compactTextRenderer) lineHeight() float32 {
	sz := r.ct.TextSize
	if sz <= 0 {
		sz = 13.5
	}
	return fyne.MeasureText("Ag", sz, fyne.TextStyle{Bold: r.ct.Bold}).Height + 2
}

func (r *compactTextRenderer) Layout(sz fyne.Size) {
	if r.ct.Wrap && sz.Width > 20 && math.Abs(float64(sz.Width-r.ct.wrapW)) > 1 {
		r.ct.wrapW = sz.Width
		r.sync()
	}
	lh := r.lineHeight()
	for i, ln := range r.lines {
		ln.Move(fyne.NewPos(0, float32(i)*lh))
		ln.Resize(fyne.NewSize(sz.Width, lh))
	}
}

func (r *compactTextRenderer) MinSize() fyne.Size {
	r.sync()
	if len(r.lines) == 0 {
		return fyne.NewSize(0, 0)
	}
	lh := r.lineHeight()
	if !r.ct.Wrap {
		var maxW float32
		for _, ln := range r.lines {
			if mw := ln.MinSize().Width; mw > maxW {
				maxW = mw
			}
		}
		return fyne.NewSize(maxW, float32(len(r.lines))*lh)
	}
	return fyne.NewSize(40, float32(len(r.lines))*lh)
}

func (r *compactTextRenderer) Refresh() {
	r.sync()
	r.Layout(r.ct.Size())
	for _, ln := range r.lines {
		ln.Refresh()
	}
	canvas.Refresh(r.ct)
}

func (r *compactTextRenderer) Objects() []fyne.CanvasObject {
	objs := make([]fyne.CanvasObject, len(r.lines))
	for i, l := range r.lines {
		objs[i] = l
	}
	return objs
}

func (r *compactTextRenderer) Destroy() {}

// PopupSelect renders a native-style popup dropdown with rounded slate bezel and a right-aligned
// accent blue double-chevron badge (or subtle muted double-chevron when disabled).
type PopupSelect struct {
	widget.BaseWidget
	Options   []string
	Selected  string
	OnChanged func(string)
	MinW      float32
	disabled  bool
	hovered   bool
}

func NewPopupSelect(options []string, selected string, minW float32, onChanged func(string)) *PopupSelect {
	s := &PopupSelect{
		Options:   append([]string(nil), options...),
		Selected:  selected,
		OnChanged: onChanged,
		MinW:      minW,
	}
	s.ExtendBaseWidget(s)
	return s
}

func (s *PopupSelect) Disable() {
	s.disabled = true
	s.hovered = false
	s.Refresh()
}

func (s *PopupSelect) Enable() {
	s.disabled = false
	s.Refresh()
}

func (s *PopupSelect) Disabled() bool { return s.disabled }

func (s *PopupSelect) SetSelected(val string) {
	s.Selected = val
	s.Refresh()
	if s.OnChanged != nil {
		s.OnChanged(val)
	}
}

func (s *PopupSelect) Cursor() desktop.Cursor {
	if s.disabled {
		return desktop.DefaultCursor
	}
	return desktop.PointerCursor
}

func (s *PopupSelect) MouseIn(*desktop.MouseEvent) {
	if !s.disabled {
		s.hovered = true
		s.Refresh()
	}
}
func (s *PopupSelect) MouseMoved(*desktop.MouseEvent) {}
func (s *PopupSelect) MouseOut() {
	if s.hovered {
		s.hovered = false
		s.Refresh()
	}
}

func (s *PopupSelect) Tapped(*fyne.PointEvent) {
	if s.disabled || len(s.Options) == 0 {
		return
	}
	app := fyne.CurrentApp()
	if app == nil || app.Driver() == nil {
		return
	}
	cv := app.Driver().CanvasForObject(s)
	if cv == nil {
		return
	}
	items := make([]*fyne.MenuItem, 0, len(s.Options))
	for _, opt := range s.Options {
		val := opt
		items = append(items, fyne.NewMenuItem(val, func() {
			s.SetSelected(val)
		}))
	}
	menu := fyne.NewMenu("", items...)
	pos := app.Driver().AbsolutePositionForObject(s)
	pop := widget.NewPopUpMenu(menu, cv)
	popW := s.Size().Width
	if pm := pop.MinSize().Width; pm > popW {
		popW = pm
	}
	pop.Resize(fyne.NewSize(popW, pop.MinSize().Height))
	pop.ShowAtPosition(fyne.NewPos(pos.X, pos.Y+s.Size().Height+2))
}

type popupSelectRenderer struct {
	sel   *PopupSelect
	bg    *canvas.Rectangle
	txt   *canvas.Text
	badge *canvas.Raster
}

func (s *PopupSelect) CreateRenderer() fyne.WidgetRenderer {
	pal := uitheme.CurrentPalette()
	bg := canvas.NewRectangle(pal.ControlBg)
	bg.CornerRadius = 5
	bg.StrokeWidth = 0.75
	bg.StrokeColor = pal.ControlBorder

	txt := canvas.NewText(s.Selected, pal.Text)
	txt.TextSize = 13.5

	r := &popupSelectRenderer{sel: s, bg: bg, txt: txt}
	r.badge = canvas.NewRaster(func(w, h int) image.Image {
		return renderPopupBadge(w, h, r.sel.disabled, uitheme.CurrentPalette())
	})
	r.Refresh()
	return r
}

func (r *popupSelectRenderer) Layout(sz fyne.Size) {
	r.bg.Resize(sz)
	bw := float32(18)
	r.badge.Move(fyne.NewPos(sz.Width-bw-4, (sz.Height-bw)/2))
	r.badge.Resize(fyne.NewSize(bw, bw))

	th := r.txt.MinSize().Height
	r.txt.Move(fyne.NewPos(9, (sz.Height-th)/2))
	r.txt.Resize(fyne.NewSize(float32(math.Max(0, float64(sz.Width-bw-16))), th))
}

func (r *popupSelectRenderer) MinSize() fyne.Size {
	tm := r.txt.MinSize()
	w := tm.Width + 38
	if r.sel.MinW > w {
		w = r.sel.MinW
	}
	return fyne.NewSize(w, 27)
}

func (r *popupSelectRenderer) Refresh() {
	pal := uitheme.CurrentPalette()
	light := uitheme.Current().IsLight()
	if r.sel.disabled {
		if light {
			r.bg.FillColor = color.NRGBA{R: 0xE2, G: 0xE2, B: 0xE2, A: 0xFF}
		} else {
			r.bg.FillColor = color.NRGBA{R: 0x3A, G: 0x3E, B: 0x45, A: 0xFF}
		}
		r.bg.StrokeColor = color.Transparent
		r.txt.Color = pal.Muted
	} else {
		if r.sel.hovered {
			if light {
				r.bg.FillColor = color.NRGBA{R: 0xDC, G: 0xDC, B: 0xDC, A: 0xFF}
			} else {
				r.bg.FillColor = color.NRGBA{R: 0x58, G: 0x5C, B: 0x65, A: 0xFF}
			}
		} else {
			r.bg.FillColor = pal.ControlBg
		}
		r.bg.StrokeColor = pal.ControlBorder
		r.txt.Color = pal.Text
	}
	r.txt.Text = r.sel.Selected
	r.bg.Refresh()
	r.txt.Refresh()
	r.badge.Refresh()
}

func (r *popupSelectRenderer) Objects() []fyne.CanvasObject {
	return []fyne.CanvasObject{r.bg, r.txt, r.badge}
}

func (r *popupSelectRenderer) Destroy() {}

func renderPopupBadge(w, h int, disabled bool, pal uitheme.Palette) image.Image {
	if w <= 0 || h <= 0 {
		return image.NewNRGBA(image.Rect(0, 0, 1, 1))
	}
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	s := math.Min(float64(w), float64(h))
	rad := s * 0.22
	strokeT := math.Max(0.95, s*0.065)

	// Up chevron: (0.32, 0.41) -> (0.50, 0.24) -> (0.68, 0.41)
	// Down chevron: (0.32, 0.59) -> (0.50, 0.76) -> (0.68, 0.59)
	ux0, uy0 := s*0.32, s*0.41
	ux1, uy1 := s*0.50, s*0.24
	ux2, uy2 := s*0.68, s*0.41

	dx0, dy0 := s*0.32, s*0.59
	dx1, dy1 := s*0.50, s*0.76
	dx2, dy2 := s*0.68, s*0.59

	for py := 0; py < h; py++ {
		for px := 0; px < w; px++ {
			fx, fy := float64(px)+0.5, float64(py)+0.5
			dUp := math.Min(distToSegment(fx, fy, ux0, uy0, ux1, uy1), distToSegment(fx, fy, ux1, uy1, ux2, uy2))
			dDn := math.Min(distToSegment(fx, fy, dx0, dy0, dx1, dy1), distToSegment(fx, fy, dx1, dy1, dx2, dy2))
			dArrow := math.Min(dUp, dDn)

			if disabled {
				if dArrow <= strokeT+0.5 {
					cov := math.Max(0, math.Min(1, (strokeT+0.5)-dArrow))
					img.SetNRGBA(px, py, color.NRGBA{
						R: pal.Muted.R,
						G: pal.Muted.G,
						B: pal.Muted.B,
						A: uint8(math.Round(cov * 235)),
					})
				}
				continue
			}

			sd := roundedRectSDF(fx-s*0.5, fy-s*0.5, s*0.5-0.4, s*0.5-0.4, rad)
			if sd > 0.6 {
				continue
			}
			alpha := 1.0
			if sd > -0.4 {
				alpha = math.Max(0, 1.0-(sd+0.4))
			}
			col := pal.Accent
			if dArrow <= strokeT {
				col = color.NRGBA{R: 0xFF, G: 0xFF, B: 0xFF, A: 0xFF}
			} else if dArrow <= strokeT+0.7 {
				t := (strokeT + 0.7 - dArrow) / 0.7
				col = color.NRGBA{
					R: uint8(math.Round(float64(pal.Accent.R)*(1-t) + 255*t)),
					G: uint8(math.Round(float64(pal.Accent.G)*(1-t) + 255*t)),
					B: uint8(math.Round(float64(pal.Accent.B)*(1-t) + 255*t)),
					A: 0xFF,
				}
			}
			img.SetNRGBA(px, py, color.NRGBA{
				R: col.R,
				G: col.G,
				B: col.B,
				A: uint8(math.Round(alpha * 255)),
			})
		}
	}
	return img
}
