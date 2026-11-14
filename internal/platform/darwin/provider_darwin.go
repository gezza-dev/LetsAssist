//go:build darwin

package darwin

/*
#cgo CFLAGS: -fobjc-arc -fblocks -mmacosx-version-min=13.0 -I${SRCDIR}/../../../native/macos -Wno-deprecated-declarations
#cgo LDFLAGS: -framework ScreenCaptureKit -framework VideoToolbox -framework CoreMedia -framework CoreVideo -framework CoreGraphics -framework ApplicationServices -framework AppKit -framework Foundation -framework IOSurface -framework CoreImage -framework Metal -framework QuartzCore

#include <stdlib.h>
#include "darwin_bridge.h"
*/
import "C"

import (
	"context"
	"errors"
	"fmt"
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
	"github.com/LetsAssistProject/letsassist/internal/ui/viewer"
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

func (p *Provider) SupportedEncodeProfiles() []protocol.VideoCodecProfile {
	profiles := []protocol.VideoCodecProfile{
		protocol.CodecProfileH264Hardware,
		protocol.CodecProfileH264Software,
		protocol.CodecProfileHEVCHardware,
		protocol.CodecProfileHEVCSoftware,
	}
	return profiles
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
		indicator: p.indicator,
	}, nil
}

func (p *Provider) NewEncoder(profile protocol.VideoCodecProfile) (media.VideoEncoder, error) {
	return &darwinEncoder{profile: profile}, nil
}

func (p *Provider) NewDecoder(profile protocol.VideoCodecProfile) (media.VideoDecoder, error) {
	return &darwinDecoder{profile: profile}, nil
}

func (p *Provider) NewInputInjector() session.InputInjector {
	return newDarwinInputInjector(p.indicator)
}

func (p *Provider) NewClipboard(app fyne.App) session.TextClipboard {
	return platform.NewFyneTextClipboard(app)
}

func (p *Provider) Indicator() platform.SessionIndicator         { return p.indicator }
func (p *Provider) Wallpaper() platform.WallpaperController      { return p.wallpaper }
func (p *Provider) DisplayModes() platform.DisplayModeController { return p.displayModes }
func (p *Provider) Privileges() platform.PrivilegeManager        { return platform.NoopPrivileges{} }
func (p *Provider) Permissions() platform.PermissionsChecker     { return p.permissions }

func (p *Provider) TryWrapZeroCopyPresenter(_ fyne.Window, fallback media.VideoPresenter) media.VideoPresenter {
	return viewer.NewGLInteropVideoPresenter(&darwinGPUInterop{}, fallback)
}

func (p *Provider) Close() error {
	p.indicator.Close()
	p.wallpaper.Close()
	p.displayModes.Restore()
	return nil
}

// --- ScreenCapturer (ScreenCaptureKit + NSCursor) ---

type darwinCapturer struct {
	mu          sync.Mutex
	indicator   *darwinIndicator
	handle      unsafe.Pointer
	monitorIdx  int
	displayID   uint32
	lastCursorH uint64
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
		C.la_capture_close(c.handle)
		c.handle = nil
	}
	c.monitorIdx = index
	c.displayID = dispID
	return c.openStreamLocked()
}

func (c *darwinCapturer) openStreamLocked() error {
	if c.displayID == 0 {
		var left, top, primary C.int32_t
		var w, h C.uint32_t
		c.displayID = uint32(C.la_capture_display_info(0, &left, &top, &w, &h, &primary))
		if c.displayID == 0 {
			return errors.New("darwin: primary display unavailable")
		}
	}
	var excluded C.uint32_t
	if c.indicator != nil {
		excluded = C.uint32_t(c.indicator.WindowID())
	}
	var errBuf [512]C.char
	var h unsafe.Pointer
	rc := C.la_capture_open_surface(C.uint32_t(c.displayID), 60, 0, excluded, 2560, 1600, &h, &errBuf[0], 512)
	if rc != 0 || h == nil {
		return fmt.Errorf("darwin: ScreenCaptureKit open failed: %s", C.GoString(&errBuf[0]))
	}
	c.handle = h
	return nil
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

func (c *darwinCapturer) CaptureFrame(ctx context.Context) (*media.RawFrame, protocol.RemoteCursorState, bool, error) {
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

	cur := c.sampleCursorLocked()

	var surface unsafe.Pointer
	var w, h, idle C.uint32_t
	var ts C.uint64_t
	var errBuf [256]C.char
	rc := C.la_capture_surface_acquire(c.handle, &surface, &w, &h, &ts, &idle, &errBuf[0], 256)
	if rc == 1 || surface == nil {
		// No new desktop pixels since last acquire (static desktop).
		return nil, cur, false, nil
	}
	if rc < 0 {
		return nil, cur, false, fmt.Errorf("darwin: surface acquire failed: %s", C.GoString(&errBuf[0]))
	}

	width := int(w) &^ 1
	height := int(h) &^ 1
	if width < 2 || height < 2 {
		C.la_capture_surface_release(surface)
		return nil, cur, false, nil
	}

	// Prefer direct NV12 plane extraction from ScreenCaptureKit's CVPixelBuffer; fall back to BGRA if needed.
	yBuf := make([]byte, width*height)
	uvBuf := make([]byte, width*((height+1)/2))
	var yStride, uvStride C.int
	var outW, outH C.uint32_t
	if C.la_mac_cvbuf_copy_nv12(surface,
		(*C.uint8_t)(unsafe.Pointer(&yBuf[0])), C.int(len(yBuf)), &yStride,
		(*C.uint8_t)(unsafe.Pointer(&uvBuf[0])), C.int(len(uvBuf)), &uvStride,
		&outW, &outH) == 0 {
		rf := &media.RawFrame{
			Width:       width,
			Height:      height,
			Format:      media.FormatNV12,
			YPlane:      yBuf,
			UVPlane:     uvBuf,
			YStride:     int(yStride),
			UVStride:    int(uvStride),
			TimestampMs: uint64(ts),
			GPUHandle:   uintptr(surface),
			ReleaseFn: func() {
				C.la_capture_surface_release(surface)
			},
		}
		return rf, cur, true, nil
	}

	stride := width * 4
	bgra := make([]byte, stride*height)
	if C.la_capture_surface_bgra(surface, unsafe.Pointer(&bgra[0]), C.uint64_t(len(bgra)), C.uint32_t(stride), &errBuf[0], 256) != 0 {
		C.la_capture_surface_release(surface)
		return nil, cur, false, fmt.Errorf("darwin: surface readback failed: %s", C.GoString(&errBuf[0]))
	}
	rf := &media.RawFrame{
		Width:       width,
		Height:      height,
		Format:      media.FormatBGRA,
		BGRA:        bgra,
		BGRAStride:  stride,
		TimestampMs: uint64(ts),
		GPUHandle:   uintptr(surface),
		ReleaseFn: func() {
			C.la_capture_surface_release(surface)
		},
	}
	return rf, cur, true, nil
}

func (c *darwinCapturer) Close() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.handle != nil {
		C.la_capture_close(c.handle)
		c.handle = nil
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
}

func (e *darwinEncoder) Profile() protocol.VideoCodecProfile { return e.profile }
func (e *darwinEncoder) IsHardware() bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.hw
}

func (e *darwinEncoder) Configure(cfg media.EncoderConfig) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle != nil {
		C.la_vt_enc_close(e.handle)
		e.handle = nil
	}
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
	return nil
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

	start := time.Now()
	var outPtr *C.uint8_t
	var outLen C.uint32_t
	var outKey C.int
	var errBuf [256]C.char
	fk := C.int(0)
	if forceKeyFrame {
		fk = 1
	}

	var rc C.int
	switch frame.Format {
	case media.FormatNV12:
		if len(frame.YPlane) == 0 || len(frame.UVPlane) == 0 {
			return nil, errors.New("darwin: empty NV12 planes")
		}
		rc = C.la_vt_enc_encode_nv12(
			e.handle,
			(*C.uint8_t)(unsafe.Pointer(&frame.YPlane[0])), C.int(frame.YStride),
			(*C.uint8_t)(unsafe.Pointer(&frame.UVPlane[0])), C.int(frame.UVStride),
			C.uint32_t(e.cfg.Width), C.uint32_t(e.cfg.Height),
			C.int64_t(frame.TimestampMs), fk,
			&outPtr, &outLen, &outKey, &errBuf[0], 256,
		)
	case media.FormatBGRA:
		if len(frame.BGRA) == 0 {
			return nil, errors.New("darwin: empty BGRA plane")
		}
		rc = C.la_vt_enc_encode_bgra(
			e.handle,
			(*C.uint8_t)(unsafe.Pointer(&frame.BGRA[0])), C.int(frame.BGRAStride),
			C.uint32_t(e.cfg.Width), C.uint32_t(e.cfg.Height),
			C.int64_t(frame.TimestampMs), fk,
			&outPtr, &outLen, &outKey, &errBuf[0], 256,
		)
	default:
		return nil, fmt.Errorf("darwin: unsupported raw format %v", frame.Format)
	}

	if rc < 0 {
		return nil, fmt.Errorf("darwin: encode failed: %s", C.GoString(&errBuf[0]))
	}
	if rc > 0 || outLen == 0 || outPtr == nil {
		return nil, nil
	}

	payload := C.GoBytes(unsafe.Pointer(outPtr), C.int(outLen))
	codec := protocol.VideoCodecH264
	if e.cfg.Codec == protocol.VideoCodecHEVC || e.profile == protocol.CodecProfileHEVCHardware || e.profile == protocol.CodecProfileHEVCSoftware {
		codec = protocol.VideoCodecHEVC
	}
	durMs := uint32(33)
	if e.cfg.FPS > 0 {
		durMs = 1000 / e.cfg.FPS
	}
	return &media.EncodedPacket{
		Codec:          codec,
		KeyFrame:       outKey != 0,
		Payload:        payload,
		Width:          e.cfg.Width,
		Height:         e.cfg.Height,
		TimestampMs:    frame.TimestampMs,
		DurationMs:     durMs,
		EncodeDuration: time.Since(start),
		Hardware:       e.hw,
	}, nil
}

func (e *darwinEncoder) Close() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle != nil {
		C.la_vt_enc_close(e.handle)
		e.handle = nil
	}
	return nil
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

	// Extract NV12 planes so Stage 1 fallback is always ready while keeping CVPixelBuffer alive as GPUHandle for Stage 2.
	yPlane := make([]byte, w*h)
	uvPlane := make([]byte, w*((h+1)/2))
	var yStride, uvStride C.int
	var cw, ch C.uint32_t
	_ = C.la_mac_cvbuf_copy_nv12(
		pb,
		(*C.uint8_t)(unsafe.Pointer(&yPlane[0])), C.int(len(yPlane)), &yStride,
		(*C.uint8_t)(unsafe.Pointer(&uvPlane[0])), C.int(len(uvPlane)), &uvStride,
		&cw, &ch,
	)

	return &media.DecodedFrame{
		Width:       w,
		Height:      h,
		Format:      media.FormatNV12,
		YPlane:      yPlane,
		UVPlane:     uvPlane,
		YStride:     int(yStride),
		UVStride:    int(uvStride),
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

type darwinGPUInterop struct{}

func (g *darwinGPUInterop) PresentGPUSurface(_ uintptr, _, _ int) bool {
	// Fyne owns the NSWindow OpenGL/Metal view; return false to trigger GPU-accelerated CoreImage
	// RGBA materialization into the ring buffer or Stage 1 SIMD presentation cleanly.
	return false
}

func (g *darwinGPUInterop) MaterializeGPUSurfaceRGBA(gpuHandle uintptr, width, height int, dstRGBA []byte, dstStride int) bool {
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

func (g *darwinGPUInterop) Close() {}

// --- InputInjector (CGEvent + 500ms Physical Local Mouse Override) ---

type darwinInputInjector struct {
	mu        sync.Mutex
	handle    unsafe.Pointer
	enabled   bool
	indicator *darwinIndicator
}

func newDarwinInputInjector(ind *darwinIndicator) *darwinInputInjector {
	var w, h C.uint32_t
	disp := C.la_capture_display(0, &w, &h)
	return &darwinInputInjector{
		handle:    C.la_input_open(disp),
		indicator: ind,
	}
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
	if ev.Kind == protocol.InputKindMouseMove || ev.Kind == protocol.InputKindMouseButton || ev.Kind == protocol.InputKindMouseWheel {
		if float64(C.la_mac_seconds_since_local_mouse()) < 0.500 {
			if in.indicator != nil {
				in.indicator.fireLocalMouseOverride()
			}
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
	peerName     string
	paused       bool
	onPause      func() bool
	onDisconnect func()
	onMouseOver  func()
	stopPoll     chan struct{}
}

func (ind *darwinIndicator) WindowID() uint32 {
	return ind.windowID.Load()
}

func (ind *darwinIndicator) Show(peerName string, onPauseToggle func() bool, onDisconnect func()) error {
	ind.mu.Lock()
	if ind.handle == nil {
		var wid C.uint32_t
		ind.handle = C.la_mac_indicator_open_mt(&wid)
		ind.windowID.Store(uint32(wid))
	}
	ind.peerName = peerName
	ind.paused = false
	ind.onPause = onPauseToggle
	ind.onDisconnect = onDisconnect
	ind.refreshBannerLocked()

	if ind.stopPoll == nil {
		stopCh := make(chan struct{})
		ind.stopPoll = stopCh
		go ind.pollLoop(stopCh)
	}
	ind.mu.Unlock()
	return nil
}

func (ind *darwinIndicator) refreshBannerLocked() {
	if ind.handle == nil {
		return
	}
	status := "Active"
	susp := C.int(0)
	if ind.paused {
		status = "Paused"
		susp = 1
	}
	caption := fmt.Sprintf("LetsAssist — %s (%s) • Click to stop", ind.peerName, status)
	cs := C.CString(caption)
	wid := uint32(C.la_mac_indicator_update_mt(ind.handle, 0, susp, cs, 1))
	C.free(unsafe.Pointer(cs))
	if wid != 0 {
		ind.windowID.Store(wid)
	}
}

func (ind *darwinIndicator) pollLoop(stopCh <-chan struct{}) {
	ticker := time.NewTicker(100 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-stopCh:
			return
		case <-ticker.C:
			if C.la_mac_indicator_poll_clicked() != 0 {
				ind.mu.Lock()
				disc := ind.onDisconnect
				ind.mu.Unlock()
				if disc != nil {
					disc()
				}
			}
		}
	}
}

func (ind *darwinIndicator) SetPaused(paused bool) {
	ind.mu.Lock()
	ind.paused = paused
	ind.refreshBannerLocked()
	ind.mu.Unlock()
}

func (ind *darwinIndicator) SetOnLocalMouseOverride(fn func()) {
	ind.mu.Lock()
	ind.onMouseOver = fn
	ind.mu.Unlock()
}

func (ind *darwinIndicator) fireLocalMouseOverride() {
	ind.mu.Lock()
	fn := ind.onMouseOver
	ind.mu.Unlock()
	if fn != nil {
		fn()
	}
}

func (ind *darwinIndicator) Hide() {
	ind.mu.Lock()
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
	mu        sync.Mutex
	catalogID uint32
	seq       uint32
	modes     []protocol.ResolutionMode
	origMode  *protocol.ResolutionMode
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
	n := int(C.la_mac_list_display_modes(0, &raw[0], 64))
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
	if msg.CatalogID != dm.catalogID || msg.Selected == 0 || int(msg.Selected) > len(dm.modes) {
		dm.mu.Unlock()
		return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{
			Kind:     protocol.ResMsgError,
			Sequence: msg.Sequence,
		})
	}
	target := dm.modes[msg.Selected-1]
	dm.mu.Unlock()

	if C.la_mac_apply_display_mode(0, C.uint32_t(target.Width), C.uint32_t(target.Height),
		C.uint32_t(target.PhysicalWidth), C.uint32_t(target.PhysicalHeight)) != 0 {
		return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{
			Kind:     protocol.ResMsgError,
			Sequence: msg.Sequence,
		})
	}
	dm.mu.Lock()
	defer dm.mu.Unlock()
	return dm.catalogWireLocked(msg.Sequence)
}

func (dm *darwinDisplayModes) Restore() {
	dm.mu.Lock()
	orig := dm.origMode
	dm.origMode = nil
	dm.mu.Unlock()
	if orig != nil {
		C.la_mac_apply_display_mode(0, C.uint32_t(orig.Width), C.uint32_t(orig.Height),
			C.uint32_t(orig.PhysicalWidth), C.uint32_t(orig.PhysicalHeight))
	}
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
	}
}

func (p *darwinPermissions) NeedsBanner() bool {
	st := p.State()
	return !st.ScreenRecording || !st.Accessibility || !st.FullDiskAccess
}

func (p *darwinPermissions) OpenSystemPane(kind string) {
	switch kind {
	case "accessibility":
		// Request AX prompt once on explicit click so macOS registers this exact .app bundle in System Settings.
		if C.la_input_permission(0) == 0 && p.accessRequested.CompareAndSwap(false, true) {
			C.la_input_permission(1)
		}
		C.la_open_permission_settings(0)
	case "screen":
		// Screen Recording requires Apple's explicit request once to populate this .app bundle in System Settings.
		if C.la_capture_permission(0) == 0 && p.screenRequested.CompareAndSwap(false, true) {
			C.la_capture_permission(1)
		}
		C.la_open_permission_settings(1)
	case "fulldisk":
		C.la_open_permission_settings(2)
	}
}
