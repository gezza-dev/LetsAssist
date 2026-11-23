//go:build darwin && cgo

package darwin

/*
#include "darwin_bridge.h"

void *la_go_gpu_create(uintptr_t window);
void la_go_gpu_destroy(void *handle);
void la_go_gpu_layout(void *handle, double x, double y, double w, double h,
                      int show, const double *cutouts, int updateMask);
void *la_go_gpu_toolbar_create(void *handle);
int la_go_gpu_toolbar_update(void *handle, double x, double y, double w, double h,
                             const uint8_t *rgba, int width, int height, int stride);
void la_go_gpu_toolbar_destroy(void *handle);
*/
import "C"

import (
	"sync"
	"sync/atomic"
	"time"
	"unsafe"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/ui/viewer"
)

type metalVideoPresenter struct {
	fallback media.VideoPresenter
	target   viewer.NativeVideoTarget
	done     chan struct{}
	uiQueued atomic.Bool

	mu              sync.Mutex
	latest          *media.DecodedFrame
	serial          uint64
	metalSerial     uint64
	softwareSerial  uint64
	startupReplaced uint64
	handle          unsafe.Pointer
	closed          bool
	unavailable     bool
	software        bool
	area            viewer.NativeVideoArea
	finalMetalStats C.LAGpuVideoStats
	nativeVisible   bool
	width, height   int // Last geometry delivered on the UI thread.
	toolbarView     unsafe.Pointer
	toolbarFrame    *viewer.NativeToolbarOverlay
}

func newMetalVideoPresenter(fallback media.VideoPresenter) *metalVideoPresenter {
	return &metalVideoPresenter{fallback: fallback, done: make(chan struct{})}
}

func (p *metalVideoPresenter) BindVideoTarget(target viewer.NativeVideoTarget) {
	p.target = target
	go func() {
		// Also gives a static frame a chance to present after a resize, Space
		// transition or temporary occlusion, even when no further frames arrive.
		tick := time.NewTicker(time.Second / 30)
		defer tick.Stop()
		for {
			select {
			case <-tick.C:
				p.scheduleLayout()
			case <-p.done:
				return
			}
		}
	}()
}

func (p *metalVideoPresenter) Present(frame *media.DecodedFrame) {
	if frame == nil {
		return
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.closed {
		frame.Release()
		return
	}
	if p.latest != nil {
		if p.serial != p.metalSerial && p.serial != p.softwareSerial {
			p.startupReplaced++
		}
		p.latest.Release()
	}
	geometryChanged := p.latest == nil || p.latest.Width != frame.Width || p.latest.Height != frame.Height
	p.latest = frame
	p.serial++
	if p.software || p.unavailable {
		p.presentFallbackLocked()
	} else if p.handle != nil && !geometryChanged && p.submitLocked() {
		return
	}
	p.scheduleLayout()
}

func (p *metalVideoPresenter) submitLocked() bool {
	if p.serial == p.metalSerial {
		return true
	}
	if p.latest.GPUHandle == 0 || C.la_mac_gpu_video_submit(p.handle, unsafe.Pointer(p.latest.GPUHandle)) == 0 {
		return false
	}
	p.metalSerial = p.serial
	return true
}

func (p *metalVideoPresenter) ScheduleLayout() {
	p.scheduleLayout()
}

func (p *metalVideoPresenter) scheduleLayout() {
	if p.uiQueued.CompareAndSwap(false, true) {
		fyne.Do(func() {
			p.uiQueued.Store(false)
			p.layout()
		})
	}
}

func (p *metalVideoPresenter) layout() {
	p.mu.Lock()
	if p.closed || p.latest == nil {
		p.mu.Unlock()
		return
	}
	width, height := p.latest.Width, p.latest.Height
	p.mu.Unlock()

	if p.width != width || p.height != height {
		p.width, p.height = width, height
		p.target.FrameReady(width, height)
	}
	window, area := p.target.Area()
	if window == nil {
		return
	}

	p.mu.Lock()
	defer p.mu.Unlock()
	if p.closed || p.latest == nil || p.latest.Width != width || p.latest.Height != height {
		return
	}
	if p.handle == nil && !p.unavailable {
		if native, ok := window.(driver.NativeWindow); ok {
			native.RunNative(func(ctx any) {
				if mac, ok := ctx.(driver.MacWindowContext); ok && mac.NSWindow != 0 {
					p.handle = C.la_go_gpu_create(C.uintptr_t(mac.NSWindow))
					if p.handle != nil && p.target.Toolbar != nil {
						p.toolbarView = C.la_go_gpu_toolbar_create(p.handle)
					}
				}
			})
		}
		p.unavailable = p.handle == nil
	}

	p.software = area.UseSoftware || p.unavailable
	if p.handle != nil {
		var nativeStats C.LAGpuVideoStats
		C.la_mac_gpu_video_stats(p.handle, &nativeStats)
		if nativeStats.failed != 0 {
			p.unavailable = true
			p.software = true
		}
		if !p.software && !p.submitLocked() {
			// The next frame may return to an IOSurface-backed pixel buffer,
			// for example after the hardware decoder changes codec.
			p.software = true
		}
		if !p.software && p.target.Toolbar != nil && !p.updateToolbar(p.target.Toolbar()) {
			p.software = true
		}
		if p.software {
			p.updateToolbar(nil)
		}
		var boxes [3][4]C.double
		var visible, updateMask C.int
		if !p.software {
			visible = 1
		}
		if p.area.Viewport != area.Viewport || p.area.Cutouts != area.Cutouts {
			updateMask = 1
			for i, cutout := range area.Cutouts {
				boxes[i] = [4]C.double{C.double(cutout.Position.X), C.double(cutout.Position.Y),
					C.double(cutout.Size.Width), C.double(cutout.Size.Height)}
			}
		}
		view := area.Viewport
		C.la_go_gpu_layout(p.handle, C.double(view.Position.X), C.double(view.Position.Y),
			C.double(view.Size.Width), C.double(view.Size.Height), visible, &boxes[0][0], updateMask)
	}
	visible := !p.software && p.handle != nil
	if p.nativeVisible != visible {
		p.nativeVisible = visible
		p.target.UseNative(visible)
	}
	p.area = area
	if p.software {
		p.presentFallbackLocked()
	}
}

func (p *metalVideoPresenter) updateToolbar(frame *viewer.NativeToolbarOverlay) bool {
	if frame == p.toolbarFrame {
		return true
	}
	if frame == nil {
		C.la_go_gpu_toolbar_update(p.toolbarView, 0, 0, 0, 0, nil, 0, 0, 0)
	} else {
		if p.toolbarView == nil {
			p.toolbarView = C.la_go_gpu_toolbar_create(p.handle)
		}
		bounds := frame.Pixels.Bounds()
		if len(frame.Pixels.Pix) == 0 || C.la_go_gpu_toolbar_update(p.toolbarView,
			C.double(frame.Position.X), C.double(frame.Position.Y), C.double(frame.Size.Width), C.double(frame.Size.Height),
			(*C.uint8_t)(unsafe.Pointer(&frame.Pixels.Pix[0])), C.int(bounds.Dx()), C.int(bounds.Dy()),
			C.int(frame.Pixels.Stride)) == 0 {
			return false
		}
	}
	p.toolbarFrame = frame
	return true
}

func (p *metalVideoPresenter) presentFallbackLocked() {
	if p.serial == p.softwareSerial {
		return
	}
	frame := p.latest
	if frame.GPUHandle == 0 {
		// The Darwin decoder hands back a CVPixelBuffer for both hardware and
		// software decoding. Keep the software-frame path for alternate decoders.
		p.latest = nil
		p.softwareSerial = p.serial
		p.fallback.Present(frame)
		return
	}
	rgba := make([]byte, frame.Width*frame.Height*4)
	if !materializeGPUSurfaceRGBA(frame.GPUHandle, frame.Width, frame.Height, rgba, frame.Width*4) {
		return
	}
	p.softwareSerial = p.serial
	p.fallback.Present(&media.DecodedFrame{
		Width: frame.Width, Height: frame.Height, Format: media.FormatRGBA,
		RGBA: rgba, RGBAStride: frame.Width * 4, TimestampMs: frame.TimestampMs,
		Codec: frame.Codec, Hardware: frame.Hardware,
	})
}

func (p *metalVideoPresenter) Stats() media.PresenterStats {
	p.mu.Lock()
	defer p.mu.Unlock()
	stats := p.finalMetalStats
	if p.handle != nil {
		C.la_mac_gpu_video_stats(p.handle, &stats)
	}
	software := p.fallback.Stats()
	queue := uint16(min(65535, stats.last_queue_ms))
	if p.software {
		queue = software.DisplayQueueMs
	}
	return media.PresenterStats{
		PresentedFrames:     uint64(stats.presented) + software.PresentedFrames,
		StaleFramesReplaced: uint64(stats.replaced) + p.startupReplaced + software.StaleFramesReplaced,
		DisplayQueueMs:      queue,
	}
}

func (p *metalVideoPresenter) Close() {
	p.mu.Lock()
	if p.closed {
		p.mu.Unlock()
		return
	}
	p.closed = true
	close(p.done)
	if p.latest != nil {
		p.latest.Release()
		p.latest = nil
	}
	handle := p.handle
	toolbar := p.toolbarView
	p.toolbarView, p.toolbarFrame = nil, nil
	if handle != nil {
		C.la_mac_gpu_video_stats(handle, &p.finalMetalStats)
		p.handle = nil
	}
	p.mu.Unlock()

	if handle != nil {
		fyne.Do(func() {
			C.la_go_gpu_toolbar_destroy(toolbar)
			C.la_go_gpu_destroy(handle)
		})
	}
	p.fallback.Close()
}
