package windows

import (
	"image"
	"math"
	"runtime"
	"sync"
	"sync/atomic"
	"time"
	"unsafe"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
	"golang.org/x/image/draw"
	"golang.org/x/sys/windows"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/ui/viewer"
)

const presenterBurstMaxAge = time.Second / 60

type d3dPresentAPI struct {
	open, close, layout, window          *windows.LazyProc
	rendererOpen, rendererClose, present *windows.LazyProc
	picture, colors                      *windows.LazyProc
}

func loadD3DPresenter(capture *winCaptureDLL, ffmpeg *winFFmpegDLL) *d3dPresentAPI {
	if capture == nil || capture.err != nil {
		return nil
	}
	a := &d3dPresentAPI{
		open:          capture.dll.NewProc("la_win_video_open"),
		close:         capture.dll.NewProc("la_win_video_close"),
		layout:        capture.dll.NewProc("la_win_video_layout"),
		window:        capture.dll.NewProc("la_win_video_window"),
		rendererOpen:  capture.dll.NewProc("la_win_video_renderer_open"),
		rendererClose: capture.dll.NewProc("la_win_video_renderer_close"),
		present:       capture.dll.NewProc("la_win_video_renderer_present"),
		picture:       ffmpeg.dll.NewProc("la_ffmpeg_picture_gpu"),
	}
	for _, proc := range []*windows.LazyProc{a.open, a.close, a.layout, a.window, a.rendererOpen, a.rendererClose, a.present, a.picture} {
		if proc.Find() != nil {
			return nil
		}
	}
	if colors := ffmpeg.dll.NewProc("la_ffmpeg_picture_gpu_colors"); colors.Find() == nil {
		a.colors = colors
	}
	return a
}

// A decoded picture may be retained for native presentation while the software
// fallback materializes it on its own worker.
type presentPicture struct {
	frame  *media.DecodedFrame
	refs   atomic.Int32
	queued time.Time
	serial uint64
}

func (p *presentPicture) release() {
	if p.refs.Add(-1) == 0 {
		p.frame.Release()
	}
}

func (p *presentPicture) borrow() *media.DecodedFrame {
	p.refs.Add(1)
	f := p.frame
	return &media.DecodedFrame{
		Width: f.Width, Height: f.Height, Format: f.Format, GPUHandle: f.GPUHandle,
		YPlane: f.YPlane, UVPlane: f.UVPlane, RGBA: f.RGBA, YStride: f.YStride, UVStride: f.UVStride, RGBAStride: f.RGBAStride,
		TimestampMs: f.TimestampMs, Codec: f.Codec, Hardware: f.Hardware, ReleaseFn: p.release,
	}
}

// The HWND and its layout belong to Fyne's message thread. The worker only
// receives the child HWND and owns all the DXGI and D3D11 resources.
type winVideoView struct {
	hwnd          uintptr
	width, height int
	viewportSize  [2]int32
	gpu           bool
	native        bool
}

type winVideoPresenter struct {
	api      *d3dPresentAPI
	fallback media.VideoPresenter
	target   viewer.NativeVideoTarget
	done     chan struct{}
	wake     chan struct{}
	uiQueued atomic.Bool

	mu                            sync.Mutex
	view                          winVideoView
	retired                       []uintptr
	latest, pending               *presentPicture
	serial, inFlight              uint64
	presented, sentFallback       uint64
	failedWindow, displayedWindow uintptr
	numPresented, replaced        uint64
	queueMs                       uint16
	closed                        bool

	// Owned by the Fyne thread.
	window, hwnd, owner   uintptr
	width, height         int
	windowFailed, visible bool
	cursor                toolbarOverlayWindow
	cursorSrc             *image.NRGBA
	cursorW, cursorH      int
	cursorOverlay         *viewer.NativeToolbarOverlay
	toolbar               toolbarOverlayWindow
	toolbarBar            toolbarOverlayWindow
	monitor               toolbarOverlayWindow
}

func newWinVideoPresenter(api *d3dPresentAPI, fallback media.VideoPresenter) *winVideoPresenter {
	p := &winVideoPresenter{api: api, fallback: fallback, done: make(chan struct{}), wake: make(chan struct{}, 1)}
	go p.run()
	return p
}

func (p *winVideoPresenter) BindVideoTarget(target viewer.NativeVideoTarget) {
	p.target = target
	go func() {
		ticker := time.NewTicker(time.Second / 30)
		defer ticker.Stop()
		for {
			select {
			case <-p.done:
				return
			case <-ticker.C:
				p.scheduleLayout()
			}
		}
	}()
}

func (p *winVideoPresenter) ScheduleLayout() { p.scheduleLayout() }

func (p *winVideoPresenter) scheduleLayout() {
	if p.uiQueued.CompareAndSwap(false, true) {
		fyne.Do(func() {
			p.uiQueued.Store(false)
			p.layout()
		})
	}
}

func (p *winVideoPresenter) wakeRenderer() {
	select {
	case p.wake <- struct{}{}:
	default:
	}
}

func (p *winVideoPresenter) Present(frame *media.DecodedFrame) {
	if frame == nil {
		return
	}
	p.mu.Lock()
	if p.closed {
		p.mu.Unlock()
		frame.Release()
		return
	}
	previous := p.latest
	layoutChanged := previous == nil || frame.Width != previous.frame.Width ||
		frame.Height != previous.frame.Height || nativePicture(frame) != nativePicture(previous.frame)
	var dropped *presentPicture
	if layoutChanged && p.pending != nil {
		dropped, p.pending = p.pending, nil
		p.replaced++
	}
	if previous != nil && previous.serial != p.inFlight && previous.serial != p.presented &&
		previous.serial != p.sentFallback {
		if !layoutChanged && p.view.native && p.view.hwnd != p.failedWindow &&
			bufferPresenterBurst(previous.frame) && bufferPresenterBurst(frame) {
			// Keep one extra picture for short UHD AVC decode bursts. Replace
			// it when the worker falls further behind instead of growing a FIFO.
			if p.pending != nil {
				dropped = p.pending
				p.replaced++
			}
			p.pending, previous = previous, nil
		} else {
			p.replaced++
		}
	}
	p.serial++
	p.latest = &presentPicture{frame: frame, serial: p.serial, queued: time.Now()}
	p.latest.refs.Store(1)
	p.mu.Unlock()

	if previous != nil {
		previous.release()
	}
	if dropped != nil {
		dropped.release()
	}
	if layoutChanged {
		p.scheduleLayout()
	}
	p.wakeRenderer()
}

func nativePicture(frame *media.DecodedFrame) bool {
	return frame.Hardware && frame.GPUHandle != 0
}

func bufferPresenterBurst(frame *media.DecodedFrame) bool {
	return frame.Codec == protocol.VideoCodecH264 && nativePicture(frame) && frame.Width*frame.Height >= 3840*2160
}

func (p *winVideoPresenter) layout() {
	p.mu.Lock()
	if p.closed || p.latest == nil {
		p.mu.Unlock()
		return
	}
	frame := p.latest.frame
	width, height, gpu := frame.Width, frame.Height, nativePicture(frame)
	failed, displayed := p.failedWindow, p.displayedWindow
	p.mu.Unlock()

	if width != p.width || height != p.height {
		p.width, p.height = width, height
		p.target.FrameReady(width, height)
	}
	window, area := p.target.Area()
	var retired []uintptr
	var owner uintptr
	if native, ok := window.(driver.NativeWindow); ok {
		native.RunNative(func(ctx any) {
			if wc, ok := ctx.(driver.WindowsWindowContext); ok {
				owner = wc.HWND
			}
		})
	}
	if owner != p.owner {
		if handle := p.detachWindow(); handle != 0 {
			retired = append(retired, handle)
		}
		p.owner, p.windowFailed = owner, false
	}

	viewport := nativeVideoRect(area.Viewport)
	native := owner != 0 && gpu && !area.UseSoftware && viewport[2] > 0 && viewport[3] > 0 &&
		!p.windowFailed && (p.hwnd == 0 || p.hwnd != failed)
	if native && p.window == 0 {
		p.window, _, _ = p.api.open.Call(owner)
		if p.window != 0 {
			p.hwnd, _, _ = p.api.window.Call(p.window)
		}
		p.windowFailed = p.hwnd == 0
		native = !p.windowFailed
	}
	var cursorFrame *viewer.NativeToolbarOverlay
	if native && area.Cursor.Pixels != nil {
		cursorFrame = p.cursorOverlayFrame(area.Viewport, area.Cursor)
		if cursorFrame != nil && !p.cursor.show(owner, cursorFrame) {
			native = false
		}
	}
	var monitorVisible bool
	if native && p.target.Monitor != nil {
		frame := p.target.Monitor()
		monitorVisible = p.monitor.show(owner, frame) && frame != nil
	}
	var toolbarBarVisible bool
	if native && p.target.ToolbarBar != nil {
		frame := p.target.ToolbarBar()
		toolbarBarVisible = p.toolbarBar.show(owner, frame) && frame != nil
	}
	if native && p.target.Toolbar != nil {
		native = p.toolbar.show(owner, p.target.Toolbar())
	}
	if p.window != 0 {
		var show uintptr
		if native {
			show = 2 // Show the child before its first DXGI Present.
		}
		var cutouts [3][4]int32
		for i, cutout := range area.Cutouts {
			// Overlays already painted in layered windows keep the decoded
			// video surface intact beneath them with no unpainted cutout flash.
			if (toolbarBarVisible && i < 2) || (monitorVisible && i == 2) {
				continue
			}
			cutouts[i] = nativeVideoRect(cutout)
		}
		rc, _, _ := p.api.layout.Call(p.window, uintptr(unsafe.Pointer(&viewport)), uintptr(unsafe.Pointer(&cutouts[0][0])), show)
		if int32(rc) < 0 {
			retired = append(retired, p.detachWindow())
			p.windowFailed, native = true, false
		}
	}
	if !native || cursorFrame == nil {
		p.cursor.show(owner, nil)
	}
	if !native {
		p.toolbar.show(owner, nil)
	}
	if !native || !toolbarBarVisible {
		p.toolbarBar.show(owner, nil)
	}
	if !native || !monitorVisible {
		p.monitor.show(owner, nil)
	}
	visible := native && displayed == p.hwnd
	if visible != p.visible {
		p.visible = visible
		p.target.UseNative(visible)
	}

	view := winVideoView{hwnd: p.hwnd, width: width, height: height, gpu: gpu, native: native}
	if native {
		view.viewportSize = [2]int32{viewport[2], viewport[3]}
	}
	p.mu.Lock()
	changed := p.view != view
	p.view = view
	p.retired = append(p.retired, retired...)
	p.mu.Unlock()
	if changed || len(retired) != 0 {
		p.wakeRenderer()
	}
}

// Hide the old child immediately. Destroy it on the UI thread once the worker
// has unbound its swap chain, without making the UI wait for DXGI.
func (p *winVideoPresenter) detachWindow() uintptr {
	p.cursor.close()
	p.cursorSrc, p.cursorW, p.cursorH, p.cursorOverlay = nil, 0, 0, nil
	p.toolbar.close()
	p.toolbarBar.close()
	p.monitor.close()
	if p.hwnd != 0 {
		toolbarShowWindow.Call(p.hwnd, 0) // SW_HIDE
	}
	window := p.window
	p.window, p.hwnd = 0, 0
	return window
}

func (p *winVideoPresenter) cursorOverlayFrame(viewport viewer.NativeVideoRect, cur viewer.NativeCursorOverlay) *viewer.NativeToolbarOverlay {
	if cur.Pixels == nil || cur.Size.Width <= 0 || cur.Size.Height <= 0 {
		return nil
	}
	w := max(1, int(math.Round(float64(cur.Size.Width))))
	h := max(1, int(math.Round(float64(cur.Size.Height))))
	pos := viewport.Position.Add(cur.Position)
	sz := fyne.NewSize(float32(w), float32(h))
	if p.cursorOverlay != nil && p.cursorSrc == cur.Pixels && p.cursorW == w && p.cursorH == h {
		p.cursorOverlay.Position = pos
		p.cursorOverlay.Size = sz
		return p.cursorOverlay
	}
	src := cur.Pixels
	pixels := src
	if src.Bounds().Dx() != w || src.Bounds().Dy() != h {
		scaled := image.NewNRGBA(image.Rect(0, 0, w, h))
		draw.BiLinear.Scale(scaled, scaled.Bounds(), src, src.Bounds(), draw.Src, nil)
		pixels = scaled
	}
	p.cursorSrc, p.cursorW, p.cursorH = src, w, h
	p.cursorOverlay = &viewer.NativeToolbarOverlay{
		NativeVideoRect: viewer.NativeVideoRect{Position: pos, Size: sz},
		Pixels:          pixels,
	}
	return p.cursorOverlay
}

func (p *winVideoPresenter) closeWindows() {
	p.mu.Lock()
	retired := p.retired
	p.retired = nil
	p.mu.Unlock()
	for _, window := range retired {
		p.api.close.Call(window)
	}
	if window := p.detachWindow(); window != 0 {
		p.api.close.Call(window)
	}
}

func (p *winVideoPresenter) run() {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	defer p.fallback.Close()
	// DXGI can wait on the message thread, so even Close never waits here from Fyne.
	defer func() { fyne.Do(p.closeWindows) }()

	var renderer, rendererWindow uintptr
	var lastView winVideoView
	var lastSerial uint64
	defer func() {
		if renderer != 0 {
			p.api.rendererClose.Call(renderer)
		}
	}()

	timer := time.NewTimer(time.Hour)
	timer.Stop()
	defer timer.Stop()
	var retry <-chan time.Time
	for {
		select {
		case <-p.done:
			return
		case <-p.wake:
		case <-retry:
		}
		timer.Stop()
		retry = nil

		p.mu.Lock()
		if p.closed {
			p.mu.Unlock()
			return
		}
		view := p.view
		retired := p.retired
		p.retired = nil
		if view.hwnd == p.failedWindow {
			view.native = false
		}
		picture := p.latest
		pending := p.pending
		p.pending = nil
		if pending != nil {
			if view.native && time.Since(pending.queued) <= presenterBurstMaxAge {
				picture = pending
			} else {
				p.replaced++
			}
		}
		if picture == nil || picture.frame.Width != view.width || picture.frame.Height != view.height ||
			nativePicture(picture.frame) != view.gpu ||
			(view == lastView && picture.serial == lastSerial) {
			picture = nil
		} else {
			picture.refs.Add(1)
			p.inFlight = picture.serial
		}
		p.mu.Unlock()
		if pending != nil {
			pending.release()
		}

		if renderer != 0 && view.hwnd != rendererWindow {
			p.api.rendererClose.Call(renderer)
			renderer = 0
		}
		if len(retired) != 0 {
			fyne.Do(func() {
				for _, window := range retired {
					p.api.close.Call(window)
				}
			})
		}
		if picture == nil {
			continue
		}
		if view.native && renderer == 0 {
			renderer, _, _ = p.api.rendererOpen.Call(view.hwnd)
			rendererWindow = view.hwnd
		}
		status := p.render(renderer, view.native, picture)
		lastView = view
		if status > 0 || !view.native {
			lastSerial = picture.serial
		} else {
			lastSerial = 0
		}
		firstOrFailed := p.recordPresentation(picture, view, status)
		picture.release()

		if firstOrFailed {
			p.scheduleLayout()
		}
		if picture == pending {
			p.wakeRenderer()
		}
		if view.native && status < 0 {
			if renderer != 0 {
				p.api.rendererClose.Call(renderer)
				renderer = 0
			}
			p.wakeRenderer() // Retry this picture through the pixel fallback.
		} else if view.native && status == 0 {
			timer.Reset(8 * time.Millisecond)
			retry = timer.C
		}
	}
}

func (p *winVideoPresenter) render(renderer uintptr, native bool, picture *presentPicture) int32 {
	if !native {
		p.fallback.Present(picture.borrow())
		return 0
	}
	if renderer == 0 || !nativePicture(picture.frame) {
		return -1
	}
	f := picture.frame
	var device, context, texture uintptr
	var slice uint32
	rc, _, _ := p.api.picture.Call(f.GPUHandle, uintptr(unsafe.Pointer(&device)), uintptr(unsafe.Pointer(&context)),
		uintptr(unsafe.Pointer(&texture)), uintptr(unsafe.Pointer(&slice)))
	if int32(rc) != 0 {
		return -1
	}
	var colors uintptr
	if p.api.colors != nil {
		colors, _, _ = p.api.colors.Call(f.GPUHandle)
		if int32(colors) < 0 {
			return -1
		}
	}
	rc, _, _ = p.api.present.Call(renderer, device, texture, uintptr(slice), uintptr(f.Width), uintptr(f.Height), colors,
		uintptr(picture.serial))
	return int32(rc)
}

func (p *winVideoPresenter) recordPresentation(picture *presentPicture, view winVideoView, status int32) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.inFlight = 0
	if !view.native {
		p.sentFallback = picture.serial
		return false
	}
	if status > 0 {
		if p.presented != picture.serial {
			p.presented = picture.serial
			p.numPresented++
			p.queueMs = uint16(min(65535, time.Since(picture.queued).Milliseconds()))
		}
		if view.hwnd == p.view.hwnd && p.displayedWindow != view.hwnd {
			p.displayedWindow = view.hwnd
			return true
		}
	} else if p.latest != picture && picture.serial != p.presented && picture.serial != p.sentFallback {
		p.replaced++
	}
	if status < 0 && view == p.view {
		p.failedWindow = view.hwnd
		return true
	}
	return false
}

func nativeVideoRect(box viewer.NativeVideoRect) [4]int32 {
	x, y := math.Round(float64(box.Position.X)), math.Round(float64(box.Position.Y))
	right, bottom := math.Round(float64(box.Position.X+box.Size.Width)), math.Round(float64(box.Position.Y+box.Size.Height))
	return [4]int32{int32(x), int32(y), int32(right - x), int32(bottom - y)}
}

func (p *winVideoPresenter) Stats() media.PresenterStats {
	stats := p.fallback.Stats()
	p.mu.Lock()
	defer p.mu.Unlock()
	stats.PresentedFrames += p.numPresented
	stats.StaleFramesReplaced += p.replaced
	if p.view.native && p.view.hwnd == p.displayedWindow && p.view.hwnd != p.failedWindow {
		stats.DisplayQueueMs = p.queueMs
	}
	return stats
}

func (p *winVideoPresenter) Close() {
	p.mu.Lock()
	if p.closed {
		p.mu.Unlock()
		return
	}
	p.closed = true
	close(p.done)
	latest := p.latest
	pending := p.pending
	p.latest = nil
	p.pending = nil
	p.mu.Unlock()
	if latest != nil {
		latest.release()
	}
	if pending != nil {
		pending.release()
	}
}
