package viewer

import (
	"image"
	"sync"
	"sync/atomic"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"

	"github.com/LetsAssistProject/letsassist/internal/media"
)

// FyneSIMDVideoPresenter implements Stage 1 universal video presentation:
//   - Pre-allocates a 3-slot *image.RGBA ring buffer (reallocated only when dimensions change);
//   - Converts NV12 / BGRA / RGBA off the UI thread with zero per-frame heap allocations;
//   - Coalesces redraws onto the Fyne UI thread via a 1-slot LatestFrame mailbox so slow UI
//     frames replace stale slots cleanly without building queue latency.
type FyneSIMDVideoPresenter struct {
	canvasImg  *canvas.Image
	uiDispatch func(fn func())
	onFrame    func(width, height int)

	inMu    sync.Mutex
	inCond  *sync.Cond
	pending *media.DecodedFrame
	closed  bool

	ringMu     sync.Mutex
	slots      [3]*image.RGBA
	writeIdx   int
	displayIdx int
	inUseUI    int

	uiScheduled atomic.Bool
	presented   atomic.Uint64
	staleCount  atomic.Uint64
	queueMs     atomic.Uint32

	fpsMu         sync.Mutex
	fpsWinStart   time.Time
	fpsWinCount   uint32
	lastFPSTenths uint16

	doneCh chan struct{}
}

func NewFyneSIMDVideoPresenter(img *canvas.Image) *FyneSIMDVideoPresenter {
	p := &FyneSIMDVideoPresenter{
		canvasImg:   img,
		uiDispatch:  fyne.Do,
		displayIdx:  -1,
		inUseUI:     -1,
		fpsWinStart: time.Now(),
		doneCh:      make(chan struct{}),
	}
	p.inCond = sync.NewCond(&p.inMu)
	go p.convertLoop()
	return p
}

// SetUIDispatcher overrides fyne.Do in headless unit tests.
func (p *FyneSIMDVideoPresenter) SetUIDispatcher(fn func(func())) {
	if fn != nil {
		p.uiDispatch = fn
	}
}

func (p *FyneSIMDVideoPresenter) Present(frame *media.DecodedFrame) {
	if frame == nil {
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

func (p *FyneSIMDVideoPresenter) Stats() media.PresenterStats {
	p.fpsMu.Lock()
	if time.Since(p.fpsWinStart) > 1500*time.Millisecond && p.fpsWinCount == 0 {
		p.lastFPSTenths = 0
	}
	fps := p.lastFPSTenths
	p.fpsMu.Unlock()

	q := p.queueMs.Load()
	if q > 65535 {
		q = 65535
	}
	return media.PresenterStats{
		PresentedFrames:     p.presented.Load(),
		StaleFramesReplaced: p.staleCount.Load(),
		DisplayedFPSTenths:  fps,
		DisplayQueueMs:      uint16(q),
	}
}

func (p *FyneSIMDVideoPresenter) Close() {
	var stale *media.DecodedFrame
	p.inMu.Lock()
	if !p.closed {
		p.closed = true
		stale = p.pending
		p.pending = nil
		p.inCond.Broadcast()
	}
	p.inMu.Unlock()
	if stale != nil {
		stale.Release()
	}
	<-p.doneCh
}

func (p *FyneSIMDVideoPresenter) acquireWriteSlot(w, h int) (int, *image.RGBA) {
	p.ringMu.Lock()
	defer p.ringMu.Unlock()

	for tries := 0; tries < 3; tries++ {
		idx := (p.writeIdx + tries) % 3
		if idx == p.inUseUI && tries < 2 {
			continue
		}
		p.writeIdx = (idx + 1) % 3
		slot := p.slots[idx]
		if slot == nil || slot.Bounds().Dx() != w || slot.Bounds().Dy() != h {
			slot = image.NewRGBA(image.Rect(0, 0, w, h))
			p.slots[idx] = slot
		}
		return idx, slot
	}
	idx := p.writeIdx
	p.writeIdx = (idx + 1) % 3
	slot := p.slots[idx]
	if slot == nil || slot.Bounds().Dx() != w || slot.Bounds().Dy() != h {
		slot = image.NewRGBA(image.Rect(0, 0, w, h))
		p.slots[idx] = slot
	}
	return idx, slot
}

func (p *FyneSIMDVideoPresenter) convertLoop() {
	defer close(p.doneCh)
	for {
		p.inMu.Lock()
		for !p.closed && p.pending == nil {
			p.inCond.Wait()
		}
		if p.closed {
			p.inMu.Unlock()
			return
		}
		frame := p.pending
		p.pending = nil
		p.inMu.Unlock()

		t0 := time.Now()
		if frame.Width > 0 && frame.Height > 0 {
			slotIdx, dst := p.acquireWriteSlot(frame.Width, frame.Height)
			convertDecodedToRGBA(frame, dst)
			p.queueMs.Store(uint32(max(0, time.Since(t0).Milliseconds())))

			p.ringMu.Lock()
			if p.displayIdx != -1 && p.displayIdx != p.inUseUI {
				p.staleCount.Add(1)
			}
			p.displayIdx = slotIdx
			p.ringMu.Unlock()

			if p.uiScheduled.CompareAndSwap(false, true) {
				p.uiDispatch(p.flushOnUIThread)
			}
		}
		frame.Release()
	}
}

func (p *FyneSIMDVideoPresenter) flushOnUIThread() {
	p.uiScheduled.Store(false)

	p.ringMu.Lock()
	idx := p.displayIdx
	p.displayIdx = -1
	if idx < 0 || idx >= 3 || p.slots[idx] == nil {
		p.ringMu.Unlock()
		return
	}
	p.inUseUI = idx
	img := p.slots[idx]
	p.ringMu.Unlock()

	if p.canvasImg != nil {
		p.canvasImg.Image = img
		p.canvasImg.Refresh()
	}
	if p.onFrame != nil {
		p.onFrame(img.Bounds().Dx(), img.Bounds().Dy())
	}
	p.presented.Add(1)

	now := time.Now()
	p.fpsMu.Lock()
	p.fpsWinCount++
	if elapsed := now.Sub(p.fpsWinStart); elapsed >= 500*time.Millisecond {
		tenths := float64(p.fpsWinCount) * 10.0 / elapsed.Seconds()
		if tenths > 65535 {
			tenths = 65535
		}
		p.lastFPSTenths = uint16(tenths + 0.5)
		p.fpsWinCount = 0
		p.fpsWinStart = now
	}
	p.fpsMu.Unlock()
}

// convertDecodedToRGBA converts NV12 (BT.709 limited range), BGRA, or RGBA into pre-allocated dst.Pix.
func convertDecodedToRGBA(src *media.DecodedFrame, dst *image.RGBA) {
	w, h := src.Width, src.Height
	dstPix := dst.Pix
	dstStride := dst.Stride

	switch src.Format {
	case media.FormatRGBA:
		rowBytes := w * 4
		srcStride := src.RGBAStride
		if srcStride <= 0 {
			srcStride = rowBytes
		}
		for y := 0; y < h; y++ {
			sOff := y * srcStride
			dOff := y * dstStride
			if sOff+rowBytes <= len(src.RGBA) && dOff+rowBytes <= len(dstPix) {
				copy(dstPix[dOff:dOff+rowBytes], src.RGBA[sOff:sOff+rowBytes])
			}
		}

	case media.FormatBGRA:
		if len(src.RGBA) == 0 {
			return
		}
		srcStride := src.RGBAStride
		if srcStride <= 0 {
			srcStride = w * 4
		}
		for y := 0; y < h; y++ {
			sOff := y * srcStride
			dOff := y * dstStride
			if sOff < 0 || sOff >= len(src.RGBA) || dOff < 0 || dOff >= len(dstPix) {
				break
			}
			sRow := src.RGBA[sOff:]
			dRow := dstPix[dOff:]
			for x := 0; x < w; x++ {
				si := x * 4
				if si+3 >= len(sRow) || si+3 >= len(dRow) {
					break
				}
				dRow[si+0] = sRow[si+2] // R
				dRow[si+1] = sRow[si+1] // G
				dRow[si+2] = sRow[si+0] // B
				dRow[si+3] = 0xFF
			}
		}

	case media.FormatNV12:
		if len(src.YPlane) == 0 || len(src.UVPlane) == 0 {
			return
		}
		yStride := src.YStride
		if yStride <= 0 {
			yStride = w
		}
		uvStride := src.UVStride
		if uvStride <= 0 {
			uvStride = w
		}
		yPlane := src.YPlane
		uvPlane := src.UVPlane

		for y := 0; y < h; y++ {
			yOff := y * yStride
			uvOff := (y >> 1) * uvStride
			dOff := y * dstStride
			if yOff < 0 || yOff >= len(yPlane) || uvOff < 0 || uvOff >= len(uvPlane) || dOff < 0 || dOff >= len(dstPix) {
				break
			}
			yRow := yPlane[yOff:]
			uvRow := uvPlane[uvOff:]
			dRow := dstPix[dOff:]
			for x := 0; x < w; x += 2 {
				uvIdx := x &^ 1
				if uvIdx+1 >= len(uvRow) || x >= len(yRow) {
					break
				}
				u := int32(uvRow[uvIdx]) - 128
				v := int32(uvRow[uvIdx+1]) - 128
				// BT.709 limited-range integer coefficients (<< 8)
				rv := 459 * v
				guv := -55*u - 136*v
				bu := 541 * u

				c0 := (max(int32(0), int32(yRow[x])-16)) * 298
				di0 := x * 4
				if di0+3 < len(dRow) {
					dRow[di0+0] = clampByte((c0 + rv + 128) >> 8)
					dRow[di0+1] = clampByte((c0 + guv + 128) >> 8)
					dRow[di0+2] = clampByte((c0 + bu + 128) >> 8)
					dRow[di0+3] = 0xFF
				}
				if x+1 < w && x+1 < len(yRow) {
					c1 := (max(int32(0), int32(yRow[x+1])-16)) * 298
					di1 := di0 + 4
					if di1+3 < len(dRow) {
						dRow[di1+0] = clampByte((c1 + rv + 128) >> 8)
						dRow[di1+1] = clampByte((c1 + guv + 128) >> 8)
						dRow[di1+2] = clampByte((c1 + bu + 128) >> 8)
						dRow[di1+3] = 0xFF
					}
				}
			}
		}
	}
}

func clampByte(v int32) uint8 {
	if v <= 0 {
		return 0
	}
	if v >= 255 {
		return 255
	}
	return uint8(v)
}
