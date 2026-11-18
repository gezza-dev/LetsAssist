package windows

import (
	"math"
	"sync"
	"sync/atomic"
	"time"
	"unsafe"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
	"golang.org/x/sys/windows"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/ui/viewer"
)

type d3dPresentAPI struct {
	open, close, layout, present *windows.LazyProc
	picture, colors, layoutV2    *windows.LazyProc
}

func loadD3DPresenter(capture *winCaptureDLL, ffmpeg *winFFmpegDLL) *d3dPresentAPI {
	if capture == nil || capture.err != nil {
		return nil
	}
	a := &d3dPresentAPI{
		open:    capture.dll.NewProc("la_win_video_open"),
		close:   capture.dll.NewProc("la_win_video_close"),
		layout:  capture.dll.NewProc("la_win_video_layout"),
		present: capture.dll.NewProc("la_win_video_present"),
		picture: ffmpeg.dll.NewProc("la_ffmpeg_picture_gpu"),
	}
	for _, proc := range []*windows.LazyProc{a.open, a.close, a.layout, a.present, a.picture} {
		if proc.Find() != nil {
			return nil
		}
	}
	if colors := ffmpeg.dll.NewProc("la_ffmpeg_picture_gpu_colors"); colors.Find() == nil {
		a.colors = colors
	}
	if layout := capture.dll.NewProc("la_win_video_layout_v2"); layout.Find() == nil {
		a.layoutV2 = layout
	}
	return a
}

// A decoded picture may be retained for native presentation while the software
// fallback materializes it on its own worker.
type presentPicture struct {
	frame  *media.DecodedFrame
	refs   atomic.Int32
	queued time.Time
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

type winVideoPresenter struct {
	api      *d3dPresentAPI
	fallback media.VideoPresenter
	target   viewer.NativeVideoTarget
	done     chan struct{}
	uiQueued atomic.Bool

	mu                           sync.Mutex
	hwndPresenter                uintptr
	latest                       *presentPicture
	displayed, sentFallback      *presentPicture
	closed, unavailable, visible bool
	numPresented, replaced       uint64
	queueMs                      uint16
	width, height                int // Fyne thread only.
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
				p.schedule()
			}
		}
	}()
}

func (p *winVideoPresenter) schedule() {
	if p.uiQueued.CompareAndSwap(false, true) {
		fyne.Do(func() {
			p.uiQueued.Store(false)
			p.render()
		})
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
	if p.latest != nil {
		if p.latest != p.displayed && p.latest != p.sentFallback {
			p.replaced++
		}
		p.latest.release()
	}
	p.latest = &presentPicture{frame: frame, queued: time.Now()}
	p.latest.refs.Store(1)
	p.mu.Unlock()
	p.schedule()
}

func (p *winVideoPresenter) render() {
	p.mu.Lock()
	if p.closed || p.latest == nil {
		p.mu.Unlock()
		return
	}
	width, height := p.latest.frame.Width, p.latest.frame.Height
	p.mu.Unlock()
	if width != p.width || height != p.height {
		p.width, p.height = width, height
		p.target.FrameReady(width, height)
	}
	window, area := p.target.Area()
	if window == nil {
		return
	}

	p.mu.Lock()
	defer p.mu.Unlock()
	if p.closed || p.latest == nil || width != p.latest.frame.Width || height != p.latest.frame.Height {
		return
	}
	softwareRequired := area.UseSoftware || (p.api.layoutV2 == nil && !area.ToolbarMenu[0].Size.IsZero())
	if p.hwndPresenter == 0 && !p.unavailable && !softwareRequired && p.latest.frame.Hardware {
		if native, ok := window.(driver.NativeWindow); ok {
			native.RunNative(func(ctx any) {
				if wc, ok := ctx.(driver.WindowsWindowContext); ok && wc.HWND != 0 {
					p.hwndPresenter, _, _ = p.api.open.Call(wc.HWND)
				}
			})
		}
		p.unavailable = p.hwndPresenter == 0
	}
	software := p.hwndPresenter == 0 || p.unavailable || softwareRequired || !p.latest.frame.Hardware
	if p.hwndPresenter != 0 {
		show := uintptr(1)
		if software {
			show = 0
		}
		viewport := nativeVideoRect(area.Viewport)
		rc := p.layout(area, &viewport, show)
		if int32(rc) < 0 {
			p.api.close.Call(p.hwndPresenter)
			p.hwndPresenter, p.unavailable, software = 0, true, true
		} else if !software && p.latest != p.displayed {
			var device, context, texture uintptr
			var slice uint32
			rc, _, _ = p.api.picture.Call(p.latest.frame.GPUHandle, uintptr(unsafe.Pointer(&device)), uintptr(unsafe.Pointer(&context)), uintptr(unsafe.Pointer(&texture)), uintptr(unsafe.Pointer(&slice)))
			if int32(rc) == 0 {
				var colors uintptr
				if p.api.colors != nil {
					colors, _, _ = p.api.colors.Call(p.latest.frame.GPUHandle)
				}
				if int32(colors) >= 0 {
					rc, _, _ = p.api.present.Call(p.hwndPresenter, device, texture, uintptr(slice), uintptr(width), uintptr(height), colors)
				} else {
					rc = ^uintptr(0)
				}
			}
			switch int32(rc) {
			case 1:
				p.displayed = p.latest
				p.numPresented++
				p.queueMs = uint16(min(65535, time.Since(p.latest.queued).Milliseconds()))
			case 0: // Busy swap chain. Retain the latest frame for the next layout tick.
			default:
				p.api.close.Call(p.hwndPresenter)
				p.hwndPresenter, p.unavailable, software = 0, true, true
			}
		}
	}
	visible := !software && p.displayed != nil
	if visible != p.visible {
		p.visible = visible
		p.target.UseNative(visible)
	}
	if software && p.sentFallback != p.latest {
		p.sentFallback = p.latest
		p.fallback.Present(p.latest.borrow())
	}
}

func (p *winVideoPresenter) layout(area viewer.NativeVideoArea, viewport *[4]int32, show uintptr) uintptr {
	if p.api.layoutV2 != nil {
		var cutouts [5][5]int32
		for i, cutout := range area.Cutouts {
			box := nativeVideoRect(cutout)
			copy(cutouts[i][:], box[:])
		}
		for i, menu := range area.ToolbarMenu {
			box := nativeVideoRect(menu.NativeVideoRect)
			cutout := &cutouts[len(area.Cutouts)+i]
			copy(cutout[:], box[:])
			cutout[4] = int32(math.Round(float64(menu.Radius)))
		}
		rc, _, _ := p.api.layoutV2.Call(p.hwndPresenter, uintptr(unsafe.Pointer(viewport)), uintptr(unsafe.Pointer(&cutouts[0][0])), show)
		return rc
	}
	var cutouts [3][4]int32
	for i, cutout := range area.Cutouts {
		cutouts[i] = nativeVideoRect(cutout)
	}
	rc, _, _ := p.api.layout.Call(p.hwndPresenter, uintptr(unsafe.Pointer(viewport)), uintptr(unsafe.Pointer(&cutouts[0][0])), show)
	return rc
}

func nativeVideoRect(box viewer.NativeVideoRect) [4]int32 {
	x, y := math.Round(float64(box.Position.X)), math.Round(float64(box.Position.Y))
	right, bottom := math.Round(float64(box.Position.X+box.Size.Width)), math.Round(float64(box.Position.Y+box.Size.Height))
	return [4]int32{int32(x), int32(y), int32(right - x), int32(bottom - y)}
}

func (p *winVideoPresenter) Stats() media.PresenterStats {
	p.mu.Lock()
	defer p.mu.Unlock()
	stats := p.fallback.Stats()
	stats.PresentedFrames += p.numPresented
	stats.StaleFramesReplaced += p.replaced
	if p.visible {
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
	if p.latest != nil {
		p.latest.release()
		p.latest = nil
	}
	handle := p.hwndPresenter
	p.hwndPresenter = 0
	p.mu.Unlock()
	if handle != 0 {
		fyne.Do(func() { p.api.close.Call(handle) })
	}
	p.fallback.Close()
}
