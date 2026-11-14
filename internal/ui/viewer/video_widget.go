package viewer

import (
	"image"
	"image/color"
	"math"
	"sync"
	"sync/atomic"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

const localPointerEchoSuppressWindow = 300 * time.Millisecond

// RemoteVideoWidget renders the aspect-preserved remote desktop video stream,
// overlays the 96x96 BGRA remote cursor when active, and translates local mouse,
// scroll, physical HID keyboard, and Unicode text events into 32-byte LAI1 frames.
type RemoteVideoWidget struct {
	widget.BaseWidget

	videoCanvas  *canvas.Image
	cursorCanvas *canvas.Image
	sendInput    func(ev protocol.RemoteInputEvent)

	controlActive atomic.Bool
	focused       atomic.Bool

	mu              sync.Mutex
	remoteW         int
	remoteH         int
	heldKeys        map[uint16]struct{}
	heldButtons     map[protocol.MouseButton]struct{}
	lastNormX       uint16
	lastNormY       uint16
	haveSentMove    bool
	lastLocalMoveAt time.Time
	cursorState     protocol.RemoteCursorState
	cursorImg       *image.RGBA
}

var (
	_ fyne.Focusable    = (*RemoteVideoWidget)(nil)
	_ fyne.Tabbable     = (*RemoteVideoWidget)(nil)
	_ fyne.Scrollable   = (*RemoteVideoWidget)(nil)
	_ desktop.Keyable   = (*RemoteVideoWidget)(nil)
	_ desktop.Mouseable = (*RemoteVideoWidget)(nil)
	_ desktop.Hoverable = (*RemoteVideoWidget)(nil)
)

func NewRemoteVideoWidget(sendInput func(ev protocol.RemoteInputEvent)) *RemoteVideoWidget {
	vImg := canvas.NewImageFromImage(image.NewRGBA(image.Rect(0, 0, 16, 9)))
	vImg.ScaleMode = canvas.ImageScaleSmooth
	vImg.FillMode = canvas.ImageFillStretch

	cImg := canvas.NewImageFromImage(image.NewRGBA(image.Rect(0, 0, 1, 1)))
	cImg.ScaleMode = canvas.ImageScaleSmooth
	cImg.FillMode = canvas.ImageFillStretch
	cImg.Hidden = true

	w := &RemoteVideoWidget{
		videoCanvas:  vImg,
		cursorCanvas: cImg,
		sendInput:    sendInput,
		remoteW:      1920,
		remoteH:      1080,
		heldKeys:     make(map[uint16]struct{}),
		heldButtons:  make(map[protocol.MouseButton]struct{}),
	}
	w.ExtendBaseWidget(w)
	return w
}

func (w *RemoteVideoWidget) VideoCanvas() *canvas.Image { return w.videoCanvas }

func (w *RemoteVideoWidget) SetRemoteDimensions(width, height int) {
	if width <= 0 || height <= 0 {
		return
	}
	w.mu.Lock()
	changed := w.remoteW != width || w.remoteH != height
	w.remoteW = width
	w.remoteH = height
	w.mu.Unlock()
	if changed {
		fyne.Do(w.Refresh)
	}
}

func (w *RemoteVideoWidget) SetControlActive(active bool) {
	prev := w.controlActive.Swap(active)
	if prev && !active {
		w.releaseAllHeldInputs()
	}
}

func (w *RemoteVideoWidget) ControlActive() bool { return w.controlActive.Load() }

// AcceptsTab returns true while remote control is enabled so Tab is forwarded to the remote PC.
func (w *RemoteVideoWidget) AcceptsTab() bool { return w.controlActive.Load() }

func (w *RemoteVideoWidget) FocusGained() { w.focused.Store(true) }

func (w *RemoteVideoWidget) FocusLost() {
	w.focused.Store(false)
	w.releaseAllHeldInputs()
}

func (w *RemoteVideoWidget) TypedShortcut(_ fyne.Shortcut) {}

func (w *RemoteVideoWidget) releaseAllHeldInputs() {
	w.mu.Lock()
	keys := make([]uint16, 0, len(w.heldKeys))
	for k := range w.heldKeys {
		keys = append(keys, k)
	}
	clear(w.heldKeys)

	btns := make([]protocol.MouseButton, 0, len(w.heldButtons))
	for b := range w.heldButtons {
		btns = append(btns, b)
	}
	clear(w.heldButtons)
	w.mu.Unlock()

	for _, b := range btns {
		w.emit(protocol.RemoteInputEvent{
			Kind:   protocol.InputKindMouseButton,
			Action: protocol.InputActionRelease,
			Button: b,
		})
	}
	for _, k := range keys {
		w.emit(protocol.RemoteInputEvent{
			Kind:         protocol.InputKindKey,
			Action:       protocol.InputActionRelease,
			HIDUsagePage: HIDUsagePageKeyboard,
			HIDUsageID:   k,
		})
	}
}

func (w *RemoteVideoWidget) emit(ev protocol.RemoteInputEvent) {
	if w.sendInput != nil {
		w.sendInput(ev)
	}
}

// viewportBounds computes the aspect-ratio-preserved letterbox rectangle inside widgetSize.
func (w *RemoteVideoWidget) viewportBounds(widgetSize fyne.Size) (pos fyne.Position, sz fyne.Size) {
	w.mu.Lock()
	rw, rh := w.remoteW, w.remoteH
	if w.videoCanvas.Image != nil {
		b := w.videoCanvas.Image.Bounds()
		if b.Dx() > 16 && b.Dy() > 9 {
			rw, rh = b.Dx(), b.Dy()
		}
	}
	w.mu.Unlock()

	if widgetSize.Width <= 1 || widgetSize.Height <= 1 || rw <= 0 || rh <= 0 {
		return fyne.NewPos(0, 0), widgetSize
	}
	scaleX := float64(widgetSize.Width) / float64(rw)
	scaleY := float64(widgetSize.Height) / float64(rh)
	scale := math.Min(scaleX, scaleY)
	vw := float32(float64(rw) * scale)
	vh := float32(float64(rh) * scale)
	vx := (widgetSize.Width - vw) * 0.5
	vy := (widgetSize.Height - vh) * 0.5
	return fyne.NewPos(vx, vy), fyne.NewSize(vw, vh)
}

func (w *RemoteVideoWidget) mapToNormalized(p fyne.Position) (uint16, uint16, bool) {
	vpPos, vpSz := w.viewportBounds(w.Size())
	if vpSz.Width <= 1 || vpSz.Height <= 1 {
		return 0, 0, false
	}
	rx := (p.X - vpPos.X) / vpSz.Width
	ry := (p.Y - vpPos.Y) / vpSz.Height
	if rx < 0 {
		rx = 0
	} else if rx > 1 {
		rx = 1
	}
	if ry < 0 {
		ry = 0
	} else if ry > 1 {
		ry = 1
	}
	nx := uint16(math.Round(float64(rx) * 65535.0))
	ny := uint16(math.Round(float64(ry) * 65535.0))
	return nx, ny, true
}

func (w *RemoteVideoWidget) MouseIn(_ *desktop.MouseEvent) {}
func (w *RemoteVideoWidget) MouseOut()                     {}

func (w *RemoteVideoWidget) emitMoveIfNeeded(nx, ny uint16) {
	w.mu.Lock()
	need := !w.haveSentMove || nx != w.lastNormX || ny != w.lastNormY
	if need {
		w.lastNormX = nx
		w.lastNormY = ny
		w.haveSentMove = true
		w.lastLocalMoveAt = time.Now()
	}
	w.mu.Unlock()
	if need {
		w.emit(protocol.RemoteInputEvent{
			Kind:  protocol.InputKindMouseMove,
			NormX: nx,
			NormY: ny,
		})
	}
}

func (w *RemoteVideoWidget) MouseMoved(ev *desktop.MouseEvent) {
	if !w.controlActive.Load() || ev == nil {
		return
	}
	nx, ny, ok := w.mapToNormalized(ev.Position)
	if !ok {
		return
	}
	w.mu.Lock()
	w.lastNormX = nx
	w.lastNormY = ny
	w.haveSentMove = true
	w.lastLocalMoveAt = time.Now()
	w.mu.Unlock()

	w.emit(protocol.RemoteInputEvent{
		Kind:  protocol.InputKindMouseMove,
		NormX: nx,
		NormY: ny,
	})
}

func mapFyneMouseButton(btn desktop.MouseButton) (protocol.MouseButton, bool) {
	switch btn {
	case desktop.MouseButtonPrimary:
		return protocol.MouseButtonLeft, true
	case desktop.MouseButtonSecondary:
		return protocol.MouseButtonRight, true
	case desktop.MouseButtonTertiary:
		return protocol.MouseButtonMiddle, true
	default:
		return protocol.MouseButtonNone, false
	}
}

func (w *RemoteVideoWidget) MouseDown(ev *desktop.MouseEvent) {
	if c := fyne.CurrentApp(); c != nil {
		for _, win := range c.Driver().AllWindows() {
			if win.Canvas() != nil {
				win.Canvas().Focus(w)
				break
			}
		}
	}
	if !w.controlActive.Load() || ev == nil {
		return
	}
	btn, ok := mapFyneMouseButton(ev.Button)
	if !ok {
		return
	}
	nx, ny, ok := w.mapToNormalized(ev.Position)
	if !ok {
		return
	}
	w.emitMoveIfNeeded(nx, ny)
	w.mu.Lock()
	w.heldButtons[btn] = struct{}{}
	w.mu.Unlock()

	w.emit(protocol.RemoteInputEvent{
		Kind:   protocol.InputKindMouseButton,
		Action: protocol.InputActionPress,
		Button: btn,
	})
}

func (w *RemoteVideoWidget) MouseUp(ev *desktop.MouseEvent) {
	if !w.controlActive.Load() || ev == nil {
		return
	}
	btn, ok := mapFyneMouseButton(ev.Button)
	if !ok {
		return
	}
	if nx, ny, ok := w.mapToNormalized(ev.Position); ok {
		w.emitMoveIfNeeded(nx, ny)
	}
	w.mu.Lock()
	delete(w.heldButtons, btn)
	w.mu.Unlock()

	w.emit(protocol.RemoteInputEvent{
		Kind:   protocol.InputKindMouseButton,
		Action: protocol.InputActionRelease,
		Button: btn,
	})
}

func (w *RemoteVideoWidget) Scrolled(ev *fyne.ScrollEvent) {
	if !w.controlActive.Load() || ev == nil {
		return
	}
	delta := int32(math.Round(float64(ev.Scrolled.DY) * 12.0))
	if delta == 0 {
		return
	}
	if delta > protocol.MaxWheelDelta {
		delta = protocol.MaxWheelDelta
	} else if delta < -protocol.MaxWheelDelta {
		delta = -protocol.MaxWheelDelta
	}
	if nx, ny, ok := w.mapToNormalized(ev.Position); ok {
		w.emitMoveIfNeeded(nx, ny)
	}
	w.emit(protocol.RemoteInputEvent{
		Kind:       protocol.InputKindMouseWheel,
		WheelDelta: delta,
	})
}

func (w *RemoteVideoWidget) KeyDown(ev *fyne.KeyEvent) {
	if !w.controlActive.Load() || ev == nil {
		return
	}
	usage, ok := LookupHIDUsage(ev.Name)
	if !ok {
		return
	}
	w.mu.Lock()
	w.heldKeys[usage] = struct{}{}
	w.mu.Unlock()

	w.emit(protocol.RemoteInputEvent{
		Kind:         protocol.InputKindKey,
		Action:       protocol.InputActionPress,
		HIDUsagePage: HIDUsagePageKeyboard,
		HIDUsageID:   usage,
	})
}

func (w *RemoteVideoWidget) KeyUp(ev *fyne.KeyEvent) {
	if !w.controlActive.Load() || ev == nil {
		return
	}
	usage, ok := LookupHIDUsage(ev.Name)
	if !ok {
		return
	}
	w.mu.Lock()
	delete(w.heldKeys, usage)
	w.mu.Unlock()

	w.emit(protocol.RemoteInputEvent{
		Kind:         protocol.InputKindKey,
		Action:       protocol.InputActionRelease,
		HIDUsagePage: HIDUsagePageKeyboard,
		HIDUsageID:   usage,
	})
}

func (w *RemoteVideoWidget) TypedKey(_ *fyne.KeyEvent) {
	// Physical keys are handled with press/release fidelity via desktop.Keyable.
}

func (w *RemoteVideoWidget) TypedRune(r rune) {
	if !w.controlActive.Load() || r < 0x20 || r == 0x7F {
		return
	}
	// Only use InputKindText for non-ASCII / dead-key / IME characters so standard ASCII keys
	// already sent via KeyDown/KeyUp are never duplicated!
	if r <= 0x7E {
		return
	}
	w.mu.Lock()
	hasNonShiftMod := false
	for k := range w.heldKeys {
		if k == 0xE0 || k == 0xE2 || k == 0xE3 || k == 0xE4 || k == 0xE6 || k == 0xE7 {
			hasNonShiftMod = true
			break
		}
	}
	w.mu.Unlock()
	if hasNonShiftMod {
		return
	}
	w.emit(protocol.RemoteInputEvent{
		Kind:      protocol.InputKindText,
		CodePoint: uint32(r),
	})
}

// ApplyRemoteCursor updates the 96x96 BGRA remote cursor overlay (suppressing position echo within 300ms of local mouse motion).
func (w *RemoteVideoWidget) ApplyRemoteCursor(cur protocol.RemoteCursorState) {
	w.mu.Lock()
	suppressPos := w.controlActive.Load() && time.Since(w.lastLocalMoveAt) < localPointerEchoSuppressWindow
	if suppressPos {
		cur.NormX = w.lastNormX
		cur.NormY = w.lastNormY
	}
	w.cursorState = cur
	if cur.Visible && cur.ImageWidth > 0 && cur.ImageHeight > 0 && len(cur.ImageBGRA) == int(cur.ImageWidth)*int(cur.ImageHeight)*4 {
		cw, ch := int(cur.ImageWidth), int(cur.ImageHeight)
		if w.cursorImg == nil || w.cursorImg.Bounds().Dx() != cw || w.cursorImg.Bounds().Dy() != ch {
			w.cursorImg = image.NewRGBA(image.Rect(0, 0, cw, ch))
		}
		dst := w.cursorImg.Pix
		src := cur.ImageBGRA
		for i := 0; i+3 < len(src) && i+3 < len(dst); i += 4 {
			dst[i+0] = src[i+2] // R
			dst[i+1] = src[i+1] // G
			dst[i+2] = src[i+0] // B
			dst[i+3] = src[i+3] // A
		}
	}
	cImg := w.cursorImg
	vis := cur.Visible && cImg != nil
	w.mu.Unlock()

	fyne.Do(func() {
		if vis {
			w.cursorCanvas.Image = cImg
			w.cursorCanvas.Hidden = false
		} else {
			w.cursorCanvas.Hidden = true
		}
		w.Refresh()
	})
}

func (w *RemoteVideoWidget) CreateRenderer() fyne.WidgetRenderer {
	bg := canvas.NewRectangle(color.NRGBA{R: 0x0C, G: 0x0E, B: 0x10, A: 0xFF})
	return &remoteVideoRenderer{
		w:       w,
		bg:      bg,
		objects: []fyne.CanvasObject{bg, w.videoCanvas, w.cursorCanvas},
	}
}

type remoteVideoRenderer struct {
	w       *RemoteVideoWidget
	bg      *canvas.Rectangle
	objects []fyne.CanvasObject
}

func (r *remoteVideoRenderer) Layout(size fyne.Size) {
	r.bg.Move(fyne.NewPos(0, 0))
	r.bg.Resize(size)

	vpPos, vpSz := r.w.viewportBounds(size)
	r.w.videoCanvas.Move(vpPos)
	r.w.videoCanvas.Resize(vpSz)

	r.w.mu.Lock()
	cur := r.w.cursorState
	rw := max(1, r.w.remoteW)
	rh := max(1, r.w.remoteH)
	r.w.mu.Unlock()

	if !r.w.cursorCanvas.Hidden && cur.ImageWidth > 0 && cur.ImageHeight > 0 && vpSz.Width > 1 && vpSz.Height > 1 {
		scaleX := vpSz.Width / float32(rw)
		scaleY := vpSz.Height / float32(rh)
		cx := vpPos.X + (float32(cur.NormX)/65535.0)*vpSz.Width - float32(cur.ImageHotX)*scaleX
		cy := vpPos.Y + (float32(cur.NormY)/65535.0)*vpSz.Height - float32(cur.ImageHotY)*scaleY
		r.w.cursorCanvas.Move(fyne.NewPos(cx, cy))
		r.w.cursorCanvas.Resize(fyne.NewSize(float32(cur.ImageWidth)*scaleX, float32(cur.ImageHeight)*scaleY))
	}
}

func (r *remoteVideoRenderer) MinSize() fyne.Size {
	return fyne.NewSize(640, 360)
}

func (r *remoteVideoRenderer) Refresh() {
	r.Layout(r.w.Size())
	r.bg.Refresh()
	r.w.videoCanvas.Refresh()
	r.w.cursorCanvas.Refresh()
}

func (r *remoteVideoRenderer) Objects() []fyne.CanvasObject { return r.objects }
func (r *remoteVideoRenderer) Destroy()                     {}
