package viewer

import (
	"image"
	"image/color"
	"math"
	"runtime"
	"sync"
	"sync/atomic"
	"time"
	"unicode/utf8"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/widget"
	"golang.org/x/image/draw"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

// RemoteVideoWidget renders the aspect-preserved remote desktop video stream,
// overlays the 96x96 BGRA remote cursor when active, and translates local mouse,
// scroll, physical HID keyboard, and Unicode text events into 32-byte LAI1 frames.
type RemoteVideoWidget struct {
	widget.BaseWidget

	videoCanvas         *canvas.Image
	cursorCanvas        *canvas.Image
	windowCanvas        fyne.Canvas // Set and read on the GUI thread.
	sendInput           func(ev protocol.RemoteInputEvent)
	followRemoteCursor  func(protocol.RemoteCursorState) // Runs on the GUI thread.
	toggleFullscreen    func()
	exitFullscreen      func() bool
	onViewportChanged   func() // Runs on the GUI thread.
	nativePointerMotion bool   // Set and read on the GUI thread.
	followViaOverlay    bool   // Set and read on the GUI thread.
	showFollowedCursor  bool   // Set and read on the GUI thread.

	controlActive atomic.Bool
	focused       atomic.Bool

	mu                 sync.Mutex
	remoteW            int
	remoteH            int
	actualSize         bool
	scrollX            float32
	scrollY            float32
	hovering           bool
	hoverPos           fyne.Position
	localModifiers      keyModifiers
	heldKeys            map[uint16]struct{}
	keyDownFresh        map[uint16]bool
	heldButtons         map[protocol.MouseButton]struct{}
	ctrlPrimaryRemapped bool
	lastNormX           uint16
	lastNormY           uint16
	haveSentMove        bool
	lastPointerTick     time.Time
	lastLocalPointer    time.Time
	replicatedPointer   *fyne.Position
	recentPointerWarps  [4]pointerWarp
	cursorState         protocol.RemoteCursorState
	cursorImage         *remotePointerImage
	localCursorImage    *remotePointerImage
	cursorImageID       uint64
	haveCursor          bool
	cursorUpdateQueued  bool
	cursorMoved         bool
	f11Held             bool
	escapeLocalHeld     bool
	refreshNativeCursor func()
	resetNativeCursor   func()
}

var (
	_ fyne.Focusable     = (*RemoteVideoWidget)(nil)
	_ fyne.Tabbable      = (*RemoteVideoWidget)(nil)
	_ fyne.Scrollable    = (*RemoteVideoWidget)(nil)
	_ desktop.Keyable    = (*RemoteVideoWidget)(nil)
	_ desktop.Mouseable  = (*RemoteVideoWidget)(nil)
	_ desktop.Hoverable  = (*RemoteVideoWidget)(nil)
	_ desktop.Cursorable = (*RemoteVideoWidget)(nil)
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
		keyDownFresh: make(map[uint16]bool),
		heldButtons:  make(map[protocol.MouseButton]struct{}),
	}
	w.ExtendBaseWidget(w)
	return w
}

func (w *RemoteVideoWidget) VideoCanvas() *canvas.Image { return w.videoCanvas }

func (w *RemoteVideoWidget) SetRemoteDimensions(width, height int) bool {
	if width <= 0 || height <= 0 {
		return false
	}
	w.mu.Lock()
	changed := w.remoteW != width || w.remoteH != height
	w.remoteW = width
	w.remoteH = height
	if changed {
		// Remote geometry changed (e.g. resolution switch); force a fresh
		// MouseMove before the next click/scroll so Wayland pointer_known is re-primed.
		w.haveSentMove = false
	}
	w.mu.Unlock()
	if changed {
		w.Refresh()
	}
	return changed
}

func (w *RemoteVideoWidget) SetControlActive(active bool) {
	prev := w.controlActive.Swap(active)
	if prev == active {
		return
	}
	if active {
		w.ResetSentPointer()
	} else {
		w.releaseAllHeldInputs()
	}
	fyne.Do(func() {
		w.showFollowedCursor = false
		if !active {
			w.mu.Lock()
			reset := w.resetNativeCursor
			w.mu.Unlock()
			if reset != nil {
				reset()
			}
		}
		w.refreshCursorOverlay(w.Size())
	})
}

// ResetSentPointer forces the next pointer action to emit a fresh MouseMove first.
func (w *RemoteVideoWidget) ResetSentPointer() {
	w.mu.Lock()
	w.haveSentMove = false
	w.mu.Unlock()
}

func (w *RemoteVideoWidget) ControlActive() bool { return w.controlActive.Load() }

// AcceptsTab returns true while remote control is enabled so Tab is forwarded to the remote PC.
func (w *RemoteVideoWidget) AcceptsTab() bool { return w.controlActive.Load() }

func (w *RemoteVideoWidget) FocusGained() { w.focused.Store(true) }

func (w *RemoteVideoWidget) FocusLost() {
	w.focused.Store(false)
	w.mu.Lock()
	w.hovering = false
	w.mu.Unlock()
	w.releaseAllHeldInputs()
}

func (w *RemoteVideoWidget) TypedShortcut(_ fyne.Shortcut) {}

func (w *RemoteVideoWidget) releaseAllHeldInputs() {
	w.mu.Lock()
	keys := make([]uint16, 0, len(w.heldKeys))
	for k := range w.heldKeys {
		if !isModifierUsage(k) {
			keys = append(keys, k)
		}
	}
	modifiers := w.syncRemoteModifiersLocked(0)
	w.localModifiers = 0
	clear(w.heldKeys)
	clear(w.keyDownFresh)

	btns := make([]protocol.MouseButton, 0, len(w.heldButtons))
	for b := range w.heldButtons {
		btns = append(btns, b)
	}
	clear(w.heldButtons)
	w.ctrlPrimaryRemapped = false
	w.lastPointerTick = time.Time{}
	w.lastLocalPointer = time.Time{}
	w.replicatedPointer = nil
	clear(w.recentPointerWarps[:])
	w.haveSentMove = false
	w.mu.Unlock()

	for _, b := range btns {
		w.emit(protocol.RemoteInputEvent{
			Kind:   protocol.InputKindMouseButton,
			Action: protocol.InputActionRelease,
			Button: b,
		})
	}
	for _, k := range keys {
		w.emit(keyInputEvent(k, protocol.InputActionRelease))
	}
	for _, ev := range modifiers {
		w.emit(ev)
	}
}

func (w *RemoteVideoWidget) emit(ev protocol.RemoteInputEvent) {
	if w.sendInput != nil {
		w.sendInput(ev)
	}
}

const (
	edgeScrollMargin   float32 = 40
	edgeScrollMaxSpeed float32 = 960
	edgeScrollInterval         = 16 * time.Millisecond
)

func (w *RemoteVideoWidget) ActualSize() bool {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.actualSize
}

func (w *RemoteVideoWidget) SetActualSize(enabled bool) {
	w.mu.Lock()
	changed := w.actualSize != enabled
	w.actualSize = enabled
	if !enabled {
		w.scrollX, w.scrollY = 0, 0
	}
	w.mu.Unlock()
	if changed {
		w.Refresh()
		if w.onViewportChanged != nil {
			w.onViewportChanged()
		}
	}
}

func (w *RemoteVideoWidget) viewportBoundsLocked(widgetSize fyne.Size) (pos fyne.Position, sz fyne.Size) {
	if !w.actualSize {
		return fitRemoteViewport(widgetSize, w.remoteW, w.remoteH)
	}
	if widgetSize.Width <= 1 || widgetSize.Height <= 1 || w.remoteW <= 0 || w.remoteH <= 0 {
		return fyne.NewPos(0, 0), widgetSize
	}
	// Render 100% mode at 1:1 logical points so high-DPI/Retina displays show
	// remote desktops at readable scale (2x integer nearest on 2x Retina) with edge scroll.
	vw := float32(w.remoteW)
	vh := float32(w.remoteH)
	var vx, vy float32
	if vw <= widgetSize.Width {
		w.scrollX = 0
		vx = (widgetSize.Width - vw) * 0.5
	} else {
		maxX := vw - widgetSize.Width
		w.scrollX = min(maxX, max(0, w.scrollX))
		vx = -w.scrollX
	}
	if vh <= widgetSize.Height {
		w.scrollY = 0
		vy = (widgetSize.Height - vh) * 0.5
	} else {
		maxY := vh - widgetSize.Height
		w.scrollY = min(maxY, max(0, w.scrollY))
		vy = -w.scrollY
	}
	return fyne.NewPos(vx, vy), fyne.NewSize(vw, vh)
}

// viewportBounds computes the active remote desktop rectangle inside widgetSize.
func (w *RemoteVideoWidget) viewportBounds(widgetSize fyne.Size) (pos fyne.Position, sz fyne.Size) {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.viewportBoundsLocked(widgetSize)
}

// visibleViewportBounds returns the intersection of the remote desktop rectangle
// with the visible widget bounds so overlays never scroll off-screen.
func (w *RemoteVideoWidget) visibleViewportBounds(widgetSize fyne.Size) (fyne.Position, fyne.Size) {
	pos, sz := w.viewportBounds(widgetSize)
	left := max(float32(0), pos.X)
	top := max(float32(0), pos.Y)
	right := min(widgetSize.Width, pos.X+sz.Width)
	bottom := min(widgetSize.Height, pos.Y+sz.Height)
	if right <= left || bottom <= top {
		return fyne.NewPos(0, 0), widgetSize
	}
	return fyne.NewPos(left, top), fyne.NewSize(right-left, bottom-top)
}

func edgeScrollAxis(pos, span, margin float32) float32 {
	if span <= 0 || margin <= 0 {
		return 0
	}
	m := min(margin, span*0.25)
	if pos < m {
		t := (m - max(float32(0), pos)) / m
		return -(t * t)
	}
	if pos > span-m {
		t := (min(span, pos) - (span - m)) / m
		return t * t
	}
	return 0
}

func (w *RemoteVideoWidget) stepEdgeScroll(dt float32, allow bool) bool {
	if !allow || dt <= 0 {
		return false
	}
	widgetSize := w.Size()
	if widgetSize.Width <= 1 || widgetSize.Height <= 1 {
		return false
	}
	w.mu.Lock()
	if !w.actualSize || !w.hovering {
		w.mu.Unlock()
		return false
	}
	_, vpSz := w.viewportBoundsLocked(widgetSize)
	maxX := max(float32(0), vpSz.Width-widgetSize.Width)
	maxY := max(float32(0), vpSz.Height-widgetSize.Height)
	if maxX <= 0 && maxY <= 0 {
		w.mu.Unlock()
		return false
	}
	hoverPos := w.hoverPos
	var dx, dy float32
	if maxX > 0 {
		dx = edgeScrollAxis(hoverPos.X, widgetSize.Width, edgeScrollMargin) * edgeScrollMaxSpeed * dt
	}
	if maxY > 0 {
		dy = edgeScrollAxis(hoverPos.Y, widgetSize.Height, edgeScrollMargin) * edgeScrollMaxSpeed * dt
	}
	newX := min(maxX, max(float32(0), w.scrollX+dx))
	newY := min(maxY, max(float32(0), w.scrollY+dy))
	changed := newX != w.scrollX || newY != w.scrollY
	w.scrollX, w.scrollY = newX, newY
	w.mu.Unlock()

	if !changed {
		return false
	}
	w.Refresh()
	if w.onViewportChanged != nil {
		w.onViewportChanged()
	}
	if w.controlActive.Load() {
		if nx, ny, ok := w.mapToNormalized(hoverPos); ok {
			w.emitMoveIfNeeded(nx, ny)
		}
	}
	return true
}

func fitRemoteViewport(widgetSize fyne.Size, rw, rh int) (pos fyne.Position, sz fyne.Size) {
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

func (w *RemoteVideoWidget) MouseIn(ev *desktop.MouseEvent) {
	if ev != nil {
		w.mu.Lock()
		w.hovering = true
		w.hoverPos = ev.Position
		w.mu.Unlock()
	}
	if !w.nativePointerMotion && ev != nil {
		w.noteLocalPointerMotion(ev.Position, true)
	}
}

// A replicated move can leave the video widget by crossing a Viewer control.
// Keep its position until real pointer motion or a focus change takes over.
func (w *RemoteVideoWidget) MouseOut() {
	w.mu.Lock()
	w.hovering = false
	reset := w.resetNativeCursor
	w.mu.Unlock()
	if reset != nil {
		reset()
	}
}

func (w *RemoteVideoWidget) isHovering() bool {
	w.mu.Lock()
	h := w.hovering
	w.mu.Unlock()
	return h
}

func (w *RemoteVideoWidget) setNativePointerMotion(active bool) {
	w.nativePointerMotion = active
	w.mu.Lock()
	w.lastPointerTick = time.Time{}
	w.mu.Unlock()
}

func (w *RemoteVideoWidget) emitMoveIfNeeded(nx, ny uint16) {
	w.mu.Lock()
	need := !w.haveSentMove || nx != w.lastNormX || ny != w.lastNormY
	if need {
		w.lastNormX = nx
		w.lastNormY = ny
		w.haveSentMove = true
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
	if w.nativePointerMotion || ev == nil {
		return
	}
	w.pointerMoved(ev.Position, time.Now())
}

func (w *RemoteVideoWidget) pointerMoved(position fyne.Position, now time.Time) {
	size := w.Size()
	w.mu.Lock()
	w.hovering = position.X >= 0 && position.Y >= 0 && position.X <= size.Width && position.Y <= size.Height
	w.hoverPos = position
	w.mu.Unlock()
	if !w.noteLocalPointerMotion(position, true) {
		return
	}
	nx, ny, ok := w.mapToNormalized(position)
	if !ok {
		return
	}
	w.sendPointerMotion(nx, ny, now)
}

func (w *RemoteVideoWidget) noteLocalPointerMotion(position fyne.Position, queuedEvent bool) bool {
	if !w.controlActive.Load() {
		return false
	}
	wallTime := time.Now()
	w.mu.Lock()
	if w.replicatedPointer != nil && sameReplicatedPosition(position, *w.replicatedPointer) {
		w.mu.Unlock()
		return false
	}
	if queuedEvent {
		// A motion callback can arrive late. A live position read or a click
		// reflects the current pointer, so only the latest warp applies to it.
		for _, warp := range w.recentPointerWarps {
			if wallTime.Before(warp.expires) && sameReplicatedPosition(position, warp.position) {
				w.mu.Unlock()
				return false
			}
		}
	}
	w.replicatedPointer = nil
	clear(w.recentPointerWarps[:])
	w.lastLocalPointer = wallTime
	w.mu.Unlock()
	w.stopFollowingOverlay()
	return true
}

func sameReplicatedPosition(a, b fyne.Position) bool {
	// Native integer coordinates can be rounded again when Fyne applies DPI scaling.
	return math.Abs(float64(a.X-b.X)) <= 1 && math.Abs(float64(a.Y-b.Y)) <= 1
}

func (w *RemoteVideoWidget) pointerActionPosition(position fyne.Position) fyne.Position {
	w.mu.Lock()
	w.lastLocalPointer = time.Now()
	if w.replicatedPointer != nil {
		// Core Graphics can move the cursor without a corresponding Fyne event.
		position = *w.replicatedPointer
	}
	w.mu.Unlock()
	w.stopFollowingOverlay()
	return position
}

func (w *RemoteVideoWidget) stopFollowingOverlay() {
	if w.showFollowedCursor {
		w.showFollowedCursor = false
		w.refreshCursorOverlay(w.Size())
	}
}

// As in Lazarus, throttle continuous motion. Button and wheel events still
// send their exact coordinates before the corresponding action.
func (w *RemoteVideoWidget) sendPointerMotion(nx, ny uint16, now time.Time) {
	w.mu.Lock()
	if now.Sub(w.lastPointerTick) < 16*time.Millisecond {
		w.mu.Unlock()
		return
	}
	w.lastPointerTick = now
	w.mu.Unlock()
	w.emitMoveIfNeeded(nx, ny)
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
		if viewerCanvas := c.Driver().CanvasForObject(w); viewerCanvas != nil {
			viewerCanvas.Focus(w)
		}
	}
	if !w.controlActive.Load() || ev == nil {
		return
	}
	btn, ok := mapFyneMouseButton(ev.Button)
	if !ok {
		return
	}
	nx, ny, ok := w.mapToNormalized(w.pointerActionPosition(ev.Position))
	if !ok {
		return
	}
	w.emitMoveIfNeeded(nx, ny)
	w.mu.Lock()
	if runtime.GOOS == "darwin" && ev.Button == desktop.MouseButtonSecondary && w.localModifiers&(leftControl|rightControl) != 0 {
		btn = protocol.MouseButtonLeft
		w.ctrlPrimaryRemapped = true
	}
	modifiers := w.syncRemoteModifiersLocked(w.localModifiers)
	w.heldButtons[btn] = struct{}{}
	w.mu.Unlock()

	for _, modifier := range modifiers {
		w.emit(modifier)
	}
	w.emit(protocol.RemoteInputEvent{
		Kind:   protocol.InputKindMouseButton,
		Action: protocol.InputActionPress,
		Button: btn,
	})
}

func (w *RemoteVideoWidget) HandleExtraMouseButton(btn protocol.MouseButton, pressed bool) {
	if btn != protocol.MouseButtonBack && btn != protocol.MouseButtonForward {
		return
	}
	if !w.controlActive.Load() {
		return
	}
	if pressed {
		w.mu.Lock()
		hovering, pos := w.hovering, w.hoverPos
		w.mu.Unlock()
		if !hovering {
			return
		}
		nx, ny, ok := w.mapToNormalized(w.pointerActionPosition(pos))
		if !ok {
			return
		}
		w.emitMoveIfNeeded(nx, ny)
		w.mu.Lock()
		modifiers := w.syncRemoteModifiersLocked(w.localModifiers)
		w.heldButtons[btn] = struct{}{}
		w.mu.Unlock()
		for _, modifier := range modifiers {
			w.emit(modifier)
		}
		w.emit(protocol.RemoteInputEvent{
			Kind:   protocol.InputKindMouseButton,
			Action: protocol.InputActionPress,
			Button: btn,
		})
		return
	}
	w.mu.Lock()
	_, held := w.heldButtons[btn]
	if held {
		delete(w.heldButtons, btn)
	}
	pos := w.hoverPos
	w.mu.Unlock()
	if !held {
		return
	}
	if nx, ny, ok := w.mapToNormalized(w.pointerActionPosition(pos)); ok {
		w.emitMoveIfNeeded(nx, ny)
	}
	w.emit(protocol.RemoteInputEvent{
		Kind:   protocol.InputKindMouseButton,
		Action: protocol.InputActionRelease,
		Button: btn,
	})
}

func (w *RemoteVideoWidget) remoteButtonHeld(button protocol.MouseButton) bool {
	w.mu.Lock()
	_, held := w.heldButtons[button]
	w.mu.Unlock()
	return held
}

func (w *RemoteVideoWidget) MouseUp(ev *desktop.MouseEvent) {
	if !w.controlActive.Load() || ev == nil {
		return
	}
	btn, ok := mapFyneMouseButton(ev.Button)
	if !ok {
		return
	}
	if nx, ny, ok := w.mapToNormalized(w.pointerActionPosition(ev.Position)); ok {
		w.emitMoveIfNeeded(nx, ny)
	}
	w.mu.Lock()
	if runtime.GOOS == "darwin" && w.ctrlPrimaryRemapped &&
		(ev.Button == desktop.MouseButtonPrimary || ev.Button == desktop.MouseButtonSecondary) {
		btn = protocol.MouseButtonLeft
		w.ctrlPrimaryRemapped = false
	}
	delete(w.heldButtons, btn)
	w.mu.Unlock()

	w.emit(protocol.RemoteInputEvent{
		Kind:   protocol.InputKindMouseButton,
		Action: protocol.InputActionRelease,
		Button: btn,
	})
}

func wheelDeltaForOS(goos string, dx, dy float32, shiftHeld bool) int32 {
	axis := dy
	if axis == 0 && dx != 0 && shiftHeld {
		axis = dx
	}
	scale := 12.0
	if goos != "darwin" {
		// Fyne's GLFW backend scales wheel ticks by 25 on Windows/Linux vs 10 on macOS.
		scale = 120.0 / 25.0
	}
	delta := int32(math.Round(float64(axis) * scale))
	if delta > protocol.MaxWheelDelta {
		return protocol.MaxWheelDelta
	}
	if delta < -protocol.MaxWheelDelta {
		return -protocol.MaxWheelDelta
	}
	return delta
}

func (w *RemoteVideoWidget) Scrolled(ev *fyne.ScrollEvent) {
	if !w.controlActive.Load() || ev == nil {
		return
	}
	w.mu.Lock()
	shiftHeld := w.localModifiers&(leftShift|rightShift) != 0
	w.mu.Unlock()
	delta := wheelDeltaForOS(runtime.GOOS, ev.Scrolled.DX, ev.Scrolled.DY, shiftHeld)
	if delta == 0 {
		return
	}
	if nx, ny, ok := w.mapToNormalized(w.pointerActionPosition(ev.Position)); ok {
		w.emitMoveIfNeeded(nx, ny)
	}
	w.mu.Lock()
	modifiers := w.syncRemoteModifiersLocked(w.localModifiers)
	w.mu.Unlock()
	for _, modifier := range modifiers {
		w.emit(modifier)
	}
	w.emit(protocol.RemoteInputEvent{
		Kind:       protocol.InputKindMouseWheel,
		WheelDelta: delta,
	})
}

func (w *RemoteVideoWidget) releaseRemoteKeysKeepingLocalModifiers() {
	w.mu.Lock()
	keys := make([]uint16, 0, len(w.heldKeys))
	for k := range w.heldKeys {
		if !isModifierUsage(k) {
			keys = append(keys, k)
		}
	}
	modifiers := w.syncRemoteModifiersLocked(0)
	clear(w.heldKeys)
	clear(w.keyDownFresh)
	w.mu.Unlock()

	for _, k := range keys {
		w.emit(keyInputEvent(k, protocol.InputActionRelease))
	}
	for _, ev := range modifiers {
		w.emit(ev)
	}
}

func (w *RemoteVideoWidget) KeyDown(ev *fyne.KeyEvent) {
	if ev != nil && ev.Name == fyne.KeyF11 && w.toggleFullscreen != nil {
		w.mu.Lock()
		noMods := w.localModifiers == 0
		repeat := w.f11Held
		if noMods {
			w.f11Held = true
		}
		w.mu.Unlock()
		if noMods {
			if !repeat {
				w.toggleFullscreen()
			}
			return
		}
	}
	if ev != nil && ev.Name == fyne.KeyEscape && w.exitFullscreen != nil {
		w.mu.Lock()
		noMods := w.localModifiers == 0
		w.mu.Unlock()
		if noMods && w.exitFullscreen() {
			w.mu.Lock()
			w.escapeLocalHeld = true
			w.mu.Unlock()
			return
		}
	}
	if !w.controlActive.Load() || ev == nil {
		return
	}
	usage, _ := LookupHIDUsage(ev.Name)
	w.mu.Lock()
	if isModifierUsage(usage) {
		bit := keyModifiers(1 << (usage - 0xE0))
		w.localModifiers |= bit
		localMeta := (runtime.GOOS == "darwin" || runtime.GOOS == "linux") && (bit == leftSuper || bit == rightSuper)
		w.mu.Unlock()
		if localMeta {
			w.releaseRemoteKeysKeepingLocalModifiers()
		}
		return
	}
	// Keep Command/Super shortcuts local on macOS and Linux viewers so Cmd+L/D/R
	// never leak Win/Super shortcuts to remote Windows/Linux peers.
	if (runtime.GOOS == "darwin" || runtime.GOOS == "linux") && w.localModifiers&(leftSuper|rightSuper) != 0 {
		w.mu.Unlock()
		return
	}
	// Like Lazarus, leave printable keys and dead keys to the platform's
	// text callback. Sending their HID usage would type a second character.
	if usage == 0 || (canComposeText(usage) && w.allowsTextLocked()) {
		w.mu.Unlock()
		return
	}
	modifiers := w.syncRemoteModifiersLocked(w.localModifiers)
	w.heldKeys[usage] = struct{}{}
	w.keyDownFresh[usage] = true
	w.mu.Unlock()

	for _, modifier := range modifiers {
		w.emit(modifier)
	}
	w.emit(keyInputEvent(usage, protocol.InputActionPress))
}

func (w *RemoteVideoWidget) KeyUp(ev *fyne.KeyEvent) {
	if ev != nil && ev.Name == fyne.KeyF11 && w.toggleFullscreen != nil {
		w.mu.Lock()
		wasLocal := w.f11Held
		w.f11Held = false
		w.mu.Unlock()
		if wasLocal {
			return
		}
	}
	if ev != nil && ev.Name == fyne.KeyEscape {
		w.mu.Lock()
		wasLocal := w.escapeLocalHeld
		w.escapeLocalHeld = false
		w.mu.Unlock()
		if wasLocal {
			return
		}
	}
	if !w.controlActive.Load() || ev == nil {
		return
	}
	usage, ok := LookupHIDUsage(ev.Name)
	if !ok {
		return
	}
	w.mu.Lock()
	if isModifierUsage(usage) {
		w.localModifiers &^= 1 << (usage - 0xE0)
	}
	_, forwarded := w.heldKeys[usage]
	delete(w.heldKeys, usage)
	delete(w.keyDownFresh, usage)
	w.mu.Unlock()

	if forwarded {
		w.emit(keyInputEvent(usage, protocol.InputActionRelease))
	}
}

func (w *RemoteVideoWidget) TypedKey(ev *fyne.KeyEvent) {
	// Fyne delivers initial presses to KeyDown+TypedKey and auto-repeats solely to TypedKey.
	// Re-emit InputActionPress on repeat ticks for held non-text keys so Backspace/arrows repeat
	// on Windows and macOS receivers.
	if !w.controlActive.Load() || ev == nil {
		return
	}
	usage, ok := LookupHIDUsage(ev.Name)
	if !ok || isModifierUsage(usage) {
		return
	}
	w.mu.Lock()
	if w.keyDownFresh[usage] {
		delete(w.keyDownFresh, usage)
		w.mu.Unlock()
		return
	}
	if _, held := w.heldKeys[usage]; !held {
		w.mu.Unlock()
		return
	}
	if (runtime.GOOS == "darwin" || runtime.GOOS == "linux") && w.localModifiers&(leftSuper|rightSuper) != 0 {
		w.mu.Unlock()
		return
	}
	modifiers := w.syncRemoteModifiersLocked(w.localModifiers)
	w.mu.Unlock()

	for _, modifier := range modifiers {
		w.emit(modifier)
	}
	w.emit(keyInputEvent(usage, protocol.InputActionPress))
}

func (w *RemoteVideoWidget) TypedRune(r rune) {
	if !w.controlActive.Load() || r < 0x20 || r == 0x7F || !utf8.ValidRune(r) {
		return
	}
	w.mu.Lock()
	if !w.allowsTextLocked() {
		w.mu.Unlock()
		return
	}
	// Any modifiers forwarded for a preceding shortcut or pointer action
	// must be released before writing the already composed character.
	modifiers := w.syncRemoteModifiersLocked(0)
	w.mu.Unlock()
	for _, modifier := range modifiers {
		w.emit(modifier)
	}
	w.emit(protocol.RemoteInputEvent{
		Kind:      protocol.InputKindText,
		CodePoint: uint32(r),
	})
}

func (w *RemoteVideoWidget) allowsTextLocked() bool {
	altGr := false
	if w.localModifiers&rightAlt != 0 && runtime.GOOS != "darwin" {
		if app := fyne.CurrentApp(); app != nil {
			if driver, ok := app.Driver().(desktop.Driver); ok {
				mods := driver.CurrentKeyModifiers()
				// GLFW drops the synthetic Left Control event on Windows, but
				// keeps the Control flag. XKB's AltGr uses a level switch, so
				// GLFW does not report its Alt flag on Linux.
				switch runtime.GOOS {
				case "windows":
					altGr = mods&fyne.KeyModifierControl != 0
				case "linux":
					altGr = mods&fyne.KeyModifierAlt == 0
				}
			}
		}
	}
	return w.localModifiers.allowsText(runtime.GOOS, altGr)
}

func keyInputEvent(usage uint16, action protocol.InputAction) protocol.RemoteInputEvent {
	return protocol.RemoteInputEvent{
		Kind:         protocol.InputKindKey,
		Action:       action,
		HIDUsagePage: HIDUsagePageKeyboard,
		HIDUsageID:   usage,
	}
}

func (w *RemoteVideoWidget) syncRemoteModifiersLocked(mods keyModifiers) []protocol.RemoteInputEvent {
	if runtime.GOOS == "darwin" || runtime.GOOS == "linux" {
		mods &^= leftSuper | rightSuper
	}
	var events []protocol.RemoteInputEvent
	for usage := uint16(0xE0); isModifierUsage(usage); usage++ {
		want := mods&(1<<(usage-0xE0)) != 0
		_, held := w.heldKeys[usage]
		if want == held {
			continue
		}
		if want {
			w.heldKeys[usage] = struct{}{}
			events = append(events, keyInputEvent(usage, protocol.InputActionPress))
		} else {
			delete(w.heldKeys, usage)
			events = append(events, keyInputEvent(usage, protocol.InputActionRelease))
		}
	}
	return events
}

type remotePointerImage struct {
	rgba *image.NRGBA
	x, y int
}

// A peer can send a position without supplying a bitmap (LAC2 v2).
var defaultOverlayPointer = func() *remotePointerImage {
	rows := []string{
		"#", "##", "#.#", "#..#", "#...#", "#....#", "#.....#",
		"#......#", "#.......#", "#........#", "#.........#",
		"#......#####", "#...#..#", "#..##..#", "#.#  #..#", "##   #..#", "#     ##",
	}
	rgba := image.NewNRGBA(image.Rect(0, 0, 12, len(rows)))
	for y, row := range rows {
		for x, pixel := range row {
			switch pixel {
			case '#':
				rgba.SetNRGBA(x, y, color.NRGBA{A: 255})
			case '.':
				rgba.SetNRGBA(x, y, color.NRGBA{R: 255, G: 255, B: 255, A: 255})
			}
		}
	}
	return &remotePointerImage{rgba: rgba}
}()

func (p *remotePointerImage) Image() (image.Image, int, int) { return p.rgba, p.x, p.y }

// Cursor uses a native cursor during control, with an overlay in view mode.
func (w *RemoteVideoWidget) Cursor() desktop.Cursor {
	if !w.controlActive.Load() {
		return desktop.DefaultCursor
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	if !w.haveCursor {
		return desktop.DefaultCursor
	}
	if !w.cursorState.Visible {
		return desktop.HiddenCursor
	}
	if w.cursorImage != nil {
		switch runtime.GOOS {
		case "darwin":
			return w.cursorForViewportLocked(w.Size(), 1)
		case "windows":
			scale := float32(1)
			if w.windowCanvas != nil && w.windowCanvas.Scale() > 0 {
				scale = w.windowCanvas.Scale()
			}
			return w.cursorForViewportLocked(w.Size(), scale)
		case "linux":
			scale := float32(1)
			// Wayland native cursors use logical surface units; X11 uses device pixels.
			if !w.followViaOverlay && w.windowCanvas != nil && w.windowCanvas.Scale() > 0 {
				scale = w.windowCanvas.Scale()
			}
			return w.cursorForViewportLocked(w.Size(), scale)
		}
		return w.cursorImage
	}
	switch w.cursorState.Shape {
	case protocol.CursorShapeIBeam:
		return desktop.TextCursor
	case protocol.CursorShapeCross:
		return desktop.CrosshairCursor
	case protocol.CursorShapeHand:
		return desktop.PointerCursor
	case protocol.CursorShapeSizeNWSE:
		return desktop.NWSEResizeCursor
	case protocol.CursorShapeSizeNESW:
		return desktop.NESWResizeCursor
	case protocol.CursorShapeSizeWE:
		return desktop.HResizeCursor
	case protocol.CursorShapeSizeNS:
		return desktop.VResizeCursor
	}
	return desktop.DefaultCursor
}

// Match the video viewport in the units expected by the native cursor: points
// on macOS, device pixels on Windows/X11, and logical surface units on Wayland.
func (w *RemoteVideoWidget) cursorForViewportLocked(widgetSize fyne.Size, deviceScale float32) *remotePointerImage {
	pointer := w.cursorImage
	if widgetSize.Width <= 1 || widgetSize.Height <= 1 || w.remoteW <= 0 || w.remoteH <= 0 {
		return pointer
	}
	_, viewport := w.viewportBoundsLocked(widgetSize)
	scale := float64(viewport.Width) * float64(deviceScale) / float64(w.remoteW)
	cur := w.cursorState
	width, height, hotX, hotY := int(cur.Width), int(cur.Height), int(cur.HotspotX), int(cur.HotspotY)
	if width == 0 || height == 0 {
		width, height, hotX, hotY = pointer.rgba.Rect.Dx(), pointer.rgba.Rect.Dy(), pointer.x, pointer.y
	}
	scale = min(scale, float64(protocol.MaxCursorBaseDim)/float64(max(width, height)))
	width = max(1, int(math.Round(float64(width)*scale)))
	height = max(1, int(math.Round(float64(height)*scale)))
	hotX = min(width-1, int(math.Round(float64(hotX)*scale)))
	hotY = min(height-1, int(math.Round(float64(hotY)*scale)))
	bounds := image.Rect(0, 0, width, height)
	if pointer.rgba.Rect == bounds && pointer.x == hotX && pointer.y == hotY {
		return pointer
	}
	if cached := w.localCursorImage; cached != nil && cached.rgba.Rect == bounds && cached.x == hotX && cached.y == hotY {
		return cached
	}
	rgba := image.NewNRGBA(bounds)
	draw.BiLinear.Scale(rgba, bounds, pointer.rgba, pointer.rgba.Rect, draw.Src, nil)
	w.localCursorImage = &remotePointerImage{rgba: rgba, x: hotX, y: hotY}
	return w.localCursorImage
}

func (w *RemoteVideoWidget) ApplyRemoteCursor(cur protocol.RemoteCursorState) {
	w.mu.Lock()
	moved := cur.Visible && w.haveCursor && (cur.NormX != w.cursorState.NormX || cur.NormY != w.cursorState.NormY)
	w.cursorMoved = cur.Visible && (w.cursorMoved || moved)
	if cur.ImageID == 0 || cur.ImageID != w.cursorImageID {
		w.cursorImage = nil
		w.localCursorImage = nil
		w.cursorImageID = cur.ImageID
	}
	if w.cursorImage == nil && cur.ImageWidth > 0 && cur.ImageHeight > 0 &&
		len(cur.ImageBGRA) == int(cur.ImageWidth)*int(cur.ImageHeight)*4 {
		rgba := image.NewNRGBA(image.Rect(0, 0, int(cur.ImageWidth), int(cur.ImageHeight)))
		for i := 0; i < len(rgba.Pix); i += 4 {
			src := cur.ImageBGRA
			rgba.Pix[i], rgba.Pix[i+1], rgba.Pix[i+2], rgba.Pix[i+3] = src[i+2], src[i+1], src[i], src[i+3]
		}
		w.cursorImage = &remotePointerImage{rgba: rgba, x: int(cur.ImageHotX), y: int(cur.ImageHotY)}
	}
	cur.ImageBGRA = nil
	w.cursorState = cur
	w.haveCursor = true
	if w.cursorUpdateQueued {
		w.mu.Unlock()
		return
	}
	w.cursorUpdateQueued = true
	w.mu.Unlock()
	fyne.Do(w.applyCursorUpdate)
}

func (w *RemoteVideoWidget) applyCursorUpdate() {
	w.mu.Lock()
	cur, moved := w.cursorState, w.cursorMoved
	w.cursorUpdateQueued, w.cursorMoved = false, false
	refreshNative := w.refreshNativeCursor
	w.mu.Unlock()
	if moved && w.followRemoteCursor != nil {
		w.followRemoteCursor(cur)
	}
	w.refreshCursorOverlay(w.Size())
	if refreshNative != nil {
		refreshNative()
	}
}

func (w *RemoteVideoWidget) overlayPointerLocked() *remotePointerImage {
	if w.cursorImage == nil && w.followViaOverlay {
		return defaultOverlayPointer
	}
	return w.cursorImage
}

func (w *RemoteVideoWidget) refreshCursorOverlay(size fyne.Size) {
	w.mu.Lock()
	cur, pointer := w.cursorState, w.overlayPointerLocked()
	rw, rh := w.remoteW, w.remoteH
	w.mu.Unlock()
	if (w.controlActive.Load() && !w.showFollowedCursor) || !cur.Visible || pointer == nil {
		if w.cursorCanvas.Visible() {
			w.cursorCanvas.Hide()
		}
		return
	}
	if w.cursorCanvas.Image != pointer.rgba {
		w.cursorCanvas.Image = pointer.rgba
		w.cursorCanvas.Refresh()
	}
	vpPos, vpSz := w.viewportBounds(size)
	movedOrResized := false
	if vpSz.Width > 1 && vpSz.Height > 1 {
		scaleX := vpSz.Width / float32(max(1, rw))
		scaleY := vpSz.Height / float32(max(1, rh))
		baseW, baseH := pointer.rgba.Bounds().Dx(), pointer.rgba.Bounds().Dy()
		baseHotX, baseHotY := pointer.x, pointer.y
		if cur.Width > 0 && cur.Height > 0 {
			baseW, baseH = int(cur.Width), int(cur.Height)
			baseHotX, baseHotY = int(cur.HotspotX), int(cur.HotspotY)
		}
		cw := float32(baseW) * scaleX
		ch := float32(baseH) * scaleY
		cx := vpPos.X + (float32(cur.NormX)/65535.0)*(vpSz.Width-1) - float32(baseHotX)*scaleX
		cy := vpPos.Y + (float32(cur.NormY)/65535.0)*(vpSz.Height-1) - float32(baseHotY)*scaleY
		maxX := vpPos.X + max(float32(0), vpSz.Width-cw)
		maxY := vpPos.Y + max(float32(0), vpSz.Height-ch)
		cx = min(maxX, max(vpPos.X, cx))
		cy = min(maxY, max(vpPos.Y, cy))
		newPos := fyne.NewPos(cx, cy)
		newSz := fyne.NewSize(cw, ch)
		if w.cursorCanvas.Position() != newPos {
			w.cursorCanvas.Move(newPos)
			movedOrResized = true
		}
		if w.cursorCanvas.Size() != newSz {
			w.cursorCanvas.Resize(newSz)
			movedOrResized = true
		}
	}
	if !w.cursorCanvas.Visible() {
		w.cursorCanvas.Show()
		w.cursorCanvas.Refresh()
	} else if movedOrResized {
		w.cursorCanvas.Refresh()
	}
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

	r.w.refreshCursorOverlay(size)
}

func (r *remoteVideoRenderer) MinSize() fyne.Size {
	return fyne.NewSize(120, 90)
}

func (r *remoteVideoRenderer) Refresh() {
	r.Layout(r.w.Size())
	r.bg.Refresh()
	r.w.videoCanvas.Refresh()
}

func (r *remoteVideoRenderer) Objects() []fyne.CanvasObject { return r.objects }
func (r *remoteVideoRenderer) Destroy()                     {}
