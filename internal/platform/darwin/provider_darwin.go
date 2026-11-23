//go:build darwin

package darwin

/*
#cgo CFLAGS: -fobjc-arc -fblocks -mmacosx-version-min=13.0 -I${SRCDIR}/../../../native/macos -Wno-deprecated-declarations
#cgo LDFLAGS: -framework ScreenCaptureKit -framework VideoToolbox -framework CoreMedia -framework CoreVideo -framework CoreGraphics -framework ApplicationServices -framework AppKit -framework Foundation -framework IOSurface -framework CoreImage -framework Metal -framework QuartzCore

#include <stdlib.h>
#include "darwin_bridge.h"

int la_go_capture_resize(void *handle, uint32_t width, uint32_t height, char *error, uint32_t capacity);
*/
import "C"

import (
	"context"
	"errors"
	"fmt"
	"math"
	"runtime/cgo"
	"sync"
	"sync/atomic"
	"time"
	"unsafe"

	"fyne.io/fyne/v2"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/platform"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/session"
	"github.com/LetsAssistProject/letsassist/internal/ui/settings"
	"github.com/LetsAssistProject/letsassist/internal/ui/theme"
)

func init() {
	platform.RegisterOSProvider(func() (platform.Provider, error) {
		return NewProvider(), nil
	})
}

// Provider implements platform.Provider on macOS 13.0+ (arm64 + x86_64 Universal).
type Provider struct {
	indicator    *darwinIndicator
	wallpaper    *darwinWallpaper
	displayModes *darwinDisplayModes
	permissions  *darwinPermissions
}

func NewProvider() *Provider {
	ind := &darwinIndicator{}
	return &Provider{
		indicator:    ind,
		wallpaper:    &darwinWallpaper{},
		displayModes: &darwinDisplayModes{catalogID: 1},
		permissions:  &darwinPermissions{},
	}
}

func (p *Provider) Name() string { return "darwin-screencapturekit-videotoolbox" }

var (
	darwinEncodeProfilesOnce sync.Once
	darwinEncodeProfiles     []protocol.VideoCodecProfile
)

func (p *Provider) SupportedEncodeProfiles() []protocol.VideoCodecProfile {
	darwinEncodeProfilesOnce.Do(func() {
		var profiles []protocol.VideoCodecProfile
		if C.la_vt_probe_encode_hw(0) != 0 {
			profiles = append(profiles, protocol.CodecProfileH264Hardware)
		}
		profiles = append(profiles, protocol.CodecProfileH264Software)
		if C.la_vt_probe_encode_hw(1) != 0 {
			profiles = append(profiles, protocol.CodecProfileHEVCHardware)
		}
		darwinEncodeProfiles = profiles
	})
	return append([]protocol.VideoCodecProfile(nil), darwinEncodeProfiles...)
}

func (p *Provider) SupportedDecodeProfiles() []protocol.VideoCodecProfile {
	var h264HW, h264SW, hevcHW, hevcSW C.int
	C.la_vt_probe_codec(0, &h264HW, &h264SW)
	C.la_vt_probe_codec(1, &hevcHW, &hevcSW)
	var out []protocol.VideoCodecProfile
	if h264HW != 0 {
		out = append(out, protocol.CodecProfileH264Hardware)
	}
	out = append(out, protocol.CodecProfileH264Software)
	if hevcHW != 0 {
		out = append(out, protocol.CodecProfileHEVCHardware)
	}
	out = append(out, protocol.CodecProfileHEVCSoftware)
	return out
}

func (p *Provider) NewCapturer() (media.ScreenCapturer, error) {
	return &darwinCapturer{
		indicator:  p.indicator,
		frameReady: make(chan struct{}, 1),
	}, nil
}

func (p *Provider) NewEncoder(profile protocol.VideoCodecProfile) (media.VideoEncoder, error) {
	return &darwinEncoder{profile: profile}, nil
}

func (p *Provider) NewDecoder(profile protocol.VideoCodecProfile) (media.VideoDecoder, error) {
	return media.NewFallbackDecoder(&darwinDecoder{profile: profile}, &darwinFFmpegDecoder{}), nil
}

func (p *Provider) NewInputInjector() session.InputInjector {
	return newDarwinInputInjector()
}

func (p *Provider) NewClipboard(fyne.App) session.TextClipboard {
	return &macTextClipboard{}
}

func (p *Provider) Indicator() platform.SessionIndicator         { return p.indicator }
func (p *Provider) Wallpaper() platform.WallpaperController      { return p.wallpaper }
func (p *Provider) DisplayModes() platform.DisplayModeController { return p.displayModes }
func (p *Provider) Privileges() platform.PrivilegeManager        { return platform.NoopPrivileges{} }
func (p *Provider) Permissions() platform.PermissionsChecker     { return p.permissions }

func (p *Provider) TryWrapZeroCopyPresenter(fallback media.VideoPresenter) media.VideoPresenter {
	return newMetalVideoPresenter(fallback)
}

func (p *Provider) Close() error {
	p.indicator.Close()
	p.wallpaper.Close()
	p.displayModes.Restore()
	return nil
}

// --- ScreenCapturer (ScreenCaptureKit + NSCursor) ---

type darwinCapturer struct {
	mu           sync.Mutex
	indicator    *darwinIndicator
	handle       unsafe.Pointer
	monitorIdx   int
	displayID    uint32
	displayW     uint32
	displayH     uint32
	capturedW    uint32
	capturedH    uint32
	lastCursorH  uint64
	output       media.CaptureOutput
	frameReady   chan struct{}
	notifyHandle cgo.Handle
}

func (c *darwinCapturer) Monitors() ([]media.MonitorInfo, error) {
	var list []media.MonitorInfo
	for idx := uint32(0); idx < 32; idx++ {
		var left, top, primary C.int32_t
		var w, h C.uint32_t
		dispID := uint32(C.la_capture_display_info(C.uint32_t(idx), &left, &top, &w, &h, &primary))
		if dispID == 0 {
			break
		}
		list = append(list, media.MonitorInfo{
			Index:     int(idx),
			ID:        fmt.Sprintf("%d", dispID),
			Name:      fmt.Sprintf("Display %d", idx+1),
			X:         int(left),
			Y:         int(top),
			Width:     int(w),
			Height:    int(h),
			Scale:     1.0,
			RefreshHz: 60,
			Primary:   primary != 0,
		})
	}
	if len(list) == 0 {
		return nil, errors.New("darwin: no active displays found")
	}
	return list, nil
}

func (c *darwinCapturer) SelectMonitor(index int) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if index < 0 {
		index = 0
	}
	var left, top, primary C.int32_t
	var w, h C.uint32_t
	dispID := uint32(C.la_capture_display_info(C.uint32_t(index), &left, &top, &w, &h, &primary))
	if dispID == 0 {
		return fmt.Errorf("darwin: display index %d unavailable", index)
	}
	if c.handle != nil && c.displayID == dispID {
		return nil
	}
	if c.handle != nil {
		c.closeStreamLocked()
	}
	c.monitorIdx = index
	c.displayID = dispID
	c.displayW = uint32(w)
	c.displayH = uint32(h)
	c.capturedW = 0
	c.capturedH = 0
	return c.openStreamLocked()
}

var errCaptureNotification = errors.New("darwin: could not register capture notifications")

func (c *darwinCapturer) FrameReady() <-chan struct{} { return c.frameReady }

func (c *darwinCapturer) RestartCapture() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.closeStreamLocked()
	return c.openStreamLocked()
}

func (c *darwinCapturer) closeStreamLocked() {
	if c.handle == nil {
		return
	}
	if c.notifyHandle != 0 {
		C.la_capture_surface_notify(c.handle, nil, nil)
		c.notifyHandle.Delete()
		c.notifyHandle = 0
	}
	C.la_capture_close(c.handle)
	c.handle = nil
}

func (c *darwinCapturer) openStreamLocked() error {
	var left, top, primary C.int32_t
	var dw, dh C.uint32_t
	dispID := uint32(C.la_capture_display_info(C.uint32_t(c.monitorIdx), &left, &top, &dw, &dh, &primary))
	if dispID == 0 && c.monitorIdx != 0 {
		dispID = uint32(C.la_capture_display_info(0, &left, &top, &dw, &dh, &primary))
		c.monitorIdx = 0
	}
	if dispID == 0 {
		return errors.New("darwin: primary display unavailable")
	}
	c.displayID = dispID
	c.displayW = uint32(dw)
	c.displayH = uint32(dh)
	c.capturedW = 0
	c.capturedH = 0
	var excluded C.uint32_t
	if c.indicator != nil {
		excluded = C.uint32_t(c.indicator.WindowID())
	}
	var errBuf [512]C.char
	var h unsafe.Pointer
	output := c.output
	if output.Width == 0 {
		output = media.CaptureOutput{Width: 2560, Height: 1440, FPS: 60}
	}
	var cursor C.int
	if output.EmbeddedCursor {
		cursor = 1
	}
	rc := C.la_capture_open_surface(C.uint32_t(c.displayID), C.uint32_t(output.FPS), cursor,
		excluded, C.uint32_t(output.Width), C.uint32_t(output.Height), &h, &errBuf[0], 512)
	if rc != 0 || h == nil {
		return fmt.Errorf("darwin: ScreenCaptureKit open failed: %s", C.GoString(&errBuf[0]))
	}
	c.handle = h
	if err := c.startCaptureNotification(h); err != nil {
		c.closeStreamLocked()
		return err
	}
	return nil
}

func (c *darwinCapturer) SampleCursor() protocol.RemoteCursorState {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.handle == nil {
		return protocol.RemoteCursorState{}
	}
	return c.sampleCursorLocked()
}

func (c *darwinCapturer) sampleCursorLocked() protocol.RemoteCursorState {
	var st [8]C.uint32_t
	if C.la_cursor_read(C.uint32_t(c.displayID), &st[0]) == 0 {
		return protocol.RemoteCursorState{}
	}
	shape := uint8(st[3])
	if shape > uint8(protocol.MaxCursorShape) {
		shape = uint8(protocol.CursorShapeArrow)
	}
	cur := protocol.RemoteCursorState{
		Visible:  st[0] != 0,
		NormX:    uint16(st[1]),
		NormY:    uint16(st[2]),
		Shape:    protocol.CursorShape(shape),
		Width:    uint16(st[4]),
		Height:   uint16(st[5]),
		HotspotX: uint16(st[6]),
		HotspotY: uint16(st[7]),
	}
	cw, ch := c.capturedW, c.capturedH
	if cw == 0 || ch == 0 {
		maxW, maxH := uint32(2560), uint32(1440)
		if c.output.Width > 0 && c.output.Height > 0 {
			maxW, maxH = uint32(c.output.Width), uint32(c.output.Height)
		}
		cw, ch = estimateCapturedFrameSize(c.displayW, c.displayH, maxW, maxH)
	}
	scaleCursorMetricsForCapture(&cur, c.displayW, c.displayH, cw, ch)
	var pixels [96 * 96 * 4]byte
	var metrics [4]C.uint32_t
	nBytes := int(C.la_cursor_image((*C.uint8_t)(unsafe.Pointer(&pixels[0])), C.uint32_t(len(pixels)), &metrics[0]))
	if nBytes > 0 && nBytes <= len(pixels) && metrics[0] > 0 && metrics[1] > 0 {
		iw, ih := uint16(metrics[0]), uint16(metrics[1])
		ihx, ihy := uint16(metrics[2]), uint16(metrics[3])
		bgra := make([]byte, nBytes)
		copy(bgra, pixels[:nBytes])
		fp := protocol.CursorImageFingerprint(iw, ih, ihx, ihy, bgra)
		cur.ImageID = fp
		cur.ImageWidth = iw
		cur.ImageHeight = ih
		cur.ImageHotX = ihx
		cur.ImageHotY = ihy
		cur.ImageBGRA = bgra
	}
	return cur
}

// estimateCapturedFrameSize mirrors capture_default_size + la_capture_target_size
// so cursor dimensions stay accurate even before the first captured surface arrives.
func estimateCapturedFrameSize(displayW, displayH, maxW, maxH uint32) (uint32, uint32) {
	if displayW == 0 || displayH == 0 {
		return 0, 0
	}
	w, h := displayW, displayH
	longer, shorter := max(w, h), min(w, h)
	if longer > 2560 || shorter > 1600 {
		if uint64(longer)*1600 >= uint64(shorter)*2560 {
			w = uint32(uint64(w) * 2560 / uint64(longer))
			h = uint32(uint64(h) * 2560 / uint64(longer))
		} else {
			w = uint32(uint64(w) * 1600 / uint64(shorter))
			h = uint32(uint64(h) * 1600 / uint64(shorter))
		}
		w = max(uint32(2), w&^1)
		h = max(uint32(2), h&^1)
	}
	if maxW > 0 && maxH > 0 && (w > maxW || h > maxH) {
		if uint64(w)*uint64(maxH) >= uint64(h)*uint64(maxW) {
			h = uint32(uint64(h) * uint64(maxW) / uint64(w))
			w = maxW
		} else {
			w = uint32(uint64(w) * uint64(maxH) / uint64(h))
			h = maxH
		}
		w = max(uint32(2), w&^1)
		h = max(uint32(2), h&^1)
	}
	return w, h
}

// scaleCursorMetricsForCapture converts cursor dimensions sampled in physical
// display backing pixels into the transmitted video frame's pixel space.
func scaleCursorMetricsForCapture(cur *protocol.RemoteCursorState, displayW, displayH, capturedW, capturedH uint32) {
	if cur == nil || cur.Width == 0 || cur.Height == 0 ||
		displayW == 0 || displayH == 0 || capturedW == 0 || capturedH == 0 ||
		(capturedW == displayW && capturedH == displayH) {
		return
	}
	sx := float64(capturedW) / float64(displayW)
	sy := float64(capturedH) / float64(displayH)
	w := max(1, int(math.Round(float64(cur.Width)*sx)))
	h := max(1, int(math.Round(float64(cur.Height)*sy)))
	hx := min(w-1, max(0, int(math.Round(float64(cur.HotspotX)*sx))))
	hy := min(h-1, max(0, int(math.Round(float64(cur.HotspotY)*sy))))
	cur.Width = uint16(w)
	cur.Height = uint16(h)
	cur.HotspotX = uint16(hx)
	cur.HotspotY = uint16(hy)
}

func (c *darwinCapturer) CaptureFrame(ctx context.Context) (*media.RawFrame, protocol.RemoteCursorState, bool, error) {
	return c.captureFrame(ctx, true)
}

func (c *darwinCapturer) CaptureVideoFrame(ctx context.Context) (*media.RawFrame, bool, error) {
	frame, _, changed, err := c.captureFrame(ctx, false)
	return frame, changed, err
}

func (c *darwinCapturer) captureFrame(ctx context.Context, includeCursor bool) (*media.RawFrame, protocol.RemoteCursorState, bool, error) {
	if err := ctx.Err(); err != nil {
		return nil, protocol.RemoteCursorState{}, false, err
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.handle == nil {
		if err := c.openStreamLocked(); err != nil {
			return nil, protocol.RemoteCursorState{}, false, err
		}
	}

	var cur protocol.RemoteCursorState
	if includeCursor {
		cur = c.sampleCursorLocked()
	}

	var surface unsafe.Pointer
	var w, h, idle C.uint32_t
	var ts C.uint64_t
	var errBuf [256]C.char
	rc := C.la_capture_surface_acquire(c.handle, &surface, &w, &h, &ts, &idle, &errBuf[0], 256)
	if rc < 0 {
		return nil, cur, false, fmt.Errorf("darwin: surface acquire failed: %s", C.GoString(&errBuf[0]))
	}
	if rc == 1 || surface == nil {
		return nil, cur, false, nil
	}
	c.capturedW = uint32(w)
	c.capturedH = uint32(h)
	return &media.RawFrame{
		Width: int(w), Height: int(h), TimestampMs: uint64(ts),
		GPUHandle: uintptr(surface),
		ReleaseFn: func() { C.la_capture_surface_release(surface) },
	}, cur, true, nil
}

func (c *darwinCapturer) SetCaptureOutput(output media.CaptureOutput) (bool, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.output == output {
		return false, nil
	}
	changed := true
	c.capturedW = 0
	c.capturedH = 0
	if c.handle != nil {
		if c.output.FPS != output.FPS || c.output.EmbeddedCursor != output.EmbeddedCursor {
			c.closeStreamLocked()
		} else {
			var errBuf [256]C.char
			rc := C.la_go_capture_resize(c.handle, C.uint32_t(output.Width), C.uint32_t(output.Height), &errBuf[0], 256)
			if rc < 0 {
				c.closeStreamLocked()
				return false, fmt.Errorf("darwin: resize capture: %s", C.GoString(&errBuf[0]))
			}
			changed = rc != 0
		}
	}
	c.output = output
	return changed, nil
}

func (c *darwinCapturer) Close() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.handle != nil {
		c.closeStreamLocked()
	}
	return nil
}

// --- VideoEncoder (Apple VideoToolbox + optional libx264 dylib) ---

type darwinEncoder struct {
	mu      sync.Mutex
	profile protocol.VideoCodecProfile
	cfg     media.EncoderConfig
	handle  unsafe.Pointer
	hw      bool
	lastPTS uint64
	havePTS bool

	outputReady  func()
	outputHandle cgo.Handle
	idleTimer    *time.Timer
	idleDeadline time.Time
	readyPackets []*media.EncodedPacket
}

// Give VideoToolbox time to return natural callbacks before completing any
// pictures still pending at the end of a burst, as in the Pascal sender.
const videoToolboxIdleDelay = 68 * time.Millisecond

func (e *darwinEncoder) Profile() protocol.VideoCodecProfile { return e.profile }
func (e *darwinEncoder) IsHardware() bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.hw
}

func (e *darwinEncoder) Configure(cfg media.EncoderConfig) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.closeLocked()
	w := cfg.Width &^ 1
	h := cfg.Height &^ 1
	if w < 2 || h < 2 {
		return fmt.Errorf("darwin: invalid encoder dimensions %dx%d", cfg.Width, cfg.Height)
	}
	codec := C.uint32_t(0)
	if cfg.Codec == protocol.VideoCodecHEVC || e.profile == protocol.CodecProfileHEVCHardware || e.profile == protocol.CodecProfileHEVCSoftware {
		codec = 1
	}
	forceSW := C.int(0)
	if e.profile == protocol.CodecProfileH264Software || e.profile == protocol.CodecProfileHEVCSoftware {
		forceSW = 1
	}
	fps := cfg.FPS
	if fps == 0 {
		fps = 30
	}
	bitrate := cfg.BitrateBps
	if bitrate < 100_000 {
		bitrate = 2_000_000
	}

	var isHW C.int
	var errBuf [256]C.char
	handle := C.la_vt_enc_open(codec, forceSW, C.uint32_t(w), C.uint32_t(h), C.uint32_t(fps), C.uint32_t(bitrate), &isHW, &errBuf[0], 256)
	if handle == nil {
		return fmt.Errorf("darwin: encoder open failed: %s", C.GoString(&errBuf[0]))
	}
	e.handle = handle
	e.cfg = cfg
	e.cfg.Width = w
	e.cfg.Height = h
	e.hw = isHW != 0
	e.havePTS = false
	e.bindOutputLocked()
	return nil
}

func (e *darwinEncoder) SetOutputReady(wake func()) {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.outputReady = wake
	e.bindOutputLocked()
}

func (e *darwinEncoder) bindOutputLocked() {
	if e.handle != nil && e.hw && e.outputReady != nil && e.outputHandle == 0 {
		e.outputHandle = cgo.NewHandle(e.outputReady)
		C.la_vt_enc_output_notify(e.handle, C.uintptr_t(e.outputHandle))
	}
}

func (e *darwinEncoder) completeOutputLocked(oldestOnly C.int) error {
	if status := C.la_vt_enc_complete_pending(e.handle, oldestOnly); status != 0 {
		return fmt.Errorf("darwin: VideoToolbox completion failed (%d)", status)
	}
	return nil
}

func (e *darwinEncoder) receiveOutputLocked() error {
	for {
		var data *C.uint8_t
		var length C.uint32_t
		var key C.int
		var pts C.int64_t
		var errBuf [256]C.char
		status := C.la_vt_enc_receive(e.handle, &data, &length, &key, &pts, &errBuf[0], 256)
		if status == 1 {
			return nil
		}
		if status != 0 {
			return fmt.Errorf("darwin: %s", C.GoString(&errBuf[0]))
		}
		e.readyPackets = append(e.readyPackets, e.packet(data, length, key, uint64(pts)))
	}
}

func (e *darwinEncoder) PollOutput() ([]*media.EncodedPacket, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.outputHandle == 0 {
		return nil, nil
	}
	if err := e.receiveOutputLocked(); err != nil {
		return nil, err
	}
	if C.la_vt_enc_pending(e.handle) == 0 {
		if e.idleTimer != nil {
			e.idleTimer.Stop()
		}
	} else if remaining := time.Until(e.idleDeadline); remaining > 0 {
		e.idleTimer.Reset(remaining)
	} else {
		if err := e.completeOutputLocked(0); err != nil {
			return nil, err
		}
		if err := e.receiveOutputLocked(); err != nil {
			return nil, err
		}
		if C.la_vt_enc_pending(e.handle) != 0 {
			return nil, errors.New("darwin: VideoToolbox did not complete pending output")
		}
	}
	packets := e.readyPackets
	e.readyPackets = nil
	return packets, nil
}

func (e *darwinEncoder) DiscardOutput() {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.outputHandle != 0 {
		e.closeLocked()
	}
}

func (e *darwinEncoder) UpdateBitrate(bitrateBps uint32) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle == nil {
		return errors.New("darwin: encoder not configured")
	}
	if C.la_vt_enc_set_bitrate(e.handle, C.uint32_t(bitrateBps)) != 0 {
		return errors.New("darwin: bitrate update failed")
	}
	e.cfg.BitrateBps = bitrateBps
	return nil
}

func (e *darwinEncoder) Encode(frame *media.RawFrame, forceKeyFrame bool) (*media.EncodedPacket, error) {
	if frame == nil {
		return nil, errors.New("darwin: nil frame")
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle == nil {
		return nil, errors.New("darwin: encoder closed")
	}
	if e.outputHandle != 0 && C.la_vt_enc_pending(e.handle) == C.LA_VT_MAX_PENDING {
		if err := e.receiveOutputLocked(); err != nil {
			return nil, err
		}
		if C.la_vt_enc_pending(e.handle) == C.LA_VT_MAX_PENDING {
			// Bound latency if the hardware falls behind. Only wait for the
			// oldest picture so subsequent frames can still overlap.
			if err := e.completeOutputLocked(1); err != nil {
				return nil, err
			}
			if err := e.receiveOutputLocked(); err != nil {
				return nil, err
			}
		}
	}

	start := time.Now()
	var outPtr *C.uint8_t
	var outLen C.uint32_t
	var outKey C.int
	var errBuf [256]C.char
	fk := C.int(0)
	if forceKeyFrame {
		fk = 1
	}

	if frame.Width != e.cfg.Width || frame.Height != e.cfg.Height {
		return nil, fmt.Errorf("darwin: capture frame dimensions %dx%d differ from encoder dimensions %dx%d",
			frame.Width, frame.Height, e.cfg.Width, e.cfg.Height)
	}
	pts := frame.TimestampMs
	if e.havePTS && pts <= e.lastPTS {
		pts = e.lastPTS + 1
	}

	var rc C.int
	if frame.GPUHandle != 0 {
		surface := unsafe.Pointer(frame.GPUHandle)
		rc = C.la_vt_enc_encode_surface(e.handle, surface, C.int64_t(pts), fk, &outPtr, &outLen, &outKey, &errBuf[0], 256)
		if rc == 2 { // Bundled software encoder needs a packed frame.
			stride := frame.Width * 4
			pixels := make([]byte, stride*frame.Height)
			if C.la_capture_surface_bgra(surface, unsafe.Pointer(&pixels[0]), C.uint64_t(len(pixels)), C.uint32_t(stride), &errBuf[0], 256) != 0 {
				return nil, fmt.Errorf("darwin: materialize software encoder input: %s", C.GoString(&errBuf[0]))
			}
			rc = C.la_vt_enc_encode_bgra(e.handle, (*C.uint8_t)(&pixels[0]), C.int(stride),
				C.uint32_t(frame.Width), C.uint32_t(frame.Height), C.int64_t(pts), fk,
				&outPtr, &outLen, &outKey, &errBuf[0], 256)
		}
	} else {
		switch frame.Format {
		case media.FormatNV12:
			if len(frame.YPlane) == 0 || len(frame.UVPlane) == 0 {
				return nil, errors.New("darwin: empty NV12 planes")
			}
			rc = C.la_vt_enc_encode_nv12(e.handle, (*C.uint8_t)(&frame.YPlane[0]), C.int(frame.YStride),
				(*C.uint8_t)(&frame.UVPlane[0]), C.int(frame.UVStride), C.uint32_t(e.cfg.Width), C.uint32_t(e.cfg.Height),
				C.int64_t(pts), fk, &outPtr, &outLen, &outKey, &errBuf[0], 256)
		case media.FormatBGRA:
			if len(frame.BGRA) == 0 {
				return nil, errors.New("darwin: empty BGRA plane")
			}
			rc = C.la_vt_enc_encode_bgra(e.handle, (*C.uint8_t)(&frame.BGRA[0]), C.int(frame.BGRAStride),
				C.uint32_t(e.cfg.Width), C.uint32_t(e.cfg.Height), C.int64_t(pts), fk,
				&outPtr, &outLen, &outKey, &errBuf[0], 256)
		default:
			return nil, fmt.Errorf("darwin: unsupported raw format %v", frame.Format)
		}
	}

	if rc < 0 {
		return nil, fmt.Errorf("darwin: encode failed: %s", C.GoString(&errBuf[0]))
	}
	e.lastPTS, e.havePTS = pts, true
	if e.outputHandle != 0 {
		e.idleDeadline = time.Now().Add(videoToolboxIdleDelay)
		if e.idleTimer == nil {
			e.idleTimer = time.AfterFunc(videoToolboxIdleDelay, e.outputReady)
		} else {
			e.idleTimer.Reset(videoToolboxIdleDelay)
		}
		return nil, nil
	}
	if rc > 0 || outLen == 0 || outPtr == nil {
		return nil, nil
	}

	packet := e.packet(outPtr, outLen, outKey, frame.TimestampMs)
	packet.EncodeDuration = time.Since(start)
	return packet, nil
}

func (e *darwinEncoder) packet(data *C.uint8_t, length C.uint32_t, key C.int, pts uint64) *media.EncodedPacket {
	codec := protocol.VideoCodecH264
	if e.cfg.Codec == protocol.VideoCodecHEVC || e.profile == protocol.CodecProfileHEVCHardware || e.profile == protocol.CodecProfileHEVCSoftware {
		codec = protocol.VideoCodecHEVC
	}
	durMs := uint32(33)
	if e.cfg.FPS > 0 {
		durMs = 1000 / e.cfg.FPS
	}
	return &media.EncodedPacket{
		Codec:       codec,
		KeyFrame:    key != 0,
		Payload:     C.GoBytes(unsafe.Pointer(data), C.int(length)),
		Width:       e.cfg.Width,
		Height:      e.cfg.Height,
		TimestampMs: pts,
		DurationMs:  durMs,
		Hardware:    e.hw,
	}
}

func (e *darwinEncoder) Close() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.closeLocked()
	return nil
}

func (e *darwinEncoder) closeLocked() {
	if e.idleTimer != nil {
		e.idleTimer.Stop()
		e.idleTimer = nil
	}
	e.readyPackets = nil
	if e.handle != nil {
		C.la_vt_enc_close(e.handle)
		e.handle = nil
	}
	if e.outputHandle != 0 {
		e.outputHandle.Delete()
		e.outputHandle = 0
	}
}

// --- VideoDecoder (Apple VideoToolbox Hardware/Software Annex-B Decoder) ---

type darwinDecoder struct {
	mu      sync.Mutex
	profile protocol.VideoCodecProfile
	codec   protocol.VideoCodec
	handle  unsafe.Pointer
	hw      bool
}

func (d *darwinDecoder) Profile() protocol.VideoCodecProfile { return d.profile }
func (d *darwinDecoder) IsHardware() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.hw
}

func (d *darwinDecoder) Configure(cfg protocol.VideoEncoderConfiguration) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.handle != nil {
		C.la_vt_dec_close(d.handle)
		d.handle = nil
	}
	preferHW := C.int(1)
	if d.profile == protocol.CodecProfileH264Software || d.profile == protocol.CodecProfileHEVCSoftware {
		preferHW = 0
	}
	var isHW C.int
	var errBuf [256]C.char
	h := C.la_vt_dec_open(C.uint32_t(cfg.Codec), preferHW, C.uint32_t(cfg.Width), C.uint32_t(cfg.Height), &isHW, &errBuf[0], 256)
	if h == nil {
		return fmt.Errorf("darwin: decoder open failed: %s", C.GoString(&errBuf[0]))
	}
	d.handle = h
	d.codec = cfg.Codec
	d.hw = isHW != 0
	return nil
}

func (d *darwinDecoder) Decode(msg protocol.VideoWireMessage) (*media.DecodedFrame, error) {
	if msg.MessageType != protocol.VideoMsgFrame || len(msg.Payload) == 0 {
		return nil, nil
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.handle == nil || d.codec != msg.Codec {
		if d.handle != nil {
			C.la_vt_dec_close(d.handle)
			d.handle = nil
		}
		var isHW C.int
		var errBuf [256]C.char
		preferHW := C.int(1)
		if d.profile == protocol.CodecProfileH264Software || d.profile == protocol.CodecProfileHEVCSoftware {
			preferHW = 0
		}
		d.handle = C.la_vt_dec_open(C.uint32_t(msg.Codec), preferHW, 1920, 1080, &isHW, &errBuf[0], 256)
		d.codec = msg.Codec
		d.hw = isHW != 0
		if d.handle == nil {
			return nil, fmt.Errorf("darwin: lazy decoder open failed: %s", C.GoString(&errBuf[0]))
		}
	}

	var pb unsafe.Pointer
	var outW, outH C.uint32_t
	var outHW C.int
	var errBuf [256]C.char
	rc := C.la_vt_dec_decode(
		d.handle,
		(*C.uint8_t)(unsafe.Pointer(&msg.Payload[0])), C.uint32_t(len(msg.Payload)),
		C.int64_t(msg.TimestampMs),
		&pb, &outW, &outH, &outHW, &errBuf[0], 256,
	)
	if rc < 0 {
		return nil, fmt.Errorf("darwin: decode failed: %s", C.GoString(&errBuf[0]))
	}
	if rc > 0 || pb == nil {
		return nil, nil
	}
	d.hw = outHW != 0
	w, h := int(outW), int(outH)

	return &media.DecodedFrame{
		Width:       w,
		Height:      h,
		Format:      media.FormatNV12,
		TimestampMs: msg.TimestampMs,
		Codec:       d.codec,
		Hardware:    d.hw,
		GPUHandle:   uintptr(pb),
		ReleaseFn: func() {
			C.la_mac_cvbuf_release(pb)
		},
	}, nil
}

func (d *darwinDecoder) Close() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.handle != nil {
		C.la_vt_dec_close(d.handle)
		d.handle = nil
	}
	return nil
}

// --- Stage 2 GPUSurfaceInterop (CoreImage Metal-backed CVPixelBuffer / IOSurface) ---

func materializeGPUSurfaceRGBA(gpuHandle uintptr, width, height int, dstRGBA []byte, dstStride int) bool {
	if gpuHandle == 0 || width <= 0 || height <= 0 || len(dstRGBA) == 0 {
		return false
	}
	rc := C.la_mac_cvbuf_copy_rgba(
		unsafe.Pointer(gpuHandle),
		(*C.uint8_t)(unsafe.Pointer(&dstRGBA[0])),
		C.int(len(dstRGBA)),
		C.int(dstStride),
	)
	return rc == 0
}

// --- InputInjector (CGEvent + 500ms Physical Local Mouse Override) ---

type darwinInputInjector struct {
	mu      sync.Mutex
	handle  unsafe.Pointer
	enabled bool
}

func newDarwinInputInjector() *darwinInputInjector {
	var w, h C.uint32_t
	disp := C.la_capture_display(0, &w, &h)
	return &darwinInputInjector{handle: C.la_input_open(disp)}
}

func (in *darwinInputInjector) SelectMonitor(index int) {
	if index < 0 {
		index = 0
	}
	var w, h C.uint32_t
	disp := C.la_capture_display(C.uint32_t(index), &w, &h)
	if disp == 0 {
		return
	}
	in.mu.Lock()
	defer in.mu.Unlock()
	if in.handle != nil {
		C.la_input_set_display(in.handle, disp)
	}
}

func (in *darwinInputInjector) Close() error {
	in.mu.Lock()
	defer in.mu.Unlock()
	in.enabled = false
	if in.handle != nil {
		C.la_input_enable(in.handle, 0)
		C.la_input_close(in.handle)
		in.handle = nil
	}
	return nil
}

func (in *darwinInputInjector) SetEnabled(enabled bool) {
	in.mu.Lock()
	defer in.mu.Unlock()
	in.enabled = enabled
	if in.handle != nil {
		en := C.int(0)
		if enabled {
			en = 1
		}
		C.la_input_enable(in.handle, en)
	}
}

func (in *darwinInputInjector) Inject(ev protocol.RemoteInputEvent) error {
	in.mu.Lock()
	defer in.mu.Unlock()
	if !in.enabled || in.handle == nil {
		return nil
	}
	// 500ms local physical mouse movement priority guard:
	if ev.Kind == protocol.InputKindMouseMove || ev.Kind == protocol.InputKindMouseWheel ||
		(ev.Kind == protocol.InputKindMouseButton && ev.Action == protocol.InputActionPress) {
		recent := C.la_indicator_local_pointer_recent()
		if recent == 1 || (recent < 0 && float64(C.la_mac_seconds_since_local_mouse()) < 0.500) {
			return nil
		}
	}
	kind := C.uint32_t(ev.Kind)
	rc := C.la_input_inject(
		in.handle,
		kind,
		C.uint32_t(ev.Action),
		C.uint32_t(ev.Button),
		C.uint32_t(ev.NormX),
		C.uint32_t(ev.NormY),
		C.int32_t(ev.WheelDelta),
		C.uint32_t(ev.HIDUsagePage),
		C.uint32_t(ev.HIDUsageID),
		C.uint32_t(ev.CodePoint),
	)
	if rc < 0 {
		in.enabled = false
		if rc == -2 {
			return errors.New("capture display is unavailable")
		}
		return errors.New("macOS Accessibility permission is required")
	}
	return nil
}

// --- SessionIndicator (Capture-Excluded NSPanel Border + Floating Banner) ---

type darwinIndicator struct {
	mu           sync.Mutex
	handle       unsafe.Pointer
	windowID     atomic.Uint32
	onDisconnect func()
	stopPoll     chan struct{}
}

func (ind *darwinIndicator) WindowID() uint32 {
	return ind.windowID.Load()
}

func (ind *darwinIndicator) Show(onDisconnect func()) error {
	ind.mu.Lock()
	defer ind.mu.Unlock()
	if ind.handle == nil {
		var wid C.uint32_t
		bg, text := theme.SessionOverlayBackground, theme.SessionOverlayText
		ind.handle = C.la_mac_indicator_open_mt(&wid, C.uint8_t(bg.R), C.uint8_t(bg.A), C.uint8_t(text.R), C.uint8_t(text.A))
		ind.windowID.Store(uint32(wid))
	}
	if ind.handle == nil {
		return errors.New("macOS: could not open the session indicator")
	}
	caption := C.CString(platform.SessionIndicatorCaption())
	result := C.la_mac_indicator_show_mt(ind.handle, caption)
	C.free(unsafe.Pointer(caption))
	if result != 0 {
		return fmt.Errorf("macOS: could not activate the session banner and local Escape shortcut (%d)", result)
	}
	ind.onDisconnect = onDisconnect

	if ind.stopPoll == nil {
		stopCh := make(chan struct{})
		ind.stopPoll = stopCh
		go ind.pollLoop(stopCh)
	}
	return nil
}

func (ind *darwinIndicator) pollLoop(stopCh <-chan struct{}) {
	ticker := time.NewTicker(100 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-stopCh:
			return
		case <-ticker.C:
			ind.mu.Lock()
			var end func()
			if ind.stopPoll == stopCh && C.la_mac_indicator_poll_escape() != 0 {
				end, ind.onDisconnect = ind.onDisconnect, nil
			}
			ind.mu.Unlock()
			if end != nil {
				end()
			}
		}
	}
}

func (ind *darwinIndicator) Hide() {
	ind.mu.Lock()
	ind.onDisconnect = nil
	if ind.stopPoll != nil {
		close(ind.stopPoll)
		ind.stopPoll = nil
	}
	if ind.handle != nil {
		C.la_mac_indicator_hide_mt(ind.handle)
	}
	ind.mu.Unlock()
}

func (ind *darwinIndicator) Close() {
	ind.Hide()
	ind.mu.Lock()
	if ind.handle != nil {
		C.la_mac_indicator_close_mt(ind.handle)
		ind.handle = nil
		ind.windowID.Store(0)
	}
	ind.mu.Unlock()
}

// --- WallpaperController ---

type darwinWallpaper struct {
	mu     sync.Mutex
	handle unsafe.Pointer
}

func (w *darwinWallpaper) Supported() bool { return true }

func (w *darwinWallpaper) Hide() error {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.handle == nil {
		w.handle = C.la_mac_wallpaper_open_mt()
	}
	if w.handle == nil || C.la_mac_wallpaper_hide_mt(w.handle) != 0 {
		return errors.New("darwin: failed to hide desktop wallpaper")
	}
	return nil
}

func (w *darwinWallpaper) Restore() error {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.handle != nil {
		C.la_mac_wallpaper_restore_mt(w.handle)
	}
	return nil
}

func (w *darwinWallpaper) Close() {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.handle != nil {
		C.la_mac_wallpaper_close_mt(w.handle)
		w.handle = nil
	}
}

// --- DisplayModeController (CoreGraphics Display Configuration) ---

type darwinDisplayModes struct {
	displayID uint32
	changed   bool
	mu        sync.Mutex
	catalogID uint32
	seq       uint32
	modes     []protocol.ResolutionMode
	origMode  *protocol.ResolutionMode
}

func (dm *darwinDisplayModes) SelectMonitor(index int) error {
	var left, top, primary C.int32_t
	var width, height C.uint32_t
	display := uint32(C.la_capture_display_info(C.uint32_t(max(0, index)), &left, &top, &width, &height, &primary))
	if display == 0 {
		return fmt.Errorf("darwin: display index %d unavailable", index)
	}
	dm.mu.Lock()
	defer dm.mu.Unlock()
	dm.displayID = display
	dm.modes, dm.origMode, dm.changed = nil, nil, false
	return nil
}

func (dm *darwinDisplayModes) Supported() bool { return true }

func (dm *darwinDisplayModes) CatalogWire() (string, error) {
	dm.mu.Lock()
	defer dm.mu.Unlock()
	dm.seq++
	return dm.catalogWireLocked(dm.seq)
}

func (dm *darwinDisplayModes) catalogWireLocked(seq uint32) (string, error) {
	if seq == 0 {
		dm.seq++
		seq = dm.seq
	} else {
		dm.seq = seq
	}

	var raw [64]C.LAMacDisplayMode
	n := int(C.la_mac_list_display_modes(C.uint32_t(dm.displayID), &raw[0], 64))
	if n <= 0 {
		return "", errors.New("darwin: no display modes available")
	}
	modes := make([]protocol.ResolutionMode, 0, n)
	var selected uint32
	for i := 0; i < n; i++ {
		m := protocol.ResolutionMode{
			Width:          uint32(raw[i].width),
			Height:         uint32(raw[i].height),
			PhysicalWidth:  uint32(raw[i].pixel_width),
			PhysicalHeight: uint32(raw[i].pixel_height),
		}
		if raw[i].is_current != 0 {
			selected = uint32(len(modes) + 1)
			if dm.origMode == nil {
				orig := m
				dm.origMode = &orig
			}
		}
		modes = append(modes, m)
	}
	dm.catalogID++
	dm.modes = modes
	return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{
		Kind:      protocol.ResMsgCatalog,
		Sequence:  seq,
		CatalogID: dm.catalogID,
		Selected:  selected,
		Modes:     modes,
	})
}

func (dm *darwinDisplayModes) ApplyWire(setPayload string) (string, error) {
	msg, err := protocol.DecodeResolutionMessage(setPayload)
	if err != nil {
		return "", err
	}
	if msg.Kind == protocol.ResMsgList {
		dm.mu.Lock()
		defer dm.mu.Unlock()
		return dm.catalogWireLocked(msg.Sequence)
	}
	if msg.Kind != protocol.ResMsgSet {
		return "", errors.New("darwin: expected resolution set command")
	}

	dm.mu.Lock()
	defer dm.mu.Unlock()
	if msg.CatalogID != dm.catalogID || msg.Selected == 0 || int(msg.Selected) > len(dm.modes) {
		return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{
			Kind:     protocol.ResMsgError,
			Sequence: msg.Sequence,
		})
	}
	target := dm.modes[msg.Selected-1]
	if C.la_mac_apply_display_mode(C.uint32_t(dm.displayID), C.uint32_t(target.Width), C.uint32_t(target.Height),
		C.uint32_t(target.PhysicalWidth), C.uint32_t(target.PhysicalHeight)) != 0 {
		return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{
			Kind:     protocol.ResMsgError,
			Sequence: msg.Sequence,
		})
	}
	dm.changed = true
	return dm.catalogWireLocked(msg.Sequence)
}

func (dm *darwinDisplayModes) Restore() {
	dm.mu.Lock()
	defer dm.mu.Unlock()
	orig := dm.origMode
	if orig != nil && dm.changed {
		C.la_mac_apply_display_mode(C.uint32_t(dm.displayID), C.uint32_t(orig.Width), C.uint32_t(orig.Height),
			C.uint32_t(orig.PhysicalWidth), C.uint32_t(orig.PhysicalHeight))
	}
	dm.origMode, dm.changed = nil, false
}

func (dm *darwinDisplayModes) DesktopLayout() (uint32, uint32) {
	dm.mu.Lock()
	disp := dm.displayID
	dm.mu.Unlock()
	var h, inset C.uint32_t
	if C.la_mac_display_layout(C.uint32_t(disp), &h, &inset) != 0 {
		return 0, 0
	}
	return uint32(h), uint32(inset)
}

// --- PermissionsChecker (macOS TCC Preflight + System Settings Deep Links) ---

type darwinPermissions struct {
	screenRequested atomic.Bool
	accessRequested atomic.Bool
}

func (p *darwinPermissions) State() settings.PermissionsState {
	screen := C.la_capture_permission(0) != 0
	access := C.la_input_permission(0) != 0
	fda := C.la_full_disk_permission() == 1
	devCtrl := int(C.la_mac_os_major_version()) >= 27
	return settings.PermissionsState{
		ScreenRecording:       screen,
		Accessibility:         access,
		FullDiskAccess:        fda,
		UseDeviceControlTitle: devCtrl,
		LegacyScreenTitle:     int(C.la_mac_os_major_version()) < 14,
	}
}

func (p *darwinPermissions) NeedsBanner() bool {
	st := p.State()
	return !st.ScreenRecording || !st.Accessibility || !st.FullDiskAccess
}

// OpenSystemPane opens the permission page requested by the user.
// Each initial native request owns navigation through its own system dialog.
func (p *darwinPermissions) OpenSystemPane(kind string) {
	switch kind {
	case "accessibility":
		openPermissionPane(C.la_input_permission(0) != 0, &p.accessRequested,
			func() { C.la_input_permission(1) },
			func() { C.la_open_permission_settings(0) })
	case "screen":
		openPermissionPane(C.la_capture_permission(0) != 0, &p.screenRequested,
			func() { C.la_capture_permission(1) },
			func() { C.la_open_permission_settings(1) })
	case "fulldisk":
		// A denied protected-file open can create a disabled FDA entry on macOS
		// versions supporting it. The probe never reads the file contents.
		C.la_full_disk_permission()
		C.la_open_permission_settings(2)
	}
}
