package linux

/*
#include "linux_dl.h"
*/
import "C"

import (
	"math"
	"runtime"
	"sync"
	"sync/atomic"
	"time"
	"unsafe"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/ui/viewer"
)

type linuxVideoView struct {
	parent           uintptr
	wayland          unsafe.Pointer
	x, y, w, h       int
	scale            int
	cutouts          [3][4]C.int32_t
	toolbar          *viewer.NativeToolbarOverlay
	toolbarBar       *viewer.NativeToolbarOverlay
	monitor          *viewer.NativeToolbarOverlay
	cursor           viewer.NativeCursorOverlay
	requiresSoftware bool
}

type linuxVideoPresenter struct {
	fallback media.VideoPresenter
	target   viewer.NativeVideoTarget
	wake     chan struct{}
	done     chan struct{}
	stopped  chan struct{}
	uiQueued atomic.Bool

	mu          sync.Mutex
	closed      bool
	pending     *media.DecodedFrame
	queuedAt    time.Time
	width       int
	height      int
	viewWidth   int
	viewHeight  int
	view        linuxVideoView
	shownWidth  int // Fyne thread only
	shownHeight int
	shownNative bool

	nativeVisible atomic.Bool
	presented     atomic.Uint64
	replaced      atomic.Uint64
	queueMs       atomic.Uint32
	fpsTenths     atomic.Uint32
}

func newLinuxVideoPresenter(fallback media.VideoPresenter) *linuxVideoPresenter {
	p := &linuxVideoPresenter{
		fallback: fallback,
		wake:     make(chan struct{}, 1),
		done:     make(chan struct{}),
		stopped:  make(chan struct{}),
	}
	go p.run()
	return p
}

func (p *linuxVideoPresenter) BindVideoTarget(target viewer.NativeVideoTarget) {
	p.target = target
	go func() {
		// Resize and overlay changes also need to redraw a static desktop.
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

func (p *linuxVideoPresenter) Present(frame *media.DecodedFrame) {
	if frame == nil {
		return
	}
	p.mu.Lock()
	if p.closed {
		p.mu.Unlock()
		frame.Release()
		return
	}
	replaced := p.pending
	if replaced != nil {
		p.replaced.Add(1)
	}
	geometryChanged := p.width != frame.Width || p.height != frame.Height
	p.width, p.height = frame.Width, frame.Height
	p.pending, p.queuedAt = frame, time.Now()
	p.mu.Unlock()
	replaced.Release()
	if geometryChanged {
		p.scheduleLayout()
	} else {
		p.wakeRenderer()
	}
}

func (p *linuxVideoPresenter) wakeRenderer() {
	select {
	case p.wake <- struct{}{}:
	default:
	}
}

func (p *linuxVideoPresenter) scheduleLayout() {
	if p.uiQueued.CompareAndSwap(false, true) {
		fyne.Do(func() {
			p.uiQueued.Store(false)
			p.layout()
		})
	}
}

func (p *linuxVideoPresenter) layout() {
	p.mu.Lock()
	width, height, closed := p.width, p.height, p.closed
	p.mu.Unlock()
	if closed || width == 0 || height == 0 {
		return
	}
	if p.shownWidth != width || p.shownHeight != height {
		p.shownWidth, p.shownHeight = width, height
		p.target.FrameReady(width, height)
	}
	window, area := p.target.Area()
	view := linuxVideoView{
		scale:            1,
		cursor:           area.Cursor,
		requiresSoftware: area.UseSoftware || (area.Cursor.Pixels != nil && C.la_lnx_has_native_cursor() == 0),
	}
	if native, ok := window.(driver.NativeWindow); ok {
		native.RunNative(func(context any) {
			switch context := context.(type) {
			case driver.WaylandWindowContext:
				view.parent = context.WaylandSurface
				if view.parent == 0 {
					return
				}
				view.wayland = waylandDisplay()
				if view.wayland == nil {
					view.parent = 0
					return
				}
				canvas := window.Canvas()
				if x, _ := canvas.PixelCoordinateForPosition(fyne.NewPos(128, 0)); canvas.Scale() > 0 {
					view.scale = max(1, int(math.Round(float64(x)/(128*float64(canvas.Scale())))))
				}
			case driver.X11WindowContext:
				view.parent = context.WindowHandle
			}
		})
	}
	box := area.Viewport
	if view.parent != 0 && !view.requiresSoftware {
		if p.target.Toolbar != nil {
			view.toolbar = p.target.Toolbar()
		}
		if p.target.ToolbarBar != nil && C.la_lnx_has_present_toolbar_bar() != 0 {
			view.toolbarBar = p.target.ToolbarBar()
		}
		if p.target.Monitor != nil && C.la_lnx_has_present_monitor() != 0 {
			view.monitor = p.target.Monitor()
		}
	}
	view.x, view.y = int(math.Round(float64(box.Position.X))), int(math.Round(float64(box.Position.Y)))
	// Round edges together so a fitted viewport cannot gain a pixel at the
	// far edge when the near edge or the canvas scale is fractional.
	view.w = int(math.Round(float64(box.Position.X+box.Size.Width))) - view.x
	view.h = int(math.Round(float64(box.Position.Y+box.Size.Height))) - view.y
	for i, r := range area.Cutouts {
		// Overlays composited with alpha in EGL keep the decoded video surface
		// intact beneath them without opaque cutouts.
		if (view.toolbarBar != nil && i < 2) || (view.monitor != nil && i == 2) {
			continue
		}
		left := max(0, int(math.Floor(float64(r.Position.X))))
		top := max(0, int(math.Floor(float64(r.Position.Y))))
		right := min(view.w, int(math.Ceil(float64(r.Position.X+r.Size.Width))))
		bottom := min(view.h, int(math.Ceil(float64(r.Position.Y+r.Size.Height))))
		if r.Size.Width > 0 && r.Size.Height > 0 && left < right && top < bottom {
			view.cutouts[i] = [4]C.int32_t{C.int32_t(left), C.int32_t(top), C.int32_t(right - left), C.int32_t(bottom - top)}
		}
	}
	if visible := p.nativeVisible.Load(); p.shownNative != visible {
		p.shownNative = visible
		p.target.UseNative(visible)
	}

	p.mu.Lock()
	if p.closed || p.width != width || p.height != height {
		p.mu.Unlock()
		return
	}
	changed := p.view != view || p.viewWidth != width || p.viewHeight != height
	p.view, p.viewWidth, p.viewHeight = view, width, height
	p.mu.Unlock()
	if changed {
		p.wakeRenderer()
	}
}

func (p *linuxVideoPresenter) run() {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	defer close(p.stopped)
	defer p.fallback.Close()

	var handle unsafe.Pointer
	var parent uintptr
	var latest *media.DecodedFrame
	var queuedAt time.Time
	var shown, sentFallback, directFailed bool
	var lastView linuxVideoView
	var toolbar *viewer.NativeToolbarOverlay
	var toolbarBar *viewer.NativeToolbarOverlay
	var monitor *viewer.NativeToolbarOverlay
	var cursor viewer.NativeCursorOverlay
	var toolbarX, toolbarY int
	var toolbarBarX, toolbarBarY int
	var monitorX, monitorY int
	var fpsStart time.Time
	var fpsFrames int
	defer func() {
		if handle != nil {
			C.la_lnx_present_close(handle)
		}
		latest.Release()
		p.mu.Lock()
		pending := p.pending
		p.pending = nil
		p.mu.Unlock()
		pending.Release()
	}()

	for {
		select {
		case <-p.done:
			return
		case <-p.wake:
		}
		p.mu.Lock()
		if p.closed {
			p.mu.Unlock()
			return
		}
		if p.viewWidth == 0 || p.width != p.viewWidth || p.height != p.viewHeight {
			p.mu.Unlock()
			continue
		}
		view := p.view
		var retired *media.DecodedFrame
		if p.pending != nil {
			retired = latest
			latest, queuedAt = p.pending, p.queuedAt
			p.pending = nil
			shown, sentFallback, directFailed = false, false, false
		}
		p.mu.Unlock()
		retired.Release()
		if latest == nil {
			continue
		}
		if parent != view.parent {
			if handle != nil {
				C.la_lnx_present_close(handle)
				handle = nil
			}
			parent = 0
			toolbar = nil
			toolbarBar = nil
			monitor = nil
			cursor = viewer.NativeCursorOverlay{}
		}
		canDraw := latest.GPUHandle != 0 && view.parent != 0 && view.w > 0 && view.h > 0 && !view.requiresSoftware
		if canDraw && parent == 0 {
			parent = view.parent
			handle = C.la_lnx_present_open(C.uintptr_t(parent), view.wayland, C.int(view.w), C.int(view.h), C.int(view.scale))
		}
		visible := canDraw && handle != nil && !directFailed
		if visible && (!shown || lastView != view || !p.nativeVisible.Load()) {
			if toolbar != view.toolbar || (toolbar != nil && (toolbarX != view.x || toolbarY != view.y)) {
				visible = updateLinuxOverlay(handle, view.toolbar, view.x, view.y, func(h unsafe.Pointer, x, y, w, ht C.int, px *C.uint8_t, sw, sh C.int) C.int {
					return C.la_lnx_present_toolbar(h, x, y, w, ht, px, sw, sh)
				})
				if visible {
					toolbar, toolbarX, toolbarY = view.toolbar, view.x, view.y
				}
			}
			if visible && (toolbarBar != view.toolbarBar || (toolbarBar != nil && (toolbarBarX != view.x || toolbarBarY != view.y))) {
				if C.la_lnx_has_present_toolbar_bar() != 0 {
					visible = updateLinuxOverlay(handle, view.toolbarBar, view.x, view.y, func(h unsafe.Pointer, x, y, w, ht C.int, px *C.uint8_t, sw, sh C.int) C.int {
						return C.la_lnx_present_toolbar_bar(h, x, y, w, ht, px, sw, sh)
					})
					if visible {
						toolbarBar, toolbarBarX, toolbarBarY = view.toolbarBar, view.x, view.y
					}
				}
			}
			if visible && (monitor != view.monitor || (monitor != nil && (monitorX != view.x || monitorY != view.y))) {
				if C.la_lnx_has_present_monitor() != 0 {
					visible = updateLinuxOverlay(handle, view.monitor, view.x, view.y, func(h unsafe.Pointer, x, y, w, ht C.int, px *C.uint8_t, sw, sh C.int) C.int {
						return C.la_lnx_present_monitor(h, x, y, w, ht, px, sw, sh)
					})
					if visible {
						monitor, monitorX, monitorY = view.monitor, view.x, view.y
					}
				}
			}
			if visible && cursor != view.cursor {
				visible = updateLinuxCursor(handle, view.cursor, cursor.Pixels != view.cursor.Pixels)
				if visible {
					cursor = view.cursor
				}
			}
			if visible {
				visible = C.la_lnx_present_frame(handle, C.uintptr_t(latest.GPUHandle), C.int(view.x), C.int(view.y),
					C.int(view.w), C.int(view.h), C.int(view.scale), &view.cutouts[0][0]) != 0
			}
			directFailed = !visible
			if visible && !shown {
				now := time.Now()
				p.presented.Add(1)
				p.queueMs.Store(uint32(min(65535, now.Sub(queuedAt).Milliseconds())))
				if fpsStart.IsZero() {
					fpsStart = now
				}
				fpsFrames++
				if elapsed := now.Sub(fpsStart); elapsed >= 500*time.Millisecond {
					p.fpsTenths.Store(uint32(min(65535, math.Round(float64(fpsFrames)*10/elapsed.Seconds()))))
					fpsStart, fpsFrames = now, 0
				}
				shown = true
			}
		}
		if !visible {
			if handle != nil {
				C.la_lnx_present_hide(handle)
			}
			if !sentFallback {
				sentFallback = true
				if latest.GPUHandle == 0 {
					p.fallback.Present(latest)
					latest = nil
				} else if frame := materializeLinuxVideo(latest); frame != nil {
					p.fallback.Present(frame)
				}
			}
		}
		lastView = view
		if p.nativeVisible.Swap(visible) != visible {
			if !visible {
				fpsStart, fpsFrames = time.Time{}, 0
				p.fpsTenths.Store(0)
			}
			p.scheduleLayout()
		}
	}
}

func updateLinuxOverlay(
	handle unsafe.Pointer,
	overlay *viewer.NativeToolbarOverlay,
	viewX, viewY int,
	apply func(unsafe.Pointer, C.int, C.int, C.int, C.int, *C.uint8_t, C.int, C.int) C.int,
) bool {
	if overlay == nil {
		return apply(handle, 0, 0, 0, 0, nil, 0, 0) != 0
	}
	bounds := overlay.Pixels.Bounds()
	if bounds.Empty() || overlay.Pixels.Stride != bounds.Dx()*4 {
		return false
	}
	return apply(handle,
		C.int(math.Round(float64(overlay.Position.X)))-C.int(viewX),
		C.int(math.Round(float64(overlay.Position.Y)))-C.int(viewY),
		C.int(math.Round(float64(overlay.Size.Width))), C.int(math.Round(float64(overlay.Size.Height))),
		(*C.uint8_t)(unsafe.Pointer(unsafe.SliceData(overlay.Pixels.Pix))), C.int(bounds.Dx()), C.int(bounds.Dy())) != 0
}

func updateLinuxCursor(handle unsafe.Pointer, cursor viewer.NativeCursorOverlay, changedImage bool) bool {
	if cursor.Pixels == nil || cursor.Size.Width <= 0 || cursor.Size.Height <= 0 {
		return C.la_lnx_present_cursor(handle, 0, 0, 0, 0, nil, 0, 0) != 0
	}
	var pixels *C.uint8_t
	bounds := cursor.Pixels.Bounds()
	if bounds.Empty() || cursor.Pixels.Stride != bounds.Dx()*4 {
		return false
	}
	if changedImage {
		pixels = (*C.uint8_t)(unsafe.Pointer(unsafe.SliceData(cursor.Pixels.Pix)))
	}
	return C.la_lnx_present_cursor(handle,
		C.int(math.Round(float64(cursor.Position.X))), C.int(math.Round(float64(cursor.Position.Y))),
		C.int(max(1, math.Round(float64(cursor.Size.Width)))), C.int(max(1, math.Round(float64(cursor.Size.Height)))),
		pixels, C.int(bounds.Dx()), C.int(bounds.Dy())) != 0
}

func materializeLinuxVideo(frame *media.DecodedFrame) *media.DecodedFrame {
	pixels := make([]byte, frame.Width*frame.Height*4)
	if !(&linuxGPUInterop{}).MaterializeGPUSurfaceRGBA(frame.GPUHandle, frame.Width, frame.Height, pixels, frame.Width*4) {
		return nil
	}
	return &media.DecodedFrame{
		Width: frame.Width, Height: frame.Height, Format: media.FormatRGBA,
		RGBA: pixels, RGBAStride: frame.Width * 4, TimestampMs: frame.TimestampMs,
		Codec: frame.Codec, Hardware: frame.Hardware,
	}
}

func (p *linuxVideoPresenter) Stats() media.PresenterStats {
	stats := p.fallback.Stats()
	stats.PresentedFrames += p.presented.Load()
	stats.StaleFramesReplaced += p.replaced.Load()
	if p.nativeVisible.Load() {
		stats.DisplayQueueMs = uint16(p.queueMs.Load())
		stats.DisplayedFPSTenths = uint16(p.fpsTenths.Load())
	}
	return stats
}

func (p *linuxVideoPresenter) Close() {
	p.mu.Lock()
	if !p.closed {
		p.closed = true
		close(p.done)
	}
	p.mu.Unlock()
	<-p.stopped
}
