package viewer

import (
	"image"
	"math"
	"runtime"
	"slices"
	"sync/atomic"
	"testing"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/test"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

func TestFyneSIMDVideoPresenterNV12RingBufferZeroLeak(t *testing.T) {
	pres := NewFyneSIMDVideoPresenter(nil)
	pres.SetUIDispatcher(func(fn func()) { fn() })
	defer pres.Close()

	w, h := 64, 36
	yPlane := make([]byte, w*h)
	uvPlane := make([]byte, w*(h/2))
	for i := range yPlane {
		yPlane[i] = 180
	}
	for i := range uvPlane {
		uvPlane[i] = 128
	}

	var released atomic.Int32
	for i := 0; i < 8; i++ {
		pres.Present(&media.DecodedFrame{
			Width:     w,
			Height:    h,
			Format:    media.FormatNV12,
			YPlane:    yPlane,
			UVPlane:   uvPlane,
			YStride:   w,
			UVStride:  w,
			ReleaseFn: func() { released.Add(1) },
		})
	}

	deadline := time.Now().Add(time.Second)
	for time.Now().Before(deadline) && released.Load() < 8 {
		time.Sleep(10 * time.Millisecond)
	}
	if released.Load() != 8 {
		t.Fatalf("expected all 8 frames released, got %d", released.Load())
	}
	st := pres.Stats()
	if st.PresentedFrames == 0 {
		t.Fatalf("expected >= 1 presented frame, stats=%+v", st)
	}
}

func TestRemoteVideoWidgetKeymapAndFocusLostRelease(t *testing.T) {
	var events []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(ev protocol.RemoteInputEvent) {
		events = append(events, ev)
	})
	w.SetControlActive(true)
	if !w.AcceptsTab() {
		t.Fatal("expected AcceptsTab() == true while remote control is active")
	}

	w.KeyDown(&fyne.KeyEvent{Name: fyne.KeyTab})
	w.KeyDown(&fyne.KeyEvent{Name: desktop.KeyControlLeft})
	w.KeyDown(&fyne.KeyEvent{Name: fyne.KeyA})
	if len(events) != 3 || events[0].HIDUsageID != 0x2B || events[1].HIDUsageID != 0xE0 || events[2].HIDUsageID != 0x04 {
		t.Fatalf("unexpected HID key press events: %+v", events)
	}

	w.FocusLost()
	if len(events) != 6 || events[5].HIDUsageID != 0xE0 {
		t.Fatalf("expected held keys released before Control on focus loss, got %+v", events)
	}
	for _, ev := range events[3:] {
		if ev.Action != protocol.InputActionRelease {
			t.Fatalf("expected release action on FocusLost, got %+v", ev)
		}
	}
	w.KeyUp(&fyne.KeyEvent{Name: desktop.KeyControlLeft})
	w.KeyDown(&fyne.KeyEvent{Name: fyne.KeyA})
	w.TypedRune('a')
	if len(events) != 7 || events[6].Kind != protocol.InputKindText || events[6].CodePoint != 'a' {
		t.Fatalf("expected plain text after focus loss, got %+v", events)
	}
}

func TestRemoteVideoWidgetSendsComposedTextOnce(t *testing.T) {
	var events []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(ev protocol.RemoteInputEvent) { events = append(events, ev) })
	w.SetControlActive(true)
	key := func(name fyne.KeyName) *fyne.KeyEvent { return &fyne.KeyEvent{Name: name} }

	w.KeyDown(key(desktop.KeyShiftLeft))
	w.KeyDown(key(fyne.Key2))
	w.TypedRune('@')
	w.TypedRune('@') // Repeated text while the physical key is held.
	w.KeyUp(key(fyne.Key2))
	w.KeyUp(key(desktop.KeyShiftLeft))
	w.KeyDown(key(fyne.KeyUnknown)) // Dead key, no completed character yet.
	w.KeyUp(key(fyne.KeyUnknown))
	w.KeyDown(key(fyne.KeyE))
	w.TypedRune('é')
	w.KeyUp(key(fyne.KeyE))
	w.KeyDown(key(fyne.KeySpace))
	w.TypedRune(' ')
	w.KeyUp(key(fyne.KeySpace))
	w.TypedRune('😀')
	w.TypedRune('\t')
	w.TypedRune(0xD800)

	want := []rune{'@', '@', 'é', ' ', '😀'}
	if len(events) != len(want) {
		t.Fatalf("got %+v, want only %q", events, want)
	}
	for i, ev := range events {
		if ev.Kind != protocol.InputKindText || ev.CodePoint != uint32(want[i]) {
			t.Fatalf("event %d is %+v, want text %q", i, ev, want[i])
		}
	}
}

func TestRemoteVideoWidgetKeepsModifiersWithShortcuts(t *testing.T) {
	var events []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(ev protocol.RemoteInputEvent) { events = append(events, ev) })
	w.SetControlActive(true)
	key := func(name fyne.KeyName) *fyne.KeyEvent { return &fyne.KeyEvent{Name: name} }

	w.KeyDown(key(desktop.KeyControlLeft))
	w.KeyDown(key(fyne.KeyC))
	w.TypedRune('c')
	w.KeyUp(key(desktop.KeyControlLeft))
	w.KeyUp(key(fyne.KeyC))
	w.KeyDown(key(desktop.KeyShiftRight))
	w.KeyDown(key(fyne.KeyLeft))
	w.KeyUp(key(fyne.KeyLeft))
	w.KeyDown(key(fyne.Key2))
	w.TypedRune('"')
	w.KeyUp(key(fyne.Key2))
	w.KeyUp(key(desktop.KeyShiftRight))

	want := []protocol.RemoteInputEvent{
		keyInputEvent(0xE0, protocol.InputActionPress), keyInputEvent(0x06, protocol.InputActionPress),
		keyInputEvent(0xE0, protocol.InputActionRelease), keyInputEvent(0x06, protocol.InputActionRelease),
		keyInputEvent(0xE5, protocol.InputActionPress), keyInputEvent(0x50, protocol.InputActionPress),
		keyInputEvent(0x50, protocol.InputActionRelease), keyInputEvent(0xE5, protocol.InputActionRelease),
		{Kind: protocol.InputKindText, CodePoint: '"'},
	}
	if !slices.Equal(events, want) {
		t.Fatalf("got %+v, want %+v", events, want)
	}
}

func TestRemoteKeyboardModifierCompositionPolicy(t *testing.T) {
	for _, goos := range []string{"windows", "linux"} {
		if !rightAlt.allowsText(goos, true) || rightAlt.allowsText(goos, false) || leftAlt.allowsText(goos, true) {
			t.Errorf("%s must distinguish AltGr from Alt shortcuts", goos)
		}
		if (rightAlt | leftControl).allowsText(goos, true) {
			t.Errorf("%s must preserve a physically held Ctrl during a shortcut", goos)
		}
	}
	if !leftAlt.allowsText("darwin", false) || !rightAlt.allowsText("darwin", false) || leftSuper.allowsText("darwin", false) {
		t.Error("macOS must allow Option composition and preserve Command shortcuts")
	}
}

type mockGPUInterop struct {
	allowDirect      bool
	allowMaterialize bool
	directCalls      atomic.Int32
	materializeCalls atomic.Int32
	closed           atomic.Bool
}

func (m *mockGPUInterop) PresentGPUSurface(gpuHandle uintptr, width, height int) bool {
	m.directCalls.Add(1)
	return m.allowDirect && gpuHandle != 0
}

func (m *mockGPUInterop) MaterializeGPUSurfaceRGBA(gpuHandle uintptr, width, height int, dstRGBA []byte, _ int) bool {
	m.materializeCalls.Add(1)
	if !m.allowMaterialize || gpuHandle == 0 {
		return false
	}
	for i := 0; i+3 < len(dstRGBA); i += 4 {
		dstRGBA[i] = 10
		dstRGBA[i+1] = 20
		dstRGBA[i+2] = 30
		dstRGBA[i+3] = 255
	}
	return true
}

func (m *mockGPUInterop) Close() {
	m.closed.Store(true)
}

func TestGLInteropVideoPresenterZeroCopyAndFallback(t *testing.T) {
	stage1 := NewFyneSIMDVideoPresenter(nil)
	stage1.SetUIDispatcher(func(fn func()) { fn() })

	interop := &mockGPUInterop{allowDirect: true}
	stage2 := NewGLInteropVideoPresenter(interop, stage1)

	// 1. Hardware GPU surface frame -> presented via Stage 2 zero-copy
	releasedGPU := make(chan struct{}, 1)
	stage2.Present(&media.DecodedFrame{
		Width:     64,
		Height:    64,
		Hardware:  true,
		GPUHandle: 0xDEADBEEF,
		ReleaseFn: func() { releasedGPU <- struct{}{} },
	})
	select {
	case <-releasedGPU:
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for Stage 2 GPU frame release")
	}

	// 2. Software NV12 frame -> automatically routed to Stage 1 SIMD presenter
	releasedSW := make(chan struct{}, 1)
	y := make([]byte, 16*16)
	uv := make([]byte, 16*8)
	stage2.Present(&media.DecodedFrame{
		Width:     16,
		Height:    16,
		Format:    media.FormatNV12,
		YPlane:    y,
		UVPlane:   uv,
		YStride:   16,
		UVStride:  16,
		ReleaseFn: func() { releasedSW <- struct{}{} },
	})
	select {
	case <-releasedSW:
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for Stage 1 fallback frame release")
	}

	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if stage2.Stats().PresentedFrames >= 2 {
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	if got := stage2.Stats().PresentedFrames; got < 2 {
		t.Fatalf("expected >= 2 presented frames across Stage 2 + Stage 1, got %d", got)
	}
	stage2.Close()
	if !interop.closed.Load() {
		t.Fatal("expected GPUSurfaceInterop.Close() to be called")
	}
}

func TestRemoteVideoWidgetEmitsMoveBeforeZeroCoordClickAndScroll(t *testing.T) {
	var events []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(ev protocol.RemoteInputEvent) {
		events = append(events, ev)
	})
	w.Resize(fyne.NewSize(800, 450))
	w.SetControlActive(true)

	pos := fyne.NewPos(400, 225)
	w.MouseDown(&desktop.MouseEvent{
		PointEvent: fyne.PointEvent{Position: pos},
		Button:     desktop.MouseButtonPrimary,
	})
	w.MouseUp(&desktop.MouseEvent{
		PointEvent: fyne.PointEvent{Position: pos},
		Button:     desktop.MouseButtonPrimary,
	})
	w.Scrolled(&fyne.ScrollEvent{
		PointEvent: fyne.PointEvent{Position: pos},
		Scrolled:   fyne.Delta{DY: 5},
	})

	if len(events) != 4 {
		t.Fatalf("expected 4 events (move, down, up, scroll), got %d: %+v", len(events), events)
	}
	if events[0].Kind != protocol.InputKindMouseMove || events[0].NormX == 0 || events[0].NormY == 0 {
		t.Fatalf("expected initial MouseMove with non-zero coords, got %+v", events[0])
	}
	if events[1].Kind != protocol.InputKindMouseButton || events[1].Action != protocol.InputActionPress ||
		events[1].NormX != 0 || events[1].NormY != 0 {
		t.Fatalf("expected MouseButton Press with zero NormX/NormY, got %+v", events[1])
	}
	if events[2].Kind != protocol.InputKindMouseButton || events[2].Action != protocol.InputActionRelease ||
		events[2].NormX != 0 || events[2].NormY != 0 {
		t.Fatalf("expected MouseButton Release with zero NormX/NormY, got %+v", events[2])
	}
	if events[3].Kind != protocol.InputKindMouseWheel || events[3].NormX != 0 || events[3].NormY != 0 {
		t.Fatalf("expected MouseWheel with zero NormX/NormY, got %+v", events[3])
	}

	var seqVal protocol.InputSequenceValidator
	for i, ev := range events {
		ev.Sequence = uint64(i)
		if err := protocol.ValidateRemoteInputEvent(ev); err != nil {
			t.Fatalf("event %d invalid: %v (%+v)", i, err, ev)
		}
		if err := seqVal.Accept(ev.Sequence); err != nil {
			t.Fatalf("event %d sequence failed: %v", i, err)
		}
	}
}

func TestRemoteSessionWindowWrapPresenterPreservesFallbackStage1(t *testing.T) {
	fApp := test.NewApp()
	defer fApp.Quit()

	rWin := NewRemoteSessionWindow(fApp, "Peer-Test", false, RemoteSessionActions{})
	defer rWin.Close()

	// Configure Stage 1 synchronous UI dispatch for deterministic headless verification.
	if fPres, ok := rWin.Presenter().(*FyneSIMDVideoPresenter); ok {
		fPres.SetUIDispatcher(func(fn func()) { fn() })
	}

	// Simulate macOS TryWrapZeroCopyPresenter where PresentGPUSurface returns false
	// and falls back to the Stage 1 FyneSIMDVideoPresenter!
	interop := &mockGPUInterop{allowDirect: false, allowMaterialize: false}
	rWin.WrapPresenter(func(fb media.VideoPresenter) media.VideoPresenter {
		return NewGLInteropVideoPresenter(interop, fb)
	})

	released := make(chan struct{}, 1)
	y := make([]byte, 32*32)
	uv := make([]byte, 32*16)
	for i := range y {
		y[i] = 200
	}
	for i := range uv {
		uv[i] = 128
	}

	rWin.Presenter().Present(&media.DecodedFrame{
		Width:     32,
		Height:    32,
		Format:    media.FormatNV12,
		YPlane:    y,
		UVPlane:   uv,
		YStride:   32,
		UVStride:  32,
		ReleaseFn: func() { released <- struct{}{} },
	})

	select {
	case <-released:
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for wrapped Stage 1 presenter to release frame")
	}

	if got := rWin.Presenter().Stats().PresentedFrames; got < 1 {
		t.Fatalf("expected >= 1 presented frame after WrapPresenter, got %d (black screen regression!)", got)
	}
	if rWin.VideoWidget().VideoCanvas().Image == nil {
		t.Fatal("expected VideoCanvas().Image to be non-nil after presenting NV12 frame")
	}
}

func TestRemoteVideoUsesSingleCursorDuringControl(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	w := NewRemoteVideoWidget(nil)
	remote := protocol.RemoteCursorState{
		Visible: true, ImageID: 12, ImageWidth: 1, ImageHeight: 1,
		ImageBGRA: []byte{0, 0, 255, 255},
	}
	w.ApplyRemoteCursor(remote)
	if w.cursorCanvas.Hidden {
		t.Fatal("view-only mode should display the peer cursor")
	}
	w.SetControlActive(true)
	if !w.cursorCanvas.Hidden {
		t.Fatal("the remote cursor overlay must be hidden during control")
	}
	cursor, _, _ := w.Cursor().Image()
	if cursor == nil {
		t.Fatal("the native cursor should use the peer bitmap")
	}
	remote.ImageBGRA = nil
	remote.NormX = 20
	w.ApplyRemoteCursor(remote)
	if got, _, _ := w.Cursor().Image(); got != cursor || !w.cursorCanvas.Hidden {
		t.Fatal("position updates must reuse the native cursor without restoring the overlay")
	}
	w.SetControlActive(false)
	if w.cursorCanvas.Hidden || w.Cursor() != desktop.DefaultCursor {
		t.Fatal("ending control must restore view-only pointer behavior")
	}
	w.SetControlActive(true)
	w.ApplyRemoteCursor(protocol.RemoteCursorState{})
	if w.Cursor() != desktop.HiddenCursor {
		t.Fatal("hidden remote cursor should be honored")
	}
}

func TestRemotePointerFollowsMovementWithoutEchoingInput(t *testing.T) {
	test.NewTempApp(t)
	var sent []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(event protocol.RemoteInputEvent) { sent = append(sent, event) })
	w.Resize(fyne.NewSize(160, 90))
	w.SetControlActive(true)
	now := time.Now()
	followed := 0
	w.followRemoteCursor = func(cursor protocol.RemoteCursorState) {
		if w.shouldFollowRemoteCursor(cursor, now) {
			followed++
		}
	}

	cursor := protocol.RemoteCursorState{Visible: true, NormX: 10000, NormY: 32768}
	w.ApplyRemoteCursor(cursor)
	cursor.Shape = protocol.CursorShapeHand
	w.ApplyRemoteCursor(cursor)
	if followed != 0 {
		t.Fatal("initial and shape-only updates must not move the local pointer")
	}

	w.pointerMoved(fyne.NewPos(40, 45), now)
	cursor.NormX = 40000
	w.ApplyRemoteCursor(cursor)
	if followed != 0 {
		t.Fatal("the local pointer should take precedence during recent input")
	}
	now = now.Add(time.Second)
	cursor.NormX = 16384 // The last position sent by the Viewer.
	w.ApplyRemoteCursor(cursor)
	if followed != 0 {
		t.Fatal("the echoed local position must not move the pointer")
	}
	cursor.NormX = 32768
	w.ApplyRemoteCursor(cursor)
	if followed != 1 {
		t.Fatal("an independent move from the assisted computer must be followed")
	}

	target := fyne.NewPos(80, 45)
	previousTarget := fyne.NewPos(70, 45)
	w.setReplicatedPointer(&previousTarget)
	w.setReplicatedPointer(&target)
	w.pointerMoved(previousTarget, now)
	w.pointerMoved(target.AddXY(0.5, 0), now)
	if len(sent) != 1 {
		t.Fatalf("replicated movement was sent back to the peer: %+v", sent)
	}
	// A click may carry the previous Fyne position when the OS warp produced
	// no motion event. Both press and release use the replicated point.
	click := &desktop.MouseEvent{
		PointEvent: fyne.PointEvent{Position: fyne.NewPos(40, 45)},
		Button:     desktop.MouseButtonPrimary,
	}
	w.MouseDown(click)
	w.MouseUp(click)
	if len(sent) != 4 || sent[1].NormX != 32768 ||
		sent[2].Action != protocol.InputActionPress || sent[3].Action != protocol.InputActionRelease {
		t.Fatalf("unexpected input after clicking at the replicated position: %+v", sent)
	}
	w.pointerMoved(fyne.NewPos(100, 45), now.Add(time.Second))
	if len(sent) != 5 || sent[4].NormX != 40959 {
		t.Fatalf("real local motion should resume control: %+v", sent)
	}
}

func TestRemotePointerCrossesTopTabAndSessionMonitor(t *testing.T) {
	app := test.NewTempApp(t)
	var sent []protocol.RemoteInputEvent
	r := NewRemoteSessionWindow(app, "Remote", true, RemoteSessionActions{
		OnSendInput: func(event protocol.RemoteInputEvent) { sent = append(sent, event) },
	})
	defer r.Close()
	r.ShowWithoutVideo(fyne.NewSize(1000, 700))
	r.win.Resize(fyne.NewSize(800, 450))
	r.video.Resize(fyne.NewSize(800, 450))
	r.video.SetControlActive(true)
	r.UpdateSessionMonitor(SessionMonitorSample{At: time.Now(), FramesPresented: 1})

	driver := app.Driver()
	videoOrigin := driver.AbsolutePositionForObject(r.video)
	offset, size := r.video.viewportBounds(r.video.Size())
	origin := videoOrigin.Add(offset)
	tab := r.toolbar.Objects[len(r.toolbar.Objects)-1].(*remoteToolbarButton)
	tabPos := driver.AbsolutePositionForObject(tab)
	monitorPos := driver.AbsolutePositionForObject(r.monitor)
	monitorCenter := monitorPos.AddXY(r.monitor.Size().Width/2, r.monitor.Size().Height/2)
	current := origin.AddXY(30, 30)
	warps := 0
	r.nativePointer = func(_ fyne.Window, target *fyne.Position) (fyne.Position, bool) {
		// Model a native content rectangle with an exclusive upper edge.
		if current.Y <= origin.Y {
			return fyne.Position{}, false
		}
		if target != nil {
			current = *target
			warps++
		}
		return current, true
	}
	follow := func(position fyne.Position) {
		t.Helper()
		x, y, ok := r.video.mapToNormalized(position.Subtract(videoOrigin))
		if !ok {
			t.Fatalf("target outside the video: %v", position)
		}
		r.followNativeCursor(protocol.RemoteCursorState{Visible: true, NormX: x, NormY: y})
	}

	follow(fyne.NewPos(tabPos.X-12, origin.Y))
	if warps != 1 || current.Y <= origin.Y || positionInObject(current.Subtract(tabPos), tab.Size()) {
		t.Fatalf("expected a warp just inside the top edge beside the tab, got %v", current)
	}
	follow(fyne.NewPos(tabPos.X+tab.Size().Width/2, origin.Y))
	if warps != 2 || current.Y <= origin.Y || !positionInObject(current.Subtract(tabPos), tab.Size()) {
		t.Fatalf("expected a warp just inside the top edge and over the tab, got %v", current)
	}
	if tab.Cursor() != desktop.DefaultCursor {
		t.Fatal("the replicated pointer should remain an arrow over the tab")
	}
	warped := current
	current = current.AddXY(5, 0)
	if tab.Cursor() != desktop.PointerCursor {
		t.Fatal("local movement over the tab should restore the hand cursor")
	}
	current = warped
	r.video.MouseOut()
	follow(fyne.NewPos(tabPos.X+tab.Size().Width+6, origin.Y))
	if warps != 3 || positionInObject(current.Subtract(tabPos), tab.Size()) {
		t.Fatalf("cursor did not leave the tab along the top edge: %v", current)
	}
	follow(monitorCenter)
	if warps != 4 || !positionInObject(current.Subtract(monitorPos), r.monitor.Size()) {
		t.Fatalf("cursor did not enter the monitor: %v", current)
	}
	if r.monitor.Cursor() != desktop.DefaultCursor {
		t.Fatal("the replicated pointer should remain an arrow over the monitor")
	}
	r.video.MouseOut()
	follow(origin.AddXY(size.Width/4, size.Height/2))
	if warps != 5 || positionInObject(current.Subtract(monitorPos), r.monitor.Size()) {
		t.Fatalf("cursor did not leave the monitor: %v", current)
	}
	r.video.MouseIn(&desktop.MouseEvent{PointEvent: fyne.PointEvent{Position: current.Subtract(videoOrigin)}})
	r.video.pointerMoved(current.Subtract(videoOrigin), time.Now())
	if len(sent) != 0 {
		t.Fatalf("replicated movement was sent back to the peer: %+v", sent)
	}

	current = monitorCenter // The Viewer operator has moved over the monitor.
	if r.monitor.Cursor() != desktop.CrosshairCursor {
		t.Fatal("local movement over the monitor should restore the crosshair")
	}
	follow(origin.AddXY(size.Width/4, size.Height/3))
	if warps != 5 || r.video.replicatedPointer != nil {
		t.Fatal("replication took over the local pointer on the monitor")
	}
}

func TestRemotePointerTargetStaysInsideFractionalViewport(t *testing.T) {
	origin := fyne.NewPos(10.6, 24.4)
	size := fyne.NewSize(343.4, 193.2)
	const scale = 1.25
	for _, edge := range []uint16{0, 65535} {
		position, ok := remotePointerTarget(protocol.RemoteCursorState{NormX: edge, NormY: edge}, origin, size, scale)
		x := float32(math.Round(float64(position.X*scale))) / scale
		y := float32(math.Round(float64(position.Y*scale))) / scale
		if !ok || x <= origin.X || y <= origin.Y || !positionInObject(fyne.NewPos(x, y).Subtract(origin), size) {
			t.Fatalf("edge %d rounded outside the viewport to (%f, %f)", edge, x, y)
		}
	}
}

func TestWaylandShowsIndependentRemoteMotionDuringControl(t *testing.T) {
	app := test.NewTempApp(t)
	var sent []protocol.RemoteInputEvent
	r := NewRemoteSessionWindow(app, "Remote", false, RemoteSessionActions{
		OnSendInput: func(event protocol.RemoteInputEvent) { sent = append(sent, event) },
	})
	defer r.Close()
	r.createWindow()
	r.win.Resize(fyne.NewSize(640, 360))
	r.waiting.Hide()
	w := r.VideoWidget()
	w.Resize(fyne.NewSize(640, 360))
	w.followViaOverlay = true
	w.SetControlActive(true)

	cursor := protocol.RemoteCursorState{Visible: true, NormX: 20000, NormY: 32768}
	w.ApplyRemoteCursor(cursor)
	cursor.NormX = 32768
	w.ApplyRemoteCursor(cursor)
	_, area := r.nativeVideoArea()
	if !w.cursorCanvas.Visible() || area.Cursor.Pixels != defaultOverlayPointer.rgba ||
		area.Cursor.Size.IsZero() || area.UseSoftware {
		t.Fatalf("position-only cursor should be composited over the native video: %+v", area)
	}
	if len(sent) != 0 {
		t.Fatalf("displaying the remote cursor sent input: %+v", sent)
	}

	w.pointerMoved(fyne.NewPos(160, 180), time.Now())
	if w.cursorCanvas.Visible() || len(sent) != 1 || sent[0].NormX != 16384 {
		t.Fatalf("local motion did not take over: overlay=%t, input=%+v", w.cursorCanvas.Visible(), sent)
	}
	cursor.NormX = sent[0].NormX
	w.ApplyRemoteCursor(cursor)
	if w.cursorCanvas.Visible() || len(sent) != 1 {
		t.Fatal("feedback of local input restored the remote overlay")
	}
}

func TestNativeCursorBitmapFollowsRemoteViewport(t *testing.T) {
	app := test.NewTempApp(t)
	r := NewRemoteSessionWindow(app, "Remote", false, RemoteSessionActions{})
	defer r.Close()
	r.createWindow()
	w := r.VideoWidget()
	w.SetRemoteDimensions(1920, 1200)
	w.ApplyRemoteCursor(protocol.RemoteCursorState{
		Visible: true, ImageID: 1, Width: 48, Height: 48, HotspotX: 6, HotspotY: 8,
		ImageWidth: 48, ImageHeight: 48, ImageHotX: 6, ImageHotY: 8,
		ImageBGRA: make([]byte, 48*48*4),
	})
	w.mu.Lock()
	// Height limits the video to 960x600 inside the 1280x600 widget.
	cursor := w.cursorForViewportLocked(fyne.NewSize(1280, 600), 1)
	reused := w.cursorForViewportLocked(fyne.NewSize(1280, 600), 1)
	native := w.cursorForViewportLocked(fyne.NewSize(1920, 1200), 1)
	original := w.cursorImage
	w.mu.Unlock()
	if cursor.rgba.Bounds().Dx() != 24 || cursor.rgba.Bounds().Dy() != 24 || cursor.x != 3 || cursor.y != 4 {
		t.Fatalf("unexpected scaled cursor %v with hotspot (%d, %d)", cursor.rgba.Bounds(), cursor.x, cursor.y)
	}
	if reused != cursor || native != original {
		t.Fatal("cursor should be reused at unchanged size and use the original at 1:1")
	}
	if runtime.GOOS == "windows" || runtime.GOOS == "linux" {
		w.SetControlActive(true)
		w.Resize(fyne.NewSize(1280, 600))
		r.win.Canvas().(interface{ SetScale(float32) }).SetScale(1.5)
		bitmap, x, y := w.Cursor().Image()
		if bitmap.Bounds().Dx() != 36 || bitmap.Bounds().Dy() != 36 || x != 5 || y != 6 {
			t.Fatalf("%s cursor did not follow the viewport at 150%% DPI: %v, (%d, %d)", runtime.GOOS, bitmap.Bounds(), x, y)
		}
	}
}

func TestPointerMotionPacesDragAndPreservesReleasePosition(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	var events []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(event protocol.RemoteInputEvent) {
		events = append(events, event)
	})
	w.Resize(fyne.NewSize(160, 90))
	w.SetControlActive(true)
	mouse := func(x float32) *desktop.MouseEvent {
		return &desktop.MouseEvent{
			PointEvent: fyne.PointEvent{Position: fyne.NewPos(x, 45)},
			Button:     desktop.MouseButtonPrimary,
		}
	}
	w.MouseDown(mouse(16))
	now := time.Now()
	w.sendPointerMotion(10000, 30000, now)
	w.sendPointerMotion(16000, 30000, now.Add(15*time.Millisecond))
	w.sendPointerMotion(22000, 30000, now.Add(16*time.Millisecond))
	w.MouseUp(mouse(80))

	if len(events) != 6 {
		t.Fatalf("got %d events, want down position, press, two paced moves, up position, release: %+v", len(events), events)
	}
	if events[2].NormX != 10000 || events[3].NormX != 22000 ||
		events[4].Kind != protocol.InputKindMouseMove || events[4].NormX != 32768 ||
		events[5].Kind != protocol.InputKindMouseButton || events[5].Action != protocol.InputActionRelease {
		t.Fatalf("unexpected drag or release events: %+v", events)
	}
}

func TestNativePointerMotionBypassesFyneMotionAndKeepsClickPosition(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	var events []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(event protocol.RemoteInputEvent) {
		events = append(events, event)
	})
	w.Resize(fyne.NewSize(160, 90))
	w.SetControlActive(true)
	mouse := func(x float32) *desktop.MouseEvent {
		return &desktop.MouseEvent{
			PointEvent: fyne.PointEvent{Position: fyne.NewPos(x, 45)},
			Button:     desktop.MouseButtonPrimary,
		}
	}
	w.MouseMoved(mouse(20))
	w.setNativePointerMotion(true)
	w.MouseMoved(mouse(30))
	w.pointerMoved(fyne.NewPos(40, 45), time.Unix(10, 0))
	w.MouseDown(mouse(80))

	if len(events) != 4 || events[1].Kind != protocol.InputKindMouseMove || events[1].NormX != 16384 ||
		events[2].Kind != protocol.InputKindMouseMove || events[2].NormX != 32768 ||
		events[3].Kind != protocol.InputKindMouseButton || events[3].Action != protocol.InputActionPress {
		t.Fatalf("unexpected motion or click events: %+v", events)
	}
}

func TestConvertDecodedToRGBAGuardsEmptyPlanes(t *testing.T) {
	dst := image.NewRGBA(image.Rect(0, 0, 16, 16))
	// Neither FormatBGRA nor FormatNV12 with empty/undersized planes may panic.
	convertDecodedToRGBA(&media.DecodedFrame{
		Width:  16,
		Height: 16,
		Format: media.FormatBGRA,
	}, dst)
	convertDecodedToRGBA(&media.DecodedFrame{
		Width:    16,
		Height:   16,
		Format:   media.FormatNV12,
		YPlane:   make([]byte, 4),
		UVPlane:  make([]byte, 2),
		YStride:  16,
		UVStride: 16,
	}, dst)
}

type failingGPUInterop struct{}

func (failingGPUInterop) PresentGPUSurface(uintptr, int, int) bool { return false }
func (failingGPUInterop) MaterializeGPUSurfaceRGBA(uintptr, int, int, []byte, int) bool {
	return false
}
func (failingGPUInterop) Close() {}

type recordingPresenter struct {
	calls atomic.Int32
}

func (p *recordingPresenter) Present(f *media.DecodedFrame) {
	p.calls.Add(1)
	if f != nil {
		f.Release()
	}
}
func (p *recordingPresenter) Stats() media.PresenterStats { return media.PresenterStats{} }
func (p *recordingPresenter) Close()                      {}

func TestGLInteropDoesNotFallbackOnPlaneLessGPUFrame(t *testing.T) {
	fb := &recordingPresenter{}
	p := NewGLInteropVideoPresenter(failingGPUInterop{}, fb)
	defer p.Close()

	var released atomic.Int32
	p.Present(&media.DecodedFrame{
		Width:     64,
		Height:    36,
		Format:    media.FormatNV12,
		GPUHandle: 0x1234,
		ReleaseFn: func() { released.Add(1) },
	})
	deadline := time.Now().Add(time.Second)
	for time.Now().Before(deadline) && released.Load() == 0 {
		time.Sleep(5 * time.Millisecond)
	}
	if fb.calls.Load() != 0 {
		t.Fatalf("GPU-only frame without CPU planes must not be forwarded to software fallback, calls=%d", fb.calls.Load())
	}
	if released.Load() != 1 {
		t.Fatalf("expected GPU-only frame to be released exactly once, got %d", released.Load())
	}
}

func TestExitFullscreenRestoresWindowedCanvasSizeOnLinux(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("Linux Wayland fullscreen canvas sync regression test")
	}
	app := test.NewTempApp(t)
	r := NewRemoteSessionWindow(app, "Remote", false, RemoteSessionActions{})
	defer r.Close()
	r.createWindow()

	windowed := fyne.NewSize(1024, 640)
	fullscreen := fyne.NewSize(1536, 960)
	r.win.Resize(windowed)
	r.toggleFullscreen()
	if !r.win.FullScreen() {
		t.Fatal("expected viewer window to enter fullscreen")
	}
	// Simulate the compositor expanding the canvas to fullscreen size.
	r.win.Resize(fullscreen)
	if got := r.win.Canvas().Size(); got != fullscreen {
		t.Fatalf("expected fullscreen canvas %v, got %v", fullscreen, got)
	}
	r.toggleFullscreen()
	if r.win.FullScreen() {
		t.Fatal("expected viewer window to exit fullscreen")
	}
	if got := r.win.Canvas().Size(); got != windowed {
		t.Fatalf("expected canvas to restore to %v on fullscreen exit, got %v", windowed, got)
	}
}

func TestKeyAutoRepeatViaTypedKey(t *testing.T) {
	var events []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(ev protocol.RemoteInputEvent) { events = append(events, ev) })
	w.SetControlActive(true)
	bs := &fyne.KeyEvent{Name: fyne.KeyBackspace}

	// Initial press delivers KeyDown + TypedKey -> must emit only 1 press.
	w.KeyDown(bs)
	w.TypedKey(bs)
	// Subsequent auto-repeat ticks deliver TypedKey only -> each emits a press.
	w.TypedKey(bs)
	w.TypedKey(bs)
	w.KeyUp(bs)

	want := []protocol.RemoteInputEvent{
		keyInputEvent(0x2A, protocol.InputActionPress),
		keyInputEvent(0x2A, protocol.InputActionPress),
		keyInputEvent(0x2A, protocol.InputActionPress),
		keyInputEvent(0x2A, protocol.InputActionRelease),
	}
	if !slices.Equal(events, want) {
		t.Fatalf("auto-repeat events = %+v, want %+v", events, want)
	}
}

func TestWheelDeltaNormalizedPerOSAndShiftScroll(t *testing.T) {
	if got := wheelDeltaForOS("darwin", 0, 10, false); got != 120 {
		t.Fatalf("darwin wheel delta = %d, want 120", got)
	}
	if got := wheelDeltaForOS("windows", 0, 25, false); got != 120 {
		t.Fatalf("windows wheel delta = %d, want 120", got)
	}
	if got := wheelDeltaForOS("linux", 0, -25, false); got != -120 {
		t.Fatalf("linux wheel delta = %d, want -120", got)
	}
	if got := wheelDeltaForOS("windows", 25, 0, true); got != 120 {
		t.Fatalf("windows Shift+Scroll DX fallback = %d, want 120", got)
	}
	if got := wheelDeltaForOS("windows", 25, 0, false); got != 0 {
		t.Fatalf("horizontal wheel without Shift = %d, want 0", got)
	}
}

func TestSuperKeyStaysLocalOnMacAndLinux(t *testing.T) {
	if runtime.GOOS != "darwin" && runtime.GOOS != "linux" {
		t.Skip("macOS/Linux Super filter test")
	}
	var events []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(ev protocol.RemoteInputEvent) { events = append(events, ev) })
	w.SetControlActive(true)

	w.KeyDown(&fyne.KeyEvent{Name: desktop.KeySuperLeft})
	w.KeyDown(&fyne.KeyEvent{Name: fyne.KeyL})
	w.KeyUp(&fyne.KeyEvent{Name: fyne.KeyL})
	w.KeyUp(&fyne.KeyEvent{Name: desktop.KeySuperLeft})
	if len(events) != 0 {
		t.Fatalf("expected Super+L to stay strictly local, got %+v", events)
	}
}

func TestCtrlClickOnDarwinRemapsBackToLeftClick(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("macOS Ctrl+Click remap test")
	}
	var events []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(ev protocol.RemoteInputEvent) { events = append(events, ev) })
	w.Resize(fyne.NewSize(800, 450))
	w.SetControlActive(true)

	pos := fyne.NewPos(400, 225)
	w.KeyDown(&fyne.KeyEvent{Name: desktop.KeyControlLeft})
	// Simulate Fyne GLFW remapping Ctrl+LeftClick -> Secondary on press,
	// and Primary on release after Ctrl is released first.
	w.MouseDown(&desktop.MouseEvent{PointEvent: fyne.PointEvent{Position: pos}, Button: desktop.MouseButtonSecondary})
	w.KeyUp(&fyne.KeyEvent{Name: desktop.KeyControlLeft})
	w.MouseUp(&desktop.MouseEvent{PointEvent: fyne.PointEvent{Position: pos}, Button: desktop.MouseButtonPrimary})

	var presses, releases []protocol.MouseButton
	for _, ev := range events {
		if ev.Kind == protocol.InputKindMouseButton {
			if ev.Action == protocol.InputActionPress {
				presses = append(presses, ev.Button)
			} else {
				releases = append(releases, ev.Button)
			}
		}
	}
	if !slices.Equal(presses, []protocol.MouseButton{protocol.MouseButtonLeft}) ||
		!slices.Equal(releases, []protocol.MouseButton{protocol.MouseButtonLeft}) {
		t.Fatalf("Ctrl+Click buttons = presses:%v releases:%v, want Left press+release", presses, releases)
	}
}

func TestSetRemoteDimensionsForcesFreshMouseMove(t *testing.T) {
	var events []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(ev protocol.RemoteInputEvent) { events = append(events, ev) })
	w.Resize(fyne.NewSize(800, 450))
	w.SetControlActive(true)

	pos := fyne.NewPos(400, 225)
	w.MouseDown(&desktop.MouseEvent{PointEvent: fyne.PointEvent{Position: pos}, Button: desktop.MouseButtonPrimary})
	w.MouseUp(&desktop.MouseEvent{PointEvent: fyne.PointEvent{Position: pos}, Button: desktop.MouseButtonPrimary})
	events = nil

	// After a resolution change, clicking the exact same position must emit MouseMove first.
	w.SetRemoteDimensions(1280, 720)
	w.MouseDown(&desktop.MouseEvent{PointEvent: fyne.PointEvent{Position: pos}, Button: desktop.MouseButtonPrimary})
	if len(events) < 2 || events[0].Kind != protocol.InputKindMouseMove || events[1].Kind != protocol.InputKindMouseButton {
		t.Fatalf("expected MouseMove before MouseButton after resolution change, got %+v", events)
	}
}

func TestExtraMouseButtonsBackAndForward(t *testing.T) {
	var events []protocol.RemoteInputEvent
	w := NewRemoteVideoWidget(func(ev protocol.RemoteInputEvent) { events = append(events, ev) })
	w.Resize(fyne.NewSize(800, 450))
	w.SetControlActive(true)

	// Ignored when not hovering over the video surface.
	w.HandleExtraMouseButton(protocol.MouseButtonBack, true)
	if len(events) != 0 {
		t.Fatalf("expected no events when not hovering, got %+v", events)
	}

	w.MouseIn(&desktop.MouseEvent{PointEvent: fyne.PointEvent{Position: fyne.NewPos(400, 225)}})
	w.HandleExtraMouseButton(protocol.MouseButtonBack, true)
	w.HandleExtraMouseButton(protocol.MouseButtonBack, false)
	w.HandleExtraMouseButton(protocol.MouseButtonForward, true)
	w.HandleExtraMouseButton(protocol.MouseButtonForward, false)

	var got []protocol.RemoteInputEvent
	for _, ev := range events {
		if ev.Kind == protocol.InputKindMouseButton {
			got = append(got, ev)
		}
	}
	if len(got) != 4 ||
		got[0].Button != protocol.MouseButtonBack || got[0].Action != protocol.InputActionPress ||
		got[1].Button != protocol.MouseButtonBack || got[1].Action != protocol.InputActionRelease ||
		got[2].Button != protocol.MouseButtonForward || got[2].Action != protocol.InputActionPress ||
		got[3].Button != protocol.MouseButtonForward || got[3].Action != protocol.InputActionRelease {
		t.Fatalf("unexpected Back/Forward button sequence: %+v", got)
	}
}
