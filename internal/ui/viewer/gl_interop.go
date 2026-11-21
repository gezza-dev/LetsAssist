package viewer

import (
	"sync"
	"sync/atomic"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/media"
)

// GPUSurfaceInterop abstracts OS-specific Stage 2 hardware GPU surface presentation:
//   - macOS: IOSurface / CVPixelBuffer -> Metal / OpenGL interop (la_mac_gpu_video_*)
//   - Windows: ID3D11Texture2D / DXGI -> D3D11 video processor / GL_NV_DX_interop2
//   - Linux: VAAPI VADRMPRIMESurfaceDescriptor DMA-BUF -> EGLImageKHR
type GPUSurfaceInterop interface {
	// PresentGPUSurface submits a hardware surface directly to a native GPU layer with zero CPU copies.
	// Returns false if direct GPU presentation is unavailable so the caller can materialize or fall back.
	PresentGPUSurface(gpuHandle uintptr, width, height int) bool

	// MaterializeGPUSurfaceRGBA maps/transfers a hardware GPU surface into dstRGBA (width*4 stride)
	// when direct overlay presentation is inactive, avoiding software codec decode.
	MaterializeGPUSurfaceRGBA(gpuHandle uintptr, width, height int, dstRGBA []byte, dstStride int) bool

	Close()
}

// GLInteropVideoPresenter implements Stage 2 zero-copy GPU video presentation with automatic,
// per-frame transparent fallback to Stage 1 (FyneSIMDVideoPresenter) whenever:
//   - A software-decoded frame arrives (GPUHandle == 0), or
//   - Hardware GPU interop fails or is unavailable on the current display/driver.
type GLInteropVideoPresenter struct {
	interop  GPUSurfaceInterop
	fallback media.VideoPresenter

	inMu    sync.Mutex
	inCond  *sync.Cond
	pending *media.DecodedFrame
	closed  bool

	gpuPresented atomic.Uint64
	staleCount   atomic.Uint64
	queueMs      atomic.Uint32
	interopDead  atomic.Bool

	scratchMu   sync.Mutex
	scratchRGBA []byte

	fpsMu         sync.Mutex
	fpsWinStart   time.Time
	fpsWinCount   uint32
	lastFPSTenths uint16

	doneCh    chan struct{}
	closeOnce sync.Once
}

// NewGLInteropVideoPresenter wraps a Stage 1 fallback presenter with an OS GPUSurfaceInterop driver.
// If interop is nil, fallback is returned directly without allocating an extra worker goroutine.
func NewGLInteropVideoPresenter(interop GPUSurfaceInterop, fallback media.VideoPresenter) media.VideoPresenter {
	if interop == nil {
		return fallback
	}
	p := &GLInteropVideoPresenter{
		interop:     interop,
		fallback:    fallback,
		fpsWinStart: time.Now(),
		doneCh:      make(chan struct{}),
	}
	p.inCond = sync.NewCond(&p.inMu)
	go p.presentLoop()
	return p
}

func (p *GLInteropVideoPresenter) Present(frame *media.DecodedFrame) {
	if frame == nil {
		return
	}
	// Software frames (with CPU planes) go straight to Stage 1 unless closed.
	if frame.GPUHandle == 0 {
		p.inMu.Lock()
		closed := p.closed
		p.inMu.Unlock()
		if closed || p.fallback == nil {
			frame.Release()
			return
		}
		p.fallback.Present(frame)
		return
	}
	if p.interopDead.Load() {
		if len(frame.RGBA) > 0 || len(frame.YPlane) > 0 {
			p.inMu.Lock()
			closed := p.closed
			p.inMu.Unlock()
			if !closed && p.fallback != nil {
				p.fallback.Present(frame)
				return
			}
		}
		frame.Release()
		return
	}

	var stale *media.DecodedFrame
	p.inMu.Lock()
	if p.closed {
		p.inMu.Unlock()
		frame.Release()
		return
	}
	if p.pending != nil {
		stale = p.pending
		p.staleCount.Add(1)
	}
	p.pending = frame
	p.inCond.Signal()
	p.inMu.Unlock()

	if stale != nil {
		stale.Release()
	}
}

func (p *GLInteropVideoPresenter) presentLoop() {
	defer close(p.doneCh)
	for {
		p.inMu.Lock()
		for p.pending == nil && !p.closed {
			p.inCond.Wait()
		}
		if p.closed {
			if p.pending != nil {
				p.pending.Release()
				p.pending = nil
			}
			p.inMu.Unlock()
			return
		}
		frame := p.pending
		p.pending = nil
		p.inMu.Unlock()

		start := time.Now()
		if p.interop.PresentGPUSurface(frame.GPUHandle, frame.Width, frame.Height) {
			p.queueMs.Store(uint32(time.Since(start).Milliseconds()))
			p.gpuPresented.Add(1)
			p.recordFPS()
			frame.Release()
			continue
		}

		// Try GPU surface materialization into RGBA before falling back to raw frame planes.
		if len(frame.RGBA) == 0 && len(frame.YPlane) == 0 && frame.Width > 0 && frame.Height > 0 {
			needed := frame.Width * frame.Height * 4
			p.scratchMu.Lock()
			if cap(p.scratchRGBA) < needed {
				p.scratchRGBA = make([]byte, needed)
			}
			buf := p.scratchRGBA[:needed]
			ok := p.interop.MaterializeGPUSurfaceRGBA(frame.GPUHandle, frame.Width, frame.Height, buf, frame.Width*4)
			if ok {
				copied := make([]byte, needed)
				copy(copied, buf)
				p.scratchMu.Unlock()
				swFrame := &media.DecodedFrame{
					Width:       frame.Width,
					Height:      frame.Height,
					Format:      media.FormatRGBA,
					RGBA:        copied,
					RGBAStride:  frame.Width * 4,
					TimestampMs: frame.TimestampMs,
					Codec:       frame.Codec,
					Hardware:    frame.Hardware,
				}
				frame.Release()
				p.fallback.Present(swFrame)
				continue
			}
			p.scratchMu.Unlock()
			// Both zero-copy and GPU materialization failed for a GPU-only frame.
			// Never pass a plane-less GPU frame to Stage 1 software conversion.
			frame.Release()
			continue
		}

		// Delegate frames that already carry CPU planes to Stage 1 universal presenter.
		if p.fallback != nil && (len(frame.RGBA) > 0 || len(frame.YPlane) > 0) {
			p.fallback.Present(frame)
		} else {
			frame.Release()
		}
	}
}

func (p *GLInteropVideoPresenter) recordFPS() {
	now := time.Now()
	p.fpsMu.Lock()
	p.fpsWinCount++
	elapsed := now.Sub(p.fpsWinStart)
	if elapsed >= 500*time.Millisecond {
		tenths := float64(p.fpsWinCount)*10.0/elapsed.Seconds() + 0.5
		if tenths > 65535 {
			tenths = 65535
		}
		p.lastFPSTenths = uint16(tenths)
		p.fpsWinStart = now
		p.fpsWinCount = 0
	}
	p.fpsMu.Unlock()
}

func (p *GLInteropVideoPresenter) Stats() media.PresenterStats {
	var fb media.PresenterStats
	if p.fallback != nil {
		fb = p.fallback.Stats()
	}
	gpuCount := p.gpuPresented.Load()
	if gpuCount == 0 {
		fb.StaleFramesReplaced += p.staleCount.Load()
		return fb
	}

	p.fpsMu.Lock()
	if time.Since(p.fpsWinStart) > 1500*time.Millisecond && p.fpsWinCount == 0 {
		p.lastFPSTenths = 0
	}
	gpuFPS := p.lastFPSTenths
	p.fpsMu.Unlock()

	fps := gpuFPS
	if fb.DisplayedFPSTenths > fps {
		fps = fb.DisplayedFPSTenths
	}
	qMs := uint16(p.queueMs.Load())
	if fb.DisplayQueueMs > qMs {
		qMs = fb.DisplayQueueMs
	}
	return media.PresenterStats{
		PresentedFrames:     gpuCount + fb.PresentedFrames,
		StaleFramesReplaced: p.staleCount.Load() + fb.StaleFramesReplaced,
		DisplayedFPSTenths:  fps,
		DisplayQueueMs:      qMs,
	}
}

func (p *GLInteropVideoPresenter) Close() {
	p.inMu.Lock()
	if !p.closed {
		p.closed = true
		p.inCond.Broadcast()
	}
	p.inMu.Unlock()
	<-p.doneCh
	p.closeOnce.Do(func() {
		p.interop.Close()
		if p.fallback != nil {
			p.fallback.Close()
		}
	})
}
