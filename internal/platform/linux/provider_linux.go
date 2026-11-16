//go:build linux

package linux

/*
#cgo CFLAGS: -I${SRCDIR}/../../../native/linux
#cgo LDFLAGS: -ldl

#include <stdlib.h>
#include "linux_dl.h"
*/
import "C"

import (
	"context"
	"errors"
	"fmt"
	"os"
	"strings"
	"sync"
	"time"
	"unsafe"

	"fyne.io/fyne/v2"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/platform"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/session"
	"github.com/LetsAssistProject/letsassist/internal/ui/viewer"
)

func init() {
	platform.RegisterOSProvider(func() (platform.Provider, error) {
		return NewProvider(), nil
	})
}

// Provider implements platform.Provider on Linux (Wayland Portal/PipeWire + X11 XShm/XFixes/XTest/XRandR).
type Provider struct {
	mu           sync.Mutex
	sharedCap    *linuxDesktopSession
	indicator    *linuxIndicator
	displayModes *linuxDisplayModes
}

func NewProvider() *Provider {
	C.la_lnx_init()
	p := &Provider{}
	p.indicator = &linuxIndicator{}
	p.displayModes = &linuxDisplayModes{provider: p, catalogID: 1}
	return p
}

func (p *Provider) Name() string {
	if isWaylandPreferred() {
		return "linux-wayland-portal-vaapi"
	}
	return "linux-x11-xshm-vaapi"
}

func isWaylandPreferred() bool {
	if strings.EqualFold(os.Getenv("LETSASSIST_LINUX_BACKEND"), "x11") {
		return false
	}
	return os.Getenv("WAYLAND_DISPLAY") != "" || strings.EqualFold(os.Getenv("XDG_SESSION_TYPE"), "wayland")
}

func (p *Provider) ensureSession() (*linuxDesktopSession, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.sharedCap != nil {
		return p.sharedCap, nil
	}
	s, err := openLinuxDesktopSession(p.indicator)
	if err != nil {
		return nil, err
	}
	p.sharedCap = s
	return s, nil
}

func (p *Provider) SupportedEncodeProfiles() []protocol.VideoCodecProfile {
	var out []protocol.VideoCodecProfile
	var errBuf [256]C.char
	if C.la_lnx_probe_h264(&errBuf[0], 256) != 0 {
		out = append(out, protocol.CodecProfileH264Hardware)
	}
	if C.la_lnx_software_codecs() != 0 || len(out) == 0 {
		out = append(out, protocol.CodecProfileH264Software)
	}
	if C.la_lnx_probe_hevc(&errBuf[0], 256) != 0 {
		out = append(out, protocol.CodecProfileHEVCHardware)
	}
	return out
}

func (p *Provider) SupportedDecodeProfiles() []protocol.VideoCodecProfile {
	return []protocol.VideoCodecProfile{
		protocol.CodecProfileH264Hardware,
		protocol.CodecProfileH264Software,
		protocol.CodecProfileHEVCHardware,
		protocol.CodecProfileHEVCSoftware,
	}
}

func (p *Provider) NewCapturer() (media.ScreenCapturer, error) {
	s, err := p.ensureSession()
	if err != nil {
		return nil, err
	}
	return &linuxCapturer{sess: s}, nil
}

func (p *Provider) NewEncoder(profile protocol.VideoCodecProfile) (media.VideoEncoder, error) {
	return &linuxEncoder{profile: profile}, nil
}

func (p *Provider) NewDecoder(profile protocol.VideoCodecProfile) (media.VideoDecoder, error) {
	return &linuxDecoder{profile: profile}, nil
}

func (p *Provider) NewInputInjector() session.InputInjector {
	return &linuxInputInjector{provider: p}
}

func (p *Provider) NewClipboard(app fyne.App) session.TextClipboard {
	return platform.NewFyneTextClipboard(app)
}

func (p *Provider) Indicator() platform.SessionIndicator         { return p.indicator }
func (p *Provider) Wallpaper() platform.WallpaperController      { return platform.NoopWallpaper{} }
func (p *Provider) DisplayModes() platform.DisplayModeController { return p.displayModes }
func (p *Provider) Privileges() platform.PrivilegeManager        { return platform.NoopPrivileges{} }
func (p *Provider) Permissions() platform.PermissionsChecker     { return platform.NoopPermissions{} }

func (p *Provider) TryWrapZeroCopyPresenter(fallback media.VideoPresenter) media.VideoPresenter {
	if C.la_lnx_has_video_lib() == 0 {
		return fallback
	}
	return viewer.NewGLInteropVideoPresenter(&linuxGPUInterop{}, fallback)
}

func (p *Provider) Close() error {
	p.indicator.Close()
	p.displayModes.Restore()
	p.mu.Lock()
	if p.sharedCap != nil {
		p.sharedCap.close()
		p.sharedCap = nil
	}
	p.mu.Unlock()
	return nil
}

// --- Shared Wayland / X11 Desktop Session (Capture + Cursor + Input) ---

type linuxDesktopSession struct {
	mu        sync.Mutex
	isWayland bool
	wlHandle  unsafe.Pointer
	x11Handle unsafe.Pointer
	indicator *linuxIndicator
	buf       []byte
	lastSeq   int64
}

func openLinuxDesktopSession(ind *linuxIndicator) (*linuxDesktopSession, error) {
	if isWaylandPreferred() {
		wl := C.la_lnx_wayland_open(60)
		if wl != nil {
			// Wait up to 15s for Portal authorization / PipeWire stream readiness
			deadline := time.Now().Add(15 * time.Second)
			var errBuf [256]C.char
			for time.Now().Before(deadline) {
				st := int(C.la_lnx_wayland_state(wl, &errBuf[0], 256))
				if st == 1 {
					_ = C.la_lnx_wayland_main_window_control(wl)
					return &linuxDesktopSession{
						isWayland: true,
						wlHandle:  wl,
						indicator: ind,
					}, nil
				}
				if st < 0 {
					break
				}
				time.Sleep(50 * time.Millisecond)
			}
			C.la_lnx_wayland_close(wl)
		}
	}

	// Native X11 session or automatic fallback when Wayland Portal is unavailable
	if C.la_lnx_x11_available() != 0 {
		x11 := C.la_lnx_x11_open()
		if x11 != nil {
			return &linuxDesktopSession{
				isWayland: false,
				x11Handle: x11,
				indicator: ind,
			}, nil
		}
	}
	return nil, errors.New("linux: neither Wayland Desktop Portal nor X11 display is available")
}

func (s *linuxDesktopSession) close() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.wlHandle != nil {
		C.la_lnx_wayland_close(s.wlHandle)
		s.wlHandle = nil
	}
	if s.x11Handle != nil {
		C.la_lnx_x11_close(s.x11Handle)
		s.x11Handle = nil
	}
}

type linuxCapturer struct {
	sess *linuxDesktopSession
}

func (c *linuxCapturer) Monitors() ([]media.MonitorInfo, error) {
	s := c.sess
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.isWayland {
		var l, t C.int32_t
		var w, h C.uint32_t
		if C.la_lnx_wayland_geometry(s.wlHandle, &l, &t, &w, &h) == 0 && w > 0 && h > 0 {
			return []media.MonitorInfo{{
				Index: 0, ID: "wayland-0", Name: "Wayland Portal Screen",
				X: int(l), Y: int(t), Width: int(w), Height: int(h), Scale: 1.0, RefreshHz: 60, Primary: true,
			}}, nil
		}
		return []media.MonitorInfo{{Index: 0, ID: "wayland-0", Name: "Wayland Portal Screen", Width: 1920, Height: 1080, Scale: 1.0, RefreshHz: 60, Primary: true}}, nil
	}

	var mons [16]C.LAX11Monitor
	n := int(C.la_lnx_x11_monitors(s.x11Handle, &mons[0], 16))
	if n <= 0 {
		return nil, errors.New("linux: no X11 monitors detected")
	}
	out := make([]media.MonitorInfo, 0, n)
	for i := 0; i < n; i++ {
		out = append(out, media.MonitorInfo{
			Index:     int(mons[i].index),
			ID:        fmt.Sprintf("x11-%d", mons[i].index),
			Name:      C.GoString(&mons[i].name[0]),
			X:         int(mons[i].x),
			Y:         int(mons[i].y),
			Width:     int(mons[i].width),
			Height:    int(mons[i].height),
			Scale:     1.0,
			RefreshHz: int(mons[i].refresh_hz),
			Primary:   mons[i].primary != 0,
		})
	}
	return out, nil
}

func (c *linuxCapturer) SelectMonitor(index int) error {
	s := c.sess
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.isWayland {
		return nil
	}
	if C.la_lnx_x11_select_monitor(s.x11Handle, C.int(index)) != 0 {
		return fmt.Errorf("linux: failed to select X11 monitor %d", index)
	}
	return nil
}

func decodeLinuxCursor(vals [11]C.uint32_t, px []byte) protocol.RemoteCursorState {
	cur := protocol.RemoteCursorState{
		Visible:  vals[0] != 0,
		NormX:    uint16(vals[1]),
		NormY:    uint16(vals[2]),
		Shape:    protocol.CursorShapeArrow,
		Width:    uint16(vals[3]),
		Height:   uint16(vals[4]),
		HotspotX: uint16(vals[5]),
		HotspotY: uint16(vals[6]),
	}
	iw, ih := uint16(vals[7]), uint16(vals[8])
	ihx, ihy := uint16(vals[9]), uint16(vals[10])
	nBytes := int(iw) * int(ih) * 4
	if iw > 0 && ih > 0 && nBytes <= len(px) {
		bgra := make([]byte, nBytes)
		copy(bgra, px[:nBytes])
		cur.ImageID = protocol.CursorImageFingerprint(iw, ih, ihx, ihy, bgra)
		cur.ImageWidth = iw
		cur.ImageHeight = ih
		cur.ImageHotX = ihx
		cur.ImageHotY = ihy
		cur.ImageBGRA = bgra
	}
	return cur
}

func (c *linuxCapturer) CaptureFrame(ctx context.Context) (*media.RawFrame, protocol.RemoteCursorState, bool, error) {
	if err := ctx.Err(); err != nil {
		return nil, protocol.RemoteCursorState{}, false, err
	}
	s := c.sess
	s.mu.Lock()
	defer s.mu.Unlock()

	const maxBytes = 4096 * 2304 * 4
	if len(s.buf) < maxBytes {
		s.buf = make([]byte, maxBytes)
	}

	var curVals [11]C.uint32_t
	var curPx [96 * 96 * 4]byte
	var cur protocol.RemoteCursorState

	if s.isWayland {
		if C.la_lnx_wayland_cursor(s.wlHandle, &curVals[0], unsafe.Pointer(&curPx[0]), C.uint32_t(len(curPx))) > 0 {
			cur = decodeLinuxCursor(curVals, curPx[:])
		}
		var w, h C.uint32_t
		var ts C.uint64_t
		seq := int64(C.la_lnx_wayland_frame(s.wlHandle, unsafe.Pointer(&s.buf[0]), C.uint64_t(len(s.buf)), &w, &h, &ts))
		if seq < 0 {
			return nil, cur, false, errors.New("linux: Wayland capture stream error")
		}
		if seq == 0 || seq == s.lastSeq || w < 2 || h < 2 {
			return nil, cur, false, nil
		}
		s.lastSeq = seq
		ew, eh := int(w)&^1, int(h)&^1
		stride := int(w) * 4
		needed := stride * eh
		bgra := make([]byte, needed)
		copy(bgra, s.buf[:needed])
		return &media.RawFrame{
			Width:       ew,
			Height:      eh,
			Format:      media.FormatBGRA,
			BGRA:        bgra,
			BGRAStride:  stride,
			TimestampMs: uint64(ts),
		}, cur, true, nil
	}

	if C.la_lnx_x11_cursor(s.x11Handle, &curVals[0], (*C.uint8_t)(unsafe.Pointer(&curPx[0])), C.uint32_t(len(curPx))) > 0 {
		cur = decodeLinuxCursor(curVals, curPx[:])
	}
	var w, h, stride C.uint32_t
	var pts C.uint64_t
	rc := int(C.la_lnx_x11_frame(s.x11Handle, (*C.uint8_t)(unsafe.Pointer(&s.buf[0])), C.uint64_t(len(s.buf)), &w, &h, &stride, &pts))
	if rc < 0 {
		return nil, cur, false, errors.New("linux: X11 frame capture failed")
	}
	if rc == 0 || w < 2 || h < 2 {
		return nil, cur, false, nil
	}
	needed := int(stride) * int(h)
	bgra := make([]byte, needed)
	copy(bgra, s.buf[:needed])
	return &media.RawFrame{
		Width:       int(w),
		Height:      int(h),
		Format:      media.FormatBGRA,
		BGRA:        bgra,
		BGRAStride:  int(stride),
		TimestampMs: uint64(pts),
	}, cur, true, nil
}

func (c *linuxCapturer) Close() error { return nil }

// --- VideoEncoder & VideoDecoder (VAAPI + libx264 via libletsassist_video.so) ---

type linuxEncoder struct {
	mu       sync.Mutex
	profile  protocol.VideoCodecProfile
	cfg      media.EncoderConfig
	handle   unsafe.Pointer
	hw       bool
	nv12Pack []byte
	packets  []*media.EncodedPacket
}

func (e *linuxEncoder) Profile() protocol.VideoCodecProfile { return e.profile }
func (e *linuxEncoder) IsHardware() bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.hw
}

func (e *linuxEncoder) Configure(cfg media.EncoderConfig) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle != nil {
		C.la_lnx_enc_close(e.handle)
		e.handle = nil
		e.packets = nil
	}
	w, h := cfg.Width&^1, cfg.Height&^1
	codec := C.uint32_t(0)
	if cfg.Codec == protocol.VideoCodecHEVC || e.profile == protocol.CodecProfileHEVCHardware || e.profile == protocol.CodecProfileHEVCSoftware {
		codec = 1
	}
	forceSW := C.int(0)
	if e.profile == protocol.CodecProfileH264Software || e.profile == protocol.CodecProfileHEVCSoftware {
		forceSW = 1
	}
	var handle unsafe.Pointer
	var errBuf [512]C.char
	rc := C.la_lnx_enc_open(codec, forceSW, C.uint32_t(w), C.uint32_t(h), C.uint32_t(cfg.FPS), C.uint32_t(cfg.BitrateBps), &handle, &errBuf[0], 512)
	if rc != 0 || handle == nil {
		return fmt.Errorf("linux: encoder open failed: %s", C.GoString(&errBuf[0]))
	}
	e.handle = handle
	e.cfg = cfg
	e.cfg.Width = w
	e.cfg.Height = h
	e.hw = forceSW == 0
	return nil
}

func (e *linuxEncoder) UpdateBitrate(bitrateBps uint32) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle == nil {
		return errors.New("linux: encoder closed")
	}
	rc := int(C.la_lnx_enc_bitrate(e.handle, C.uint32_t(bitrateBps)))
	if rc == -2 {
		cfg := e.cfg
		cfg.BitrateBps = bitrateBps
		C.la_lnx_enc_close(e.handle)
		e.handle = nil
		e.packets = nil
		var errBuf [512]C.char
		codec := C.uint32_t(cfg.Codec)
		forceSW := C.int(0)
		if !e.hw {
			forceSW = 1
		}
		if C.la_lnx_enc_open(codec, forceSW, C.uint32_t(cfg.Width), C.uint32_t(cfg.Height), C.uint32_t(cfg.FPS), C.uint32_t(bitrateBps), &e.handle, &errBuf[0], 512) != 0 {
			return fmt.Errorf("linux: encoder reopen on bitrate change failed: %s", C.GoString(&errBuf[0]))
		}
		e.cfg = cfg
		return nil
	}
	if rc < 0 {
		return errors.New("linux: bitrate update failed")
	}
	e.cfg.BitrateBps = bitrateBps
	return nil
}

func (e *linuxEncoder) Encode(frame *media.RawFrame, forceKeyFrame bool) (*media.EncodedPacket, error) {
	if frame == nil {
		return nil, errors.New("linux: nil frame")
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle == nil {
		return nil, errors.New("linux: encoder closed")
	}

	start := time.Now()
	fk := C.uint32_t(0)
	if forceKeyFrame {
		fk = 1
	}

	var send func() int32
	switch frame.Format {
	case media.FormatBGRA:
		send = func() int32 {
			return int32(C.la_lnx_enc_send_bgra(
				e.handle,
				(*C.uint8_t)(unsafe.Pointer(&frame.BGRA[0])),
				C.uint64_t(len(frame.BGRA)),
				C.uint32_t(frame.BGRAStride),
				C.int64_t(frame.TimestampMs),
				fk,
			))
		}
	case media.FormatNV12:
		w, h := e.cfg.Width, e.cfg.Height
		uvH := (h + 1) / 2
		packed := w * (h + uvH)
		if cap(e.nv12Pack) < packed {
			e.nv12Pack = make([]byte, packed)
		}
		buf := e.nv12Pack[:packed]
		for r := 0; r < h; r++ {
			copy(buf[r*w:(r+1)*w], frame.YPlane[r*frame.YStride:r*frame.YStride+w])
		}
		for r := 0; r < uvH; r++ {
			copy(buf[(h+r)*w:(h+r+1)*w], frame.UVPlane[r*frame.UVStride:r*frame.UVStride+w])
		}
		send = func() int32 {
			return int32(C.la_lnx_enc_send_nv12(
				e.handle,
				(*C.uint8_t)(unsafe.Pointer(&buf[0])),
				C.uint64_t(len(buf)),
				C.uint32_t(w),
				C.int64_t(frame.TimestampMs),
				fk,
			))
		}
	default:
		return nil, fmt.Errorf("linux: unsupported raw format %v", frame.Format)
	}
	if err := media.SubmitFFmpegFrame(send, func() error { return e.drainPackets(start) }); err != nil {
		return nil, fmt.Errorf("linux: %w", err)
	}
	if len(e.packets) == 0 {
		return nil, nil
	}
	packet := e.packets[0]
	e.packets[0] = nil
	e.packets = e.packets[1:]
	return packet, nil
}

func (e *linuxEncoder) TakeEncodedPackets() []*media.EncodedPacket {
	e.mu.Lock()
	defer e.mu.Unlock()
	packets := e.packets
	e.packets = nil
	return packets
}

func (e *linuxEncoder) drainPackets(start time.Time) error {
	for {
		var dataPtr *C.uint8_t
		var nBytes, isKey C.uint32_t
		var pts C.int64_t
		recvRC := int(C.la_lnx_enc_receive(e.handle, &dataPtr, &nBytes, &pts, &isKey))
		if recvRC < 0 {
			return errors.New("linux: encoder receive failed")
		}
		if recvRC > 0 || nBytes == 0 || dataPtr == nil {
			return nil
		}

		payload := C.GoBytes(unsafe.Pointer(dataPtr), C.int(nBytes))
		durMs := uint32(33)
		if e.cfg.FPS > 0 {
			durMs = 1000 / e.cfg.FPS
		}
		e.packets = append(e.packets, &media.EncodedPacket{
			Codec:          e.cfg.Codec,
			KeyFrame:       isKey != 0,
			Payload:        payload,
			Width:          e.cfg.Width,
			Height:         e.cfg.Height,
			TimestampMs:    uint64(pts),
			DurationMs:     durMs,
			EncodeDuration: time.Since(start),
			Hardware:       e.hw,
		})
	}
}

func (e *linuxEncoder) Close() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle != nil {
		C.la_lnx_enc_close(e.handle)
		e.handle = nil
		e.packets = nil
	}
	return nil
}

type linuxDecoder struct {
	mu      sync.Mutex
	profile protocol.VideoCodecProfile
	codec   protocol.VideoCodec
	handle  unsafe.Pointer
	hw      bool
}

func (d *linuxDecoder) Profile() protocol.VideoCodecProfile { return d.profile }
func (d *linuxDecoder) IsHardware() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.hw
}

func (d *linuxDecoder) Configure(cfg protocol.VideoEncoderConfiguration) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.handle != nil {
		C.la_lnx_dec_close(d.handle)
		d.handle = nil
	}
	preferHW := C.uint32_t(1)
	if d.profile == protocol.CodecProfileH264Software || d.profile == protocol.CodecProfileHEVCSoftware {
		preferHW = 0
	}
	var h unsafe.Pointer
	var errBuf [256]C.char
	if C.la_lnx_dec_open(C.uint32_t(cfg.Codec), C.uint32_t(cfg.Width), C.uint32_t(cfg.Height), preferHW, &h, &errBuf[0], 256) != 0 || h == nil {
		return fmt.Errorf("linux: decoder open failed: %s", C.GoString(&errBuf[0]))
	}
	d.handle = h
	d.codec = cfg.Codec
	d.hw = preferHW != 0
	return nil
}

func (d *linuxDecoder) Decode(msg protocol.VideoWireMessage) (*media.DecodedFrame, error) {
	if msg.MessageType != protocol.VideoMsgFrame || len(msg.Payload) == 0 {
		return nil, nil
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.handle == nil {
		return nil, errors.New("linux: decoder not configured")
	}

	if C.la_lnx_dec_send(d.handle, (*C.uint8_t)(unsafe.Pointer(&msg.Payload[0])), C.uint32_t(len(msg.Payload)), C.int64_t(msg.TimestampMs)) < 0 {
		return nil, errors.New("linux: decoder send failed")
	}

	var surface unsafe.Pointer
	var pxPtr *C.uint8_t
	var w, h, stride, isHW C.uint32_t
	var pts C.int64_t
	rc := int(C.la_lnx_dec_receive_surface(d.handle, &surface, &pxPtr, &w, &h, &stride, &pts, &isHW))
	if rc < 0 {
		return nil, errors.New("linux: decoder receive failed")
	}
	if rc == 0 {
		return nil, nil
	}
	d.hw = isHW != 0
	width, height := int(w), int(h)

	if surface != nil {
		return &media.DecodedFrame{
			Width:       width,
			Height:      height,
			TimestampMs: uint64(pts),
			Codec:       d.codec,
			Hardware:    true,
			GPUHandle:   uintptr(surface),
			ReleaseFn: func() {
				C.la_lnx_surface_release(surface)
			},
		}, nil
	}

	if pxPtr == nil {
		return nil, nil
	}
	srcBGRA := unsafe.Slice((*byte)(unsafe.Pointer(pxPtr)), int(stride)*height)
	rgba := make([]byte, width*height*4)
	for y := 0; y < height; y++ {
		sRow := srcBGRA[y*int(stride) : y*int(stride)+width*4]
		dRow := rgba[y*width*4 : (y+1)*width*4]
		for x := 0; x < width; x++ {
			dRow[x*4+0] = sRow[x*4+2]
			dRow[x*4+1] = sRow[x*4+1]
			dRow[x*4+2] = sRow[x*4+0]
			dRow[x*4+3] = sRow[x*4+3]
		}
	}
	return &media.DecodedFrame{
		Width:       width,
		Height:      height,
		Format:      media.FormatRGBA,
		RGBA:        rgba,
		RGBAStride:  width * 4,
		TimestampMs: uint64(pts),
		Codec:       d.codec,
		Hardware:    d.hw,
	}, nil
}

func (d *linuxDecoder) Close() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.handle != nil {
		C.la_lnx_dec_close(d.handle)
		d.handle = nil
	}
	return nil
}

type linuxGPUInterop struct{}

func (g *linuxGPUInterop) PresentGPUSurface(_ uintptr, _, _ int) bool { return false }

func (g *linuxGPUInterop) MaterializeGPUSurfaceRGBA(gpuHandle uintptr, width, height int, dstRGBA []byte, dstStride int) bool {
	if gpuHandle == 0 || width <= 0 || height <= 0 || len(dstRGBA) == 0 {
		return false
	}
	return C.la_lnx_surface_rgba(
		unsafe.Pointer(gpuHandle),
		C.uint32_t(width), C.uint32_t(height),
		(*C.uint8_t)(unsafe.Pointer(&dstRGBA[0])),
		C.uint32_t(len(dstRGBA)), C.uint32_t(dstStride),
	) == 0
}

func (g *linuxGPUInterop) Close() {}

// --- InputInjector (Wayland Portal / libei or X11 XTest) ---

type linuxInputInjector struct {
	provider *Provider
	mu       sync.Mutex
	enabled  bool
}

func (in *linuxInputInjector) SetEnabled(enabled bool) {
	in.mu.Lock()
	in.enabled = enabled
	in.mu.Unlock()

	s, err := in.provider.ensureSession()
	if err != nil {
		return
	}
	en := C.int(0)
	if enabled {
		en = 1
	}
	s.mu.Lock()
	if s.isWayland {
		C.la_lnx_wayland_control(s.wlHandle, en)
	} else {
		C.la_lnx_x11_control_enable(s.x11Handle, en)
	}
	s.mu.Unlock()
}

func (in *linuxInputInjector) Inject(ev protocol.RemoteInputEvent) error {
	in.mu.Lock()
	en := in.enabled
	in.mu.Unlock()
	if !en {
		return nil
	}
	s, err := in.provider.ensureSession()
	if err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()

	kind := C.uint32_t(ev.Kind)
	if s.isWayland {
		if C.la_lnx_wayland_inject(s.wlHandle, kind, C.uint32_t(ev.Action), C.uint32_t(ev.Button),
			C.uint32_t(ev.NormX), C.uint32_t(ev.NormY), C.int32_t(ev.WheelDelta),
			C.uint32_t(ev.HIDUsagePage), C.uint32_t(ev.HIDUsageID), C.uint32_t(ev.CodePoint)) < 0 {
			return errors.New("linux: Wayland input injection rejected")
		}
		return nil
	}

	if ev.Kind == protocol.InputKindMouseMove || ev.Kind == protocol.InputKindMouseButton || ev.Kind == protocol.InputKindMouseWheel {
		if C.la_lnx_x11_local_mouse_override(s.x11Handle) != 0 {
			if s.indicator != nil {
				s.indicator.fireLocalMouseOverride()
			}
			return nil
		}
	}
	if C.la_lnx_x11_inject(s.x11Handle, kind, C.uint32_t(ev.Action), C.uint32_t(ev.Button),
		C.uint32_t(ev.NormX), C.uint32_t(ev.NormY), C.int32_t(ev.WheelDelta),
		C.uint32_t(ev.HIDUsagePage), C.uint32_t(ev.HIDUsageID), C.uint32_t(ev.CodePoint)) < 0 {
		return errors.New("linux: X11 input injection failed")
	}
	return nil
}

// --- SessionIndicator (Xlib + XShape Click-Through Border & Banner) ---

type linuxIndicator struct {
	mu          sync.Mutex
	handle      unsafe.Pointer
	paused      bool
	onPause     func()
	onMouseOver func()
	stopPoll    chan struct{}
}

func (ind *linuxIndicator) Show(onPauseToggle func()) error {
	ind.mu.Lock()
	if ind.handle == nil {
		ind.handle = C.la_lnx_x11_indicator_open()
	}
	ind.paused = false
	ind.onPause = onPauseToggle
	ind.refreshLocked()
	if ind.handle != nil && ind.stopPoll == nil {
		ch := make(chan struct{})
		ind.stopPoll = ch
		go ind.pollLoop(ch)
	}
	ind.mu.Unlock()
	return nil
}

func (ind *linuxIndicator) refreshLocked() {
	if ind.handle == nil {
		return
	}
	p := C.int(0)
	if ind.paused {
		p = 1
	}
	capStr := platform.SessionIndicatorCaption(ind.paused)
	cs := C.CString(capStr)
	C.la_lnx_x11_indicator_show(ind.handle, 0, p, cs)
	C.free(unsafe.Pointer(cs))
}

func (ind *linuxIndicator) pollLoop(stopCh <-chan struct{}) {
	t := time.NewTicker(80 * time.Millisecond)
	defer t.Stop()
	for {
		select {
		case <-stopCh:
			return
		case <-t.C:
			ind.mu.Lock()
			h := ind.handle
			toggle := ind.onPause
			ind.mu.Unlock()
			if h != nil && C.la_lnx_x11_indicator_poll_click(h) != 0 && toggle != nil {
				toggle()
			}
		}
	}
}

func (ind *linuxIndicator) SetPaused(paused bool) {
	ind.mu.Lock()
	if ind.stopPoll != nil {
		ind.paused = paused
		ind.refreshLocked()
	}
	ind.mu.Unlock()
}

func (ind *linuxIndicator) SetOnLocalMouseOverride(fn func()) {
	ind.mu.Lock()
	ind.onMouseOver = fn
	ind.mu.Unlock()
}

func (ind *linuxIndicator) fireLocalMouseOverride() {
	ind.mu.Lock()
	fn := ind.onMouseOver
	ind.mu.Unlock()
	if fn != nil {
		fn()
	}
}

func (ind *linuxIndicator) Hide() {
	ind.mu.Lock()
	if ind.stopPoll != nil {
		close(ind.stopPoll)
		ind.stopPoll = nil
	}
	if ind.handle != nil {
		C.la_lnx_x11_indicator_hide(ind.handle)
	}
	ind.mu.Unlock()
}

func (ind *linuxIndicator) Close() {
	ind.Hide()
	ind.mu.Lock()
	if ind.handle != nil {
		C.la_lnx_x11_indicator_close(ind.handle)
		ind.handle = nil
	}
	ind.mu.Unlock()
}

// --- DisplayModeController (XRandR on X11) ---

type linuxDisplayModes struct {
	provider  *Provider
	mu        sync.Mutex
	catalogID uint32
	seq       uint32
	modes     []protocol.ResolutionMode
	origMode  *protocol.ResolutionMode
}

func (dm *linuxDisplayModes) Supported() bool {
	return !isWaylandPreferred() && C.la_lnx_x11_available() != 0
}

func (dm *linuxDisplayModes) CatalogWire() (string, error) {
	s, err := dm.provider.ensureSession()
	if err != nil || s.isWayland {
		return "", errors.New("linux: XRandR display mode switching requires X11")
	}
	dm.mu.Lock()
	defer dm.mu.Unlock()
	dm.seq++
	return dm.catalogWireLocked(s, dm.seq)
}

func (dm *linuxDisplayModes) catalogWireLocked(s *linuxDesktopSession, seq uint32) (string, error) {
	if seq == 0 {
		dm.seq++
		seq = dm.seq
	} else {
		dm.seq = seq
	}

	var raw [64]C.LAX11DisplayMode
	s.mu.Lock()
	n := int(C.la_lnx_x11_list_modes(s.x11Handle, &raw[0], 64))
	s.mu.Unlock()
	if n <= 0 {
		return "", errors.New("linux: no XRandR modes available")
	}
	modes := make([]protocol.ResolutionMode, 0, n)
	var selected uint32
	for i := 0; i < n; i++ {
		m := protocol.ResolutionMode{
			Width:          uint32(raw[i].width),
			Height:         uint32(raw[i].height),
			PhysicalWidth:  uint32(raw[i].width),
			PhysicalHeight: uint32(raw[i].height),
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

func (dm *linuxDisplayModes) ApplyWire(setPayload string) (string, error) {
	msg, err := protocol.DecodeResolutionMessage(setPayload)
	if err != nil {
		return "", err
	}
	if msg.Kind == protocol.ResMsgList {
		s, err := dm.provider.ensureSession()
		if err != nil || s.isWayland {
			return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{Kind: protocol.ResMsgError, Sequence: msg.Sequence})
		}
		dm.mu.Lock()
		defer dm.mu.Unlock()
		return dm.catalogWireLocked(s, msg.Sequence)
	}
	if msg.Kind != protocol.ResMsgSet {
		return "", errors.New("linux: expected resolution set command")
	}
	s, err := dm.provider.ensureSession()
	if err != nil || s.isWayland {
		return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{Kind: protocol.ResMsgError, Sequence: msg.Sequence})
	}
	dm.mu.Lock()
	if msg.CatalogID != dm.catalogID || msg.Selected == 0 || int(msg.Selected) > len(dm.modes) {
		dm.mu.Unlock()
		return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{Kind: protocol.ResMsgError, Sequence: msg.Sequence})
	}
	target := dm.modes[msg.Selected-1]
	dm.mu.Unlock()

	s.mu.Lock()
	rc := int(C.la_lnx_x11_apply_mode(s.x11Handle, C.uint32_t(target.Width), C.uint32_t(target.Height)))
	s.mu.Unlock()
	if rc != 0 {
		return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{Kind: protocol.ResMsgError, Sequence: msg.Sequence})
	}
	dm.mu.Lock()
	defer dm.mu.Unlock()
	return dm.catalogWireLocked(s, msg.Sequence)
}

func (dm *linuxDisplayModes) Restore() {
	dm.mu.Lock()
	orig := dm.origMode
	dm.origMode = nil
	dm.mu.Unlock()
	if orig == nil {
		return
	}
	if s, err := dm.provider.ensureSession(); err == nil && !s.isWayland {
		s.mu.Lock()
		C.la_lnx_x11_apply_mode(s.x11Handle, C.uint32_t(orig.Width), C.uint32_t(orig.Height))
		s.mu.Unlock()
	}
}
