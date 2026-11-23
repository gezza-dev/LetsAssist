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
	"log"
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
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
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
	portalMu     sync.Mutex
	sharedCap    *linuxDesktopSession
	indicator    *linuxIndicator
	wallpaper    *linuxWallpaper
	displayModes *linuxDisplayModes
}

func NewProvider() *Provider {
	C.la_lnx_init()
	p := &Provider{}
	p.indicator = &linuxIndicator{provider: p}
	p.wallpaper = &linuxWallpaper{provider: p}
	p.displayModes = &linuxDisplayModes{provider: p, catalogID: 1}
	return p
}

func (p *Provider) Name() string {
	if isWaylandPreferred() {
		return "linux-wayland-portal"
	}
	return "linux-x11-xshm"
}

func isWaylandPreferred() bool {
	if strings.EqualFold(os.Getenv("LETSASSIST_LINUX_BACKEND"), "x11") {
		return false
	}
	return os.Getenv("WAYLAND_DISPLAY") != "" || strings.EqualFold(os.Getenv("XDG_SESSION_TYPE"), "wayland")
}

func (*Provider) RequiresDesktopConsent() bool { return isWaylandPreferred() }

// PrepareDesktopSession opens the Wayland portal while its parent is visible.
// Subsequent capture, input and clipboard operations share that grant.
func (p *Provider) PrepareDesktopSession(ctx context.Context, parent fyne.Window) error {
	return p.PrepareDesktopSessionWithCursor(ctx, parent, true)
}

// PrepareDesktopSessionWithCursor opens the Wayland portal requesting separate
// PipeWire cursor metadata only when the peer supports remote cursor rendering.
func (p *Provider) PrepareDesktopSessionWithCursor(ctx context.Context, parent fyne.Window, cursorMetadata bool) error {
	if !p.RequiresDesktopConsent() {
		return nil
	}
	p.portalMu.Lock()
	defer p.portalMu.Unlock()
	if err := ctx.Err(); err != nil {
		return err
	}
	p.mu.Lock()
	prepared := p.sharedCap != nil
	p.mu.Unlock()
	if prepared {
		return nil
	}
	var windowID string
	var release func()
	fyne.DoAndWait(func() {
		if ctx.Err() == nil {
			windowID, release = portalParentWindow(parent)
		}
	})
	if release != nil {
		defer fyne.Do(release)
	}
	shortcutDesc := ""
	if !hasPhysicalEscapeKeyboard() {
		shortcutDesc = i18n.T("End the remote session")
	}
	s, err := openWaylandDesktopSession(ctx, windowID, desktopNamed("GNOME"), cursorMetadata, shortcutDesc)
	if err != nil {
		return err
	}
	p.mu.Lock()
	p.sharedCap = s
	p.mu.Unlock()
	return nil
}

func (p *Provider) ensureSession() (*linuxDesktopSession, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.sharedCap != nil {
		return p.sharedCap, nil
	}
	if p.RequiresDesktopConsent() {
		return nil, errors.New("linux: Wayland desktop sharing has not been authorized")
	}
	s, err := openX11DesktopSession()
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
	if C.la_lnx_software_codecs() != 0 {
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
func (p *Provider) Wallpaper() platform.WallpaperController      { return p.wallpaper }
func (p *Provider) DisplayModes() platform.DisplayModeController { return p.displayModes }
func (p *Provider) Privileges() platform.PrivilegeManager        { return platform.NoopPrivileges{} }
func (p *Provider) Permissions() platform.PermissionsChecker     { return platform.NoopPermissions{} }

func (p *Provider) TryWrapZeroCopyPresenter(fallback media.VideoPresenter) media.VideoPresenter {
	if C.la_lnx_has_video_lib() == 0 {
		return fallback
	}
	if C.la_lnx_has_gpu_presenter() != 0 {
		return newLinuxVideoPresenter(fallback)
	}
	return viewer.NewGLInteropVideoPresenter(&linuxGPUInterop{}, fallback)
}

func (p *Provider) Close() error {
	p.indicator.Close()
	p.displayModes.Restore()
	p.EndDesktopSession()
	return p.wallpaper.Restore()
}

func (p *Provider) EndDesktopSession() {
	p.portalMu.Lock()
	defer p.portalMu.Unlock()
	p.mu.Lock()
	if p.sharedCap != nil {
		p.sharedCap.close()
		p.sharedCap = nil
	}
	p.mu.Unlock()
}

// --- Shared Wayland / X11 Desktop Session (Capture + Cursor + Input) ---

type linuxDesktopSession struct {
	mu        sync.Mutex
	isWayland bool
	wlHandle  unsafe.Pointer
	x11Handle unsafe.Pointer
	buf       []byte
	monitor   int
	events    linuxCaptureEvents
}

func openWaylandDesktopSession(ctx context.Context, parent string, notifyRelative bool, cursorMetadata bool, shortcutDesc string) (*linuxDesktopSession, error) {
	ctx, cancel := context.WithTimeout(ctx, 190*time.Second)
	defer cancel()
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	windowID := C.CString(parent)
	defer C.free(unsafe.Pointer(windowID))
	var cShortcutDesc *C.char
	if shortcutDesc != "" {
		cShortcutDesc = C.CString(shortcutDesc)
		defer C.free(unsafe.Pointer(cShortcutDesc))
	}
	var cNotifyRelative C.int
	if notifyRelative {
		cNotifyRelative = 1
	}
	var cCursorMetadata C.int
	if cursorMetadata {
		cCursorMetadata = 1
	}
	wl := C.la_lnx_wayland_open(windowID, 60, cNotifyRelative, cCursorMetadata, cShortcutDesc)
	if wl == nil {
		return nil, errors.New("linux: Wayland desktop portal capture is unavailable")
	}
	ticker := time.NewTicker(50 * time.Millisecond)
	defer ticker.Stop()
	var errBuf [256]C.char
	for {
		select {
		case <-ctx.Done():
			C.la_lnx_wayland_close(wl)
			return nil, fmt.Errorf("linux: Wayland desktop sharing: %w", ctx.Err())
		case <-ticker.C:
			switch st := C.la_lnx_wayland_state(wl, &errBuf[0], 256); {
			case st == 1:
				_ = C.la_lnx_wayland_main_window_control(wl)
				return &linuxDesktopSession{isWayland: true, wlHandle: wl}, nil
			case st < 0:
				detail := C.GoString(&errBuf[0])
				C.la_lnx_wayland_close(wl)
				if detail == "" {
					detail = "the portal closed the session"
				}
				return nil, fmt.Errorf("linux: Wayland desktop sharing: %s", detail)
			}
		}
	}
}

func openX11DesktopSession() (*linuxDesktopSession, error) {
	if C.la_lnx_x11_available() != 0 {
		x11 := C.la_lnx_x11_open()
		if x11 != nil {
			return &linuxDesktopSession{
				isWayland: false,
				x11Handle: x11,
			}, nil
		}
	}
	return nil, errors.New("linux: X11 capture is unavailable")
}

func (s *linuxDesktopSession) captureRegion() (screenRegion, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.isWayland && s.wlHandle != nil {
		var x, y C.int32_t
		var w, h C.uint32_t
		if C.la_lnx_wayland_geometry(s.wlHandle, &x, &y, &w, &h) == 0 {
			return screenRegion{int(x), int(y), int(w), int(h)}, nil
		}
	} else if s.x11Handle != nil {
		var monitors [16]C.LAX11Monitor
		n := int(C.la_lnx_x11_monitors(s.x11Handle, &monitors[0], C.int(len(monitors))))
		for i := 0; i < n; i++ {
			m := monitors[i]
			if int(m.index) == s.monitor {
				return screenRegion{int(m.x), int(m.y), int(m.width), int(m.height)}, nil
			}
		}
	}
	return screenRegion{}, errors.New("linux: shared monitor geometry is unavailable")
}

func (s *linuxDesktopSession) shortcutTrigger() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.isWayland || s.wlHandle == nil {
		return ""
	}
	var buf [128]C.char
	if C.la_lnx_wayland_shortcut_trigger(s.wlHandle, &buf[0], C.uint32_t(len(buf))) == 0 {
		return ""
	}
	return C.GoString(&buf[0])
}

func (s *linuxDesktopSession) pollShortcut() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.isWayland || s.wlHandle == nil {
		return false
	}
	return C.la_lnx_wayland_shortcut_poll(s.wlHandle) != 0
}

func (s *linuxDesktopSession) showNotification(summary, body, actionLabel string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.isWayland || s.wlHandle == nil {
		return false
	}
	cSummary := C.CString(summary)
	defer C.free(unsafe.Pointer(cSummary))
	cBody := C.CString(body)
	defer C.free(unsafe.Pointer(cBody))
	cAction := C.CString(actionLabel)
	defer C.free(unsafe.Pointer(cAction))
	return C.la_lnx_wayland_notification_show(s.wlHandle, cSummary, cBody, cAction) == 0
}

func (s *linuxDesktopSession) hideNotification() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.isWayland || s.wlHandle == nil {
		return
	}
	C.la_lnx_wayland_notification_hide(s.wlHandle)
}

func (s *linuxDesktopSession) pollNotificationDisconnect() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.isWayland || s.wlHandle == nil {
		return false
	}
	return C.la_lnx_wayland_notification_poll(s.wlHandle) != 0
}

func (s *linuxDesktopSession) close() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.wlHandle != nil {
		s.stopCaptureEvents()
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
	s.monitor = index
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

func (c *linuxCapturer) SampleCursor() protocol.RemoteCursorState {
	s := c.sess
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.sampleCursorLocked()
}

func (s *linuxDesktopSession) sampleCursorLocked() protocol.RemoteCursorState {
	var curVals [11]C.uint32_t
	var curPx [96 * 96 * 4]byte
	var rc C.int
	if s.isWayland {
		if s.wlHandle != nil {
			rc = C.la_lnx_wayland_cursor(s.wlHandle, &curVals[0], unsafe.Pointer(&curPx[0]), C.uint32_t(len(curPx)))
		}
	} else if s.x11Handle != nil {
		rc = C.la_lnx_x11_cursor(s.x11Handle, &curVals[0], (*C.uint8_t)(unsafe.Pointer(&curPx[0])), C.uint32_t(len(curPx)))
	}
	if rc > 0 {
		return decodeLinuxCursor(curVals, curPx[:])
	}
	return protocol.RemoteCursorState{}
}

func (c *linuxCapturer) CaptureFrame(ctx context.Context) (*media.RawFrame, protocol.RemoteCursorState, bool, error) {
	return c.captureFrame(ctx, true)
}

func (c *linuxCapturer) CaptureVideoFrame(ctx context.Context) (*media.RawFrame, bool, error) {
	frame, _, changed, err := c.captureFrame(ctx, false)
	return frame, changed, err
}

func (c *linuxCapturer) captureFrame(ctx context.Context, includeCursor bool) (*media.RawFrame, protocol.RemoteCursorState, bool, error) {
	if err := ctx.Err(); err != nil {
		return nil, protocol.RemoteCursorState{}, false, err
	}
	s := c.sess
	s.mu.Lock()
	defer s.mu.Unlock()

	var cur protocol.RemoteCursorState
	if includeCursor {
		cur = s.sampleCursorLocked()
	}

	if s.isWayland {
		if s.wlHandle == nil {
			return nil, cur, false, fmt.Errorf("linux: Wayland capture is closed: %w", media.ErrCaptureStopped)
		}
		var w, h C.uint32_t
		var ts C.uint64_t
		if image := C.la_lnx_wayland_take_dmabuf(s.wlHandle, &w, &h, &ts); image != 0 {
			return &media.RawFrame{
				Width:       int(w) &^ 1,
				Height:      int(h) &^ 1,
				Format:      media.FormatBGRA,
				TimestampMs: uint64(ts),
				GPUHandle:   uintptr(image),
				ReleaseFn:   func() { C.la_lnx_wayland_release_dmabuf(image) },
			}, cur, true, nil
		}
		frame, err := readWaylandFrame(func(dst []byte) (int64, uint32, uint32, uint64) {
			n := C.la_lnx_wayland_frame(s.wlHandle, unsafe.Pointer(unsafe.SliceData(dst)), C.uint64_t(len(dst)), &w, &h, &ts)
			return int64(n), uint32(w), uint32(h), uint64(ts)
		})
		return frame, cur, frame != nil, err
	}

	const maxBytes = 4096 * 2304 * 4
	if len(s.buf) < maxBytes {
		s.buf = make([]byte, maxBytes)
	}
	var w, h, stride C.uint32_t
	var pts C.uint64_t
	rc := int(C.la_lnx_x11_frame(s.x11Handle, (*C.uint8_t)(unsafe.Pointer(&s.buf[0])), C.uint64_t(len(s.buf)), &w, &h, &stride, &pts))
	if rc < 0 {
		return nil, cur, false, fmt.Errorf("linux: X11 frame capture failed: %w", media.ErrCaptureStopped)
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

func readWaylandFrame(read func([]byte) (int64, uint32, uint32, uint64)) (*media.RawFrame, error) {
	var pixels []byte
	// A size query leaves the frame pending. A larger frame can arrive before
	// the copy, in which case the ABI reports its size without consuming it.
	for attempt := 0; attempt < 3; attempt++ {
		n, width, height, timestamp := read(pixels)
		if n < 0 {
			return nil, fmt.Errorf("linux: Wayland capture stream error: %w", media.ErrCaptureStopped)
		}
		if n == 0 {
			return nil, nil
		}
		if width < 2 || height < 2 || width > 8192 || height > 8192 ||
			n > 128*1024*1024 || int64(width)*int64(height)*4 != n {
			return nil, errors.New("linux: invalid Wayland frame size")
		}
		if n > int64(len(pixels)) {
			pixels = make([]byte, int(n))
			continue
		}
		return &media.RawFrame{
			Width:       int(width) &^ 1,
			Height:      int(height) &^ 1,
			Format:      media.FormatBGRA,
			BGRA:        pixels[:n],
			BGRAStride:  int(width) * 4,
			TimestampMs: timestamp,
		}, nil
	}
	return nil, nil
}

func (c *linuxCapturer) Close() error { return nil }

// The portal stream renegotiates its format in place. Mark the capture as
// restartable so the sender drops old surface references at a mode change.
func (c *linuxCapturer) RestartCapture() error { return nil }

// --- VideoEncoder & VideoDecoder (FFmpeg via libletsassist_video.so) ---

type linuxEncoder struct {
	mu            sync.Mutex
	forceBGRAKey  bool
	profile       protocol.VideoCodecProfile
	cfg           media.EncoderConfig
	handle        unsafe.Pointer
	hw            bool
	nv12Pack      []byte
	packets       []*media.EncodedPacket
	retainedFrame *media.RawFrame
	retainedNV12  []byte
	retainedW     int
	retainedH     int
}

func (e *linuxEncoder) clearRetainedLocked() {
	e.retainedFrame = nil
	e.retainedNV12 = nil
	e.retainedW = 0
	e.retainedH = 0
}

func (e *linuxEncoder) snapshotRetainedLocked() {
	if e.handle == nil || e.retainedFrame == nil || len(e.retainedNV12) > 0 {
		return
	}
	var w, h C.uint32_t
	if C.la_lnx_enc_snapshot_nv12(e.handle, nil, 0, &w, &h) != -2 || w < 2 || h < 2 {
		return
	}
	stride := (int(w) + 1) &^ 1
	needed := stride * (int(h) + (int(h)+1)/2)
	buf := make([]byte, needed)
	if C.la_lnx_enc_snapshot_nv12(e.handle, (*C.uint8_t)(unsafe.Pointer(unsafe.SliceData(buf))), C.uint64_t(len(buf)), &w, &h) == 0 {
		e.retainedNV12 = buf
		e.retainedW = int(w)
		e.retainedH = int(h)
	}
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
		e.snapshotRetainedLocked()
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
	log.Printf("linux: video encoder %s", C.GoString(C.la_lnx_enc_name(handle)))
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
		e.snapshotRetainedLocked()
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
	if frame == nil || frame.Width <= 0 || frame.Height <= 0 || frame.Width > 8192 || frame.Height > 8192 {
		return nil, errors.New("linux: invalid encoder frame dimensions")
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle == nil {
		return nil, errors.New("linux: encoder closed")
	}

	start := time.Now()
	fk := C.uint32_t(0)
	if forceKeyFrame || e.forceBGRAKey {
		fk = 1
	}

	wasDMA := false
	releaseDMA := false
	var send func() int32
	switch {
	case frame == e.retainedFrame:
		wasDMA = true
		if len(e.retainedNV12) > 0 && e.retainedW >= 2 && e.retainedH >= 2 {
			stride := (e.retainedW + 1) &^ 1
			send = func() int32 {
				data := (*C.uint8_t)(unsafe.Pointer(unsafe.SliceData(e.retainedNV12)))
				size, pitch, pts := C.uint64_t(len(e.retainedNV12)), C.uint32_t(stride), C.int64_t(frame.TimestampMs)
				if e.retainedW == e.cfg.Width && e.retainedH == e.cfg.Height {
					return int32(C.la_lnx_enc_send_nv12(e.handle, data, size, pitch, pts, fk))
				}
				return int32(C.la_lnx_enc_send_resized(e.handle, data, size, pitch, C.uint32_t(e.retainedW), C.uint32_t(e.retainedH), pts, fk, 1))
			}
		} else {
			send = func() int32 {
				status := C.la_lnx_enc_resend_surface(e.handle, C.int64_t(frame.TimestampMs), fk)
				if status == C.LA_DMABUF_UNSUPPORTED {
					return 0
				}
				return int32(status)
			}
		}
	case frame.GPUHandle != 0:
		wasDMA = true
		if e.forceBGRAKey {
			return nil, nil
		}
		canResend := C.la_lnx_enc_has_surface_resend() != 0
		converted := false
		send = func() int32 {
			if converted {
				return int32(C.la_lnx_enc_resend_surface(e.handle, C.int64_t(frame.TimestampMs), fk))
			}
			image := C.uintptr_t(frame.GPUHandle)
			status := C.la_lnx_enc_send_dmabuf(e.handle, image, C.int64_t(frame.TimestampMs), fk)
			if status == C.LA_DMABUF_UNSUPPORTED {
				C.la_lnx_wayland_dmabuf_fallback(image)
				e.forceBGRAKey = true
				// The capture stream will reconnect in shared-memory mode.
				// Let the worker drain any packets from a previous submit.
				return 0
			}
			if canResend && (status == 0 || status == 1) {
				converted = true
				releaseDMA = true
			}
			return int32(status)
		}
	case frame.Format == media.FormatBGRA:
		if len(frame.BGRA) == 0 && frame.BGRAStride == 0 {
			return nil, nil
		}
		if frame.BGRAStride < frame.Width*4 || len(frame.BGRA)/frame.BGRAStride < frame.Height {
			return nil, errors.New("linux: invalid BGRA frame storage")
		}
		send = func() int32 {
			return e.sendPixels(frame, frame.BGRA, frame.BGRAStride, fk, false)
		}
	case frame.Format == media.FormatNV12:
		w, h := frame.Width, frame.Height
		uvH := (h + 1) / 2
		stride := (w + 1) &^ 1
		if frame.YStride < w || frame.UVStride < stride ||
			len(frame.YPlane) < w || (len(frame.YPlane)-w)/frame.YStride < h-1 ||
			len(frame.UVPlane) < stride || (len(frame.UVPlane)-stride)/frame.UVStride < uvH-1 {
			return nil, errors.New("linux: invalid NV12 frame storage")
		}
		packed := stride * (h + uvH)
		if cap(e.nv12Pack) < packed {
			e.nv12Pack = make([]byte, packed)
		}
		buf := e.nv12Pack[:packed]
		for r := 0; r < h; r++ {
			copy(buf[r*stride:r*stride+w], frame.YPlane[r*frame.YStride:r*frame.YStride+w])
		}
		for r := 0; r < uvH; r++ {
			copy(buf[(h+r)*stride:(h+r+1)*stride], frame.UVPlane[r*frame.UVStride:r*frame.UVStride+stride])
		}
		send = func() int32 {
			return e.sendPixels(frame, buf, stride, fk, true)
		}
	default:
		return nil, fmt.Errorf("linux: unsupported raw format %v", frame.Format)
	}
	if err := media.SubmitFFmpegFrame(send, func() error { return e.drainPackets(start) }); err != nil {
		return nil, fmt.Errorf("linux: %w", err)
	}
	if releaseDMA {
		// Return the PipeWire DMA-BUF lease immediately now that the pixels live
		// in the encoder's own VAAPI surface, so KWin's 4-buffer pool is never
		// starved by LatestFrameEncoder's retained frame.
		e.clearRetainedLocked()
		e.retainedFrame = frame
		frame.GPUHandle = 0
		frame.Release()
	} else if !wasDMA {
		e.clearRetainedLocked()
		e.forceBGRAKey = false
	}
	if len(e.packets) == 0 {
		return nil, nil
	}
	packet := e.packets[0]
	e.packets[0] = nil
	e.packets = e.packets[1:]
	return packet, nil
}

func (e *linuxEncoder) sendPixels(frame *media.RawFrame, pixels []byte, stride int, key C.uint32_t, nv12 bool) int32 {
	data := (*C.uint8_t)(unsafe.Pointer(unsafe.SliceData(pixels)))
	size, pitch, pts := C.uint64_t(len(pixels)), C.uint32_t(stride), C.int64_t(frame.TimestampMs)
	if frame.Width == e.cfg.Width && frame.Height == e.cfg.Height {
		if nv12 {
			return int32(C.la_lnx_enc_send_nv12(e.handle, data, size, pitch, pts, key))
		}
		return int32(C.la_lnx_enc_send_bgra(e.handle, data, size, pitch, pts, key))
	}
	var isNV12 C.int
	if nv12 {
		isNV12 = 1
	}
	return int32(C.la_lnx_enc_send_resized(e.handle, data, size, pitch, C.uint32_t(frame.Width), C.uint32_t(frame.Height), pts, key, isNV12))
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
	e.clearRetainedLocked()
	if e.handle != nil {
		C.la_lnx_enc_close(e.handle)
		e.handle = nil
		e.packets = nil
	}
	return nil
}

type linuxDecoderBackend uint32

const (
	linuxDecodeSoftware linuxDecoderBackend = C.LA_LINUX_DECODER_SOFTWARE
	linuxDecodeVAAPI    linuxDecoderBackend = C.LA_LINUX_DECODER_VAAPI
	linuxDecodeNVDEC    linuxDecoderBackend = C.LA_LINUX_DECODER_NVDEC
)

func (b linuxDecoderBackend) String() string {
	switch b {
	case linuxDecodeNVDEC:
		return "NVDEC"
	case linuxDecodeVAAPI:
		return "VAAPI"
	default:
		return "software"
	}
}

type linuxDecoder struct {
	mu               sync.Mutex
	profile          protocol.VideoCodecProfile
	cfg              protocol.VideoEncoderConfiguration
	handle           unsafe.Pointer
	backend          linuxDecoderBackend
	softwareFallback bool
	waitKeyFrame     bool
}

func (d *linuxDecoder) Profile() protocol.VideoCodecProfile { return d.profile }
func (d *linuxDecoder) IsHardware() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.backend != linuxDecodeSoftware
}

func (d *linuxDecoder) Configure(cfg protocol.VideoEncoderConfiguration) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if cfg.Codec != d.cfg.Codec {
		d.softwareFallback = false
	}
	d.cfg = cfg
	d.waitKeyFrame = false
	if !d.softwareFallback && d.profile != protocol.CodecProfileH264Software && d.profile != protocol.CodecProfileHEVCSoftware {
		if err := d.openWithFallback(linuxDecodeNVDEC); err != nil {
			return err
		}
		d.softwareFallback = d.backend == linuxDecodeSoftware
		return nil
	}
	return d.open(linuxDecodeSoftware)
}

func (d *linuxDecoder) openWithFallback(backend linuxDecoderBackend) error {
	var openErr error
	for {
		err := d.open(backend)
		if err == nil {
			return nil
		}
		openErr = errors.Join(openErr, err)
		if backend == linuxDecodeSoftware {
			return openErr
		}
		backend--
	}
}

// open replaces the decoder while d.mu is held, keeping the negotiated codec.
func (d *linuxDecoder) open(backend linuxDecoderBackend) error {
	d.closeHandle()
	cfg := d.cfg
	var errBuf [256]C.char
	var handle unsafe.Pointer
	if C.la_lnx_dec_open(C.uint32_t(cfg.Codec), C.uint32_t(cfg.Width), C.uint32_t(cfg.Height), C.uint32_t(backend), &handle, &errBuf[0], 256) != 0 || handle == nil {
		return fmt.Errorf("linux: %s decoder open failed: %s", backend, C.GoString(&errBuf[0]))
	}
	d.handle = handle
	d.backend = backend
	log.Printf("linux: video decoder %s", backend)
	return nil
}

func (d *linuxDecoder) closeHandle() {
	if d.handle != nil {
		C.la_lnx_dec_close(d.handle)
		d.handle = nil
	}
	d.backend = linuxDecodeSoftware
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
	if d.waitKeyFrame && !msg.KeyFrame {
		return nil, nil
	}
	frame, err := d.decodePacket(msg)
	for err != nil && d.backend != linuxDecodeSoftware {
		if fallbackErr := d.openWithFallback(d.backend - 1); fallbackErr != nil {
			return nil, errors.Join(err, fallbackErr)
		}
		d.softwareFallback = d.backend == linuxDecodeSoftware
		d.waitKeyFrame = true
		if !msg.KeyFrame {
			return nil, fmt.Errorf("linux: switched to %s decoder, awaiting a keyframe: %w", d.backend, err)
		}
		frame, err = d.decodePacket(msg)
	}
	if err == nil {
		d.waitKeyFrame = false
	}
	return frame, err
}

func (d *linuxDecoder) drainFrames() (*media.DecodedFrame, error) {
	var latest *media.DecodedFrame
	for {
		frame, err := d.receiveFrame()
		if err != nil {
			if latest != nil {
				latest.Release()
			}
			return nil, err
		}
		if frame == nil {
			return latest, nil
		}
		if latest != nil {
			latest.Release()
		}
		latest = frame
	}
}

func (d *linuxDecoder) decodePacket(msg protocol.VideoWireMessage) (*media.DecodedFrame, error) {
	payload := (*C.uint8_t)(unsafe.Pointer(unsafe.SliceData(msg.Payload)))
	send := func() C.int {
		return C.la_lnx_dec_send(d.handle, payload, C.uint32_t(len(msg.Payload)), C.int64_t(msg.TimestampMs))
	}
	switch send() {
	case 0:
		return d.drainFrames()
	case 1: // FFmpeg has output to drain before it can accept the packet.
		drained, err := d.drainFrames()
		if err != nil {
			return nil, err
		}
		if send() != 0 {
			if drained != nil {
				drained.Release()
			}
			return nil, errors.New("linux: decoder packet retry failed")
		}
		latest, err := d.drainFrames()
		if err != nil {
			if drained != nil {
				drained.Release()
			}
			return nil, err
		}
		if latest != nil {
			if drained != nil {
				drained.Release()
			}
			return latest, nil
		}
		return drained, nil
	default:
		return nil, errors.New("linux: decoder send failed")
	}
}

func (d *linuxDecoder) receiveFrame() (*media.DecodedFrame, error) {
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
	width, height := int(w), int(h)
	var tsMs uint64
	if pts > 0 {
		tsMs = uint64(pts)
	}

	if surface != nil {
		return &media.DecodedFrame{
			Width:       width,
			Height:      height,
			TimestampMs: tsMs,
			Codec:       d.cfg.Codec,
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
		TimestampMs: tsMs,
		Codec:       d.cfg.Codec,
		Hardware:    isHW != 0,
	}, nil
}

func (d *linuxDecoder) Close() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.closeHandle()
	return nil
}

type linuxGPUInterop struct{}

func (g *linuxGPUInterop) PresentGPUSurface(_ uintptr, _, _ int) bool { return false }

func (g *linuxGPUInterop) MaterializeGPUSurfaceRGBA(gpuHandle uintptr, width, height int, dstRGBA []byte, dstStride int) bool {
	if gpuHandle == 0 || width <= 0 || height <= 0 || len(dstRGBA) == 0 {
		return false
	}
	return C.la_lnx_surface_rgba(
		C.uintptr_t(gpuHandle),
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

func (in *linuxInputInjector) CanGrantRemoteControl() (bool, string) {
	in.provider.mu.Lock()
	s := in.provider.sharedCap
	in.provider.mu.Unlock()
	if s == nil {
		var err error
		s, err = in.provider.ensureSession()
		if err != nil {
			return false, "Desktop sharing session is unavailable for remote input"
		}
	}
	s.mu.Lock()
	isWL := s.isWayland
	wlHandle := s.wlHandle
	s.mu.Unlock()
	if isWL {
		if wlHandle == nil || C.la_lnx_wayland_input_capabilities(wlHandle) == 0 {
			return false, "Remote keyboard and pointer control was not authorized in the Wayland portal"
		}
		if desktopNamed("KDE") && !in.provider.indicator.BannerActive() {
			return false, "A visible safety banner is required for remote control on KDE Wayland"
		}
	}
	return true, ""
}

func (in *linuxInputInjector) SetEnabled(enabled bool) {
	if enabled {
		if allowed, _ := in.CanGrantRemoteControl(); !allowed {
			in.mu.Lock()
			in.enabled = false
			in.mu.Unlock()
			return
		}
	}
	in.mu.Lock()
	in.enabled = enabled
	in.mu.Unlock()

	var s *linuxDesktopSession
	var err error
	if !enabled {
		in.provider.mu.Lock()
		s = in.provider.sharedCap
		in.provider.mu.Unlock()
		if s == nil {
			return
		}
	} else {
		s, err = in.provider.ensureSession()
		if err != nil {
			in.mu.Lock()
			in.enabled = false
			in.mu.Unlock()
			return
		}
	}
	en := C.int(0)
	if enabled {
		en = 1
	}
	var rc C.int
	s.mu.Lock()
	if s.isWayland {
		rc = C.la_lnx_wayland_control(s.wlHandle, en)
	} else {
		rc = C.la_lnx_x11_control_enable(s.x11Handle, en)
	}
	s.mu.Unlock()
	if enabled && rc != 0 {
		in.mu.Lock()
		in.enabled = false
		in.mu.Unlock()
	}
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
		isButtonRelease := ev.Kind == protocol.InputKindMouseButton && ev.Action == protocol.InputActionRelease
		if !isButtonRelease && C.la_lnx_x11_local_mouse_override(s.x11Handle) != 0 {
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

// --- DisplayModeController (KDE/GNOME on Wayland and XRandR on X11) ---

type linuxDisplayModes struct {
	provider   *Provider
	mu         sync.Mutex
	catalogID  uint32
	seq        uint32
	modes      []protocol.ResolutionMode
	origMode   *protocol.ResolutionMode
	x11Changed bool
	output     desktopOutput
	modeIDs    []string
	original   string
	applied    string
}

func (dm *linuxDisplayModes) Supported() bool {
	if !isWaylandPreferred() {
		return C.la_lnx_x11_available() != 0
	}
	outputs, err := queryDesktopOutputs()
	if err == nil {
		for _, output := range outputs {
			if modes, _ := output.catalog(); output.Connected && output.Enabled && len(modes) > 1 {
				return true
			}
		}
	}
	return false
}

func (dm *linuxDisplayModes) CatalogWire() (string, error) {
	s, err := dm.provider.ensureSession()
	if err != nil {
		return "", err
	}
	dm.mu.Lock()
	defer dm.mu.Unlock()
	return dm.catalogWireLocked(s, 0)
}

func (dm *linuxDisplayModes) catalogWireLocked(s *linuxDesktopSession, seq uint32) (string, error) {
	if seq == 0 {
		dm.seq++
		seq = dm.seq
	} else {
		dm.seq = seq
	}

	var modes []protocol.ResolutionMode
	var selected uint32
	if s.isWayland {
		if dm.output.Name == "" {
			region, err := s.captureRegion()
			if err != nil {
				return "", err
			}
			outputs, err := queryDesktopOutputs()
			if err != nil {
				return "", err
			}
			dm.output, err = findDesktopOutput(outputs, region)
			if err != nil {
				return "", err
			}
		}
		output, err := currentDesktopOutput(dm.output)
		if err != nil {
			return "", err
		}
		modes, dm.modeIDs = output.catalog()
		selected = 1
	} else {
		var raw [protocol.MaxResolutionModes]C.LAX11DisplayMode
		s.mu.Lock()
		n := int(C.la_lnx_x11_list_modes(s.x11Handle, &raw[0], C.int(len(raw))))
		s.mu.Unlock()
		for i := 0; i < n; i++ {
			m := protocol.ResolutionMode{Width: uint32(raw[i].width), Height: uint32(raw[i].height)}
			modes = append(modes, m)
			if raw[i].is_current != 0 {
				selected = uint32(len(modes))
				if dm.origMode == nil {
					dm.origMode = &m
				}
			}
		}
	}
	if len(modes) == 0 {
		return "", errors.New("linux: no display modes for the shared monitor")
	}
	dm.catalogID++
	dm.modes = modes
	return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{
		Kind: protocol.ResMsgCatalog, Sequence: seq, CatalogID: dm.catalogID, Selected: selected, Modes: modes,
	})
}

func (dm *linuxDisplayModes) ApplyWire(setPayload string) (string, error) {
	msg, err := protocol.DecodeResolutionMessage(setPayload)
	if err != nil {
		return "", err
	}
	s, err := dm.provider.ensureSession()
	if err != nil {
		return "", err
	}
	dm.mu.Lock()
	defer dm.mu.Unlock()
	if msg.Kind == protocol.ResMsgList {
		return dm.catalogWireLocked(s, msg.Sequence)
	}
	if msg.Kind != protocol.ResMsgSet || msg.CatalogID != dm.catalogID || msg.Selected == 0 ||
		int(msg.Selected) > len(dm.modes) {
		return "", errors.New("linux: display mode selection is stale")
	}

	if s.isWayland {
		if err := dm.applyWaylandMode(s, dm.modeIDs[msg.Selected-1]); err != nil {
			return "", err
		}
	} else {
		target := dm.modes[msg.Selected-1]
		s.mu.Lock()
		rc := C.la_lnx_x11_apply_mode(s.x11Handle, C.uint32_t(target.Width), C.uint32_t(target.Height))
		s.mu.Unlock()
		if rc != 0 {
			return "", errors.New("linux: XRandR could not change the resolution")
		}
		dm.x11Changed = true
	}
	return dm.catalogWireLocked(s, msg.Sequence)
}

func (s *linuxDesktopSession) updateGeometry(region screenRegion, mode protocol.ResolutionMode) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.wlHandle == nil || C.la_lnx_wayland_update_geometry(s.wlHandle, C.int32_t(region.X), C.int32_t(region.Y),
		C.uint32_t(region.Width), C.uint32_t(region.Height), C.uint32_t(mode.PhysicalWidth), C.uint32_t(mode.PhysicalHeight)) != 0 {
		return errors.New("linux: cannot update portal geometry while remote input is enabled or unavailable")
	}
	return nil
}

func (s *linuxDesktopSession) waitForGeometry() error {
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		s.mu.Lock()
		ready := C.int(-1)
		if s.wlHandle != nil {
			ready = C.la_lnx_wayland_geometry_ready(s.wlHandle)
		}
		s.mu.Unlock()
		if ready > 0 {
			return nil
		}
		if ready < 0 {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	return errors.New("linux: PipeWire did not deliver a frame in the selected mode")
}

func (dm *linuxDisplayModes) applyWaylandMode(s *linuxDesktopSession, id string) error {
	output, err := currentDesktopOutput(dm.output)
	if err != nil || output.CurrentModeID == id {
		return err
	}
	target, ok := output.mode(id)
	if !ok {
		return errors.New("linux: requested Wayland display mode is unavailable")
	}
	region := output.region(target)
	if err := s.updateGeometry(region, target); err != nil {
		return err
	}
	dm.provider.indicator.unmap()
	actual, applyErr := setDesktopMode(output, id)
	if applyErr != nil {
		actual, err = currentDesktopOutput(output)
		if err != nil {
			return errors.Join(applyErr, err)
		}
	}
	if actual.CurrentModeID == id {
		if dm.original == "" {
			dm.original = output.CurrentModeID
		}
		dm.applied = id
	}
	actualMode, ok := actual.mode(actual.CurrentModeID)
	if !ok {
		return errors.Join(applyErr, errors.New("linux: compositor returned an unsupported display mode"))
	}
	actualRegion := actual.region(actualMode)
	if actualRegion != region || actualMode != target {
		if err := s.updateGeometry(actualRegion, actualMode); err != nil {
			return errors.Join(applyErr, err)
		}
	}
	if err := s.waitForGeometry(); err != nil {
		return errors.Join(applyErr, err)
	}
	return errors.Join(applyErr, dm.provider.indicator.reposition(s, actualRegion))
}

func (dm *linuxDisplayModes) DesktopLayout() (uint32, uint32) {
	s, err := dm.provider.ensureSession()
	if err != nil {
		return 0, 0
	}
	region, err := s.captureRegion()
	if err != nil || region.Height <= 0 {
		return 0, 0
	}
	return uint32(region.Height), 0
}

func (dm *linuxDisplayModes) Restore() {
	dm.mu.Lock()
	defer dm.mu.Unlock()
	if dm.original != "" {
		if actual, err := currentDesktopOutput(dm.output); err == nil && actual.CurrentModeID == dm.applied {
			if _, err := setDesktopMode(actual, dm.original); err != nil {
				return
			}
		}
	}
	if dm.x11Changed && dm.origMode != nil {
		if s, err := dm.provider.ensureSession(); err == nil && !s.isWayland {
			s.mu.Lock()
			C.la_lnx_x11_apply_mode(s.x11Handle, C.uint32_t(dm.origMode.Width), C.uint32_t(dm.origMode.Height))
			s.mu.Unlock()
		}
	}
	dm.output, dm.original, dm.applied, dm.origMode, dm.x11Changed = desktopOutput{}, "", "", nil, false
	dm.modes, dm.modeIDs = nil, nil
}
