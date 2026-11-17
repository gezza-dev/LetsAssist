//go:build windows

package windows

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
	"unsafe"

	"fyne.io/fyne/v2"
	"golang.org/x/sys/windows"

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

var (
	user32   = windows.NewLazySystemDLL("user32.dll")
	gdi32    = windows.NewLazySystemDLL("gdi32.dll")
	kernel32 = windows.NewLazySystemDLL("kernel32.dll")

	procSendInput                   = user32.NewProc("SendInput")
	procGetSystemMetrics            = user32.NewProc("GetSystemMetrics")
	procSystemParametersInfoW       = user32.NewProc("SystemParametersInfoW")
	procEnumDisplaySettingsExW      = user32.NewProc("EnumDisplaySettingsExW")
	procChangeDisplaySettingsExW    = user32.NewProc("ChangeDisplaySettingsExW")
	procRegisterClassExW            = user32.NewProc("RegisterClassExW")
	procCreateWindowExW             = user32.NewProc("CreateWindowExW")
	procDefWindowProcW              = user32.NewProc("DefWindowProcW")
	procShowWindow                  = user32.NewProc("ShowWindow")
	procDestroyWindow               = user32.NewProc("DestroyWindow")
	procMoveWindow                  = user32.NewProc("MoveWindow")
	procInvalidateRect              = user32.NewProc("InvalidateRect")
	procGetClientRect               = user32.NewProc("GetClientRect")
	procGetDC                       = user32.NewProc("GetDC")
	procReleaseDC                   = user32.NewProc("ReleaseDC")
	procGetDpiForWindow             = user32.NewProc("GetDpiForWindow")
	procLoadCursorW                 = user32.NewProc("LoadCursorW")
	procSetCursor                   = user32.NewProc("SetCursor")
	procBeginPaint                  = user32.NewProc("BeginPaint")
	procEndPaint                    = user32.NewProc("EndPaint")
	procFillRect                    = user32.NewProc("FillRect")
	procDrawTextW                   = user32.NewProc("DrawTextW")
	procSetLayeredWindowAttributes  = user32.NewProc("SetLayeredWindowAttributes")
	procSetWindowDisplayAffinity    = user32.NewProc("SetWindowDisplayAffinity")
	procSetWindowsHookExW           = user32.NewProc("SetWindowsHookExW")
	procUnhookWindowsHookEx         = user32.NewProc("UnhookWindowsHookEx")
	procCallNextHookEx              = user32.NewProc("CallNextHookEx")
	procPeekMessageW                = user32.NewProc("PeekMessageW")
	procMsgWaitForMultipleObjectsEx = user32.NewProc("MsgWaitForMultipleObjectsEx")
	procTranslateMessage            = user32.NewProc("TranslateMessage")
	procDispatchMessageW            = user32.NewProc("DispatchMessageW")
	procPostThreadMessageW          = user32.NewProc("PostThreadMessageW")
	procCreateSolidBrush            = gdi32.NewProc("CreateSolidBrush")
	procDeleteObject                = gdi32.NewProc("DeleteObject")
	procSetBkMode                   = gdi32.NewProc("SetBkMode")
	procSetTextColor                = gdi32.NewProc("SetTextColor")
	procGetCurrentThreadId          = kernel32.NewProc("GetCurrentThreadId")
	procGetModuleHandleW            = kernel32.NewProc("GetModuleHandleW")
)

// Provider implements platform.Provider on Windows 10/11 (x64 & ARM64).
type Provider struct {
	capDLL *winCaptureDLL
	ffDLL  *winFFmpegDLL
	mfDLL  *mfDLL

	indicator    *winIndicator
	wallpaper    *winWallpaper
	displayModes *winDisplayModes
	privileges   *winPrivileges
}

func NewProvider() *Provider {
	p := &Provider{
		capDLL:       loadCaptureDLL(),
		ffDLL:        loadFFmpegDLL(),
		mfDLL:        loadMediaFoundation(),
		indicator:    &winIndicator{},
		wallpaper:    &winWallpaper{},
		displayModes: &winDisplayModes{catalogID: 1},
		privileges:   &winPrivileges{},
	}
	p.indicator.display = p.displayModes
	return p
}

func (p *Provider) Name() string { return "windows-dxgi-d3d11va-ffmpeg" }

func (p *Provider) SupportedEncodeProfiles() []protocol.VideoCodecProfile {
	var profiles []protocol.VideoCodecProfile
	if p.ffDLL != nil {
		p.ffDLL.probeProfiles()
		profiles = append(profiles, p.ffDLL.encodeProfiles...)
	}
	if p.mfDLL != nil {
		p.mfDLL.probe()
		profiles = addMFSoftwareProfile(profiles, p.mfDLL.canEncode)
	}
	return profiles
}

func (p *Provider) SupportedDecodeProfiles() []protocol.VideoCodecProfile {
	var profiles []protocol.VideoCodecProfile
	if p.ffDLL != nil {
		p.ffDLL.probeProfiles()
		profiles = append(profiles, p.ffDLL.decodeProfiles...)
	}
	if p.mfDLL != nil {
		p.mfDLL.probe()
		profiles = addMFSoftwareProfile(profiles, p.mfDLL.canDecode)
	}
	return profiles
}

func (p *Provider) NewCapturer() (media.ScreenCapturer, error) {
	if p.capDLL == nil || p.capDLL.err != nil {
		return nil, fmt.Errorf("windows: letsassist_capture.dll unavailable: %v", errOrNil(p.capDLL))
	}
	var handle uintptr
	r1, _, _ := p.capDLL.open.Call(uintptr(unsafe.Pointer(&handle)))
	if int32(r1) != 0 || handle == 0 {
		return nil, errors.New("windows: la_win_capture_open failed")
	}
	return &winCapturer{dll: p.capDLL, handle: handle, display: p.displayModes}, nil
}

func (p *Provider) NewEncoder(profile protocol.VideoCodecProfile) (media.VideoEncoder, error) {
	var primary media.VideoEncoder
	if p.ffDLL != nil && p.ffDLL.err == nil {
		primary = &winEncoder{dll: p.ffDLL, capture: p.capDLL, profile: profile}
	}
	if profile == protocol.CodecProfileH264Software && p.mfDLL != nil {
		native := func() (media.VideoEncoder, error) {
			return &mfEncoder{dll: p.mfDLL, capture: p.capDLL}, nil
		}
		if primary == nil {
			return native()
		}
		return media.NewFallbackEncoder(primary, native), nil
	}
	if primary == nil {
		return nil, fmt.Errorf("windows: letsassist_ffmpeg.dll unavailable: %v", ffmpegErrOrNil(p.ffDLL))
	}
	return primary, nil
}

func (p *Provider) NewDecoder(profile protocol.VideoCodecProfile) (media.VideoDecoder, error) {
	var primary media.VideoDecoder
	if p.ffDLL != nil && p.ffDLL.err == nil {
		primary = &winDecoder{dll: p.ffDLL, profile: profile}
	}
	if p.mfDLL != nil {
		return &windowsVideoDecoder{primary: primary, mf: p.mfDLL}, nil
	}
	if primary == nil {
		return nil, fmt.Errorf("windows: letsassist_ffmpeg.dll unavailable: %v", ffmpegErrOrNil(p.ffDLL))
	}
	return primary, nil
}

func (p *Provider) NewInputInjector() session.InputInjector {
	return &winInputInjector{indicator: p.indicator, display: p.displayModes, sendMouse: sendMouse, sendKey: sendKey}
}

func (p *Provider) NewClipboard(fyne.App) session.TextClipboard {
	return winTextClipboard{}
}

func (p *Provider) Indicator() platform.SessionIndicator         { return p.indicator }
func (p *Provider) Wallpaper() platform.WallpaperController      { return p.wallpaper }
func (p *Provider) DisplayModes() platform.DisplayModeController { return p.displayModes }
func (p *Provider) Privileges() platform.PrivilegeManager        { return p.privileges }
func (p *Provider) Permissions() platform.PermissionsChecker     { return platform.NoopPermissions{} }

func (p *Provider) TryWrapZeroCopyPresenter(fallback media.VideoPresenter) media.VideoPresenter {
	if p.ffDLL == nil || p.ffDLL.err != nil {
		return fallback
	}
	software := viewer.NewGLInteropVideoPresenter(&winGPUInterop{dll: p.ffDLL}, fallback)
	if api := loadD3DPresenter(p.capDLL, p.ffDLL); api != nil {
		return &winVideoPresenter{api: api, fallback: software, done: make(chan struct{})}
	}
	return software
}

func (p *Provider) Close() error {
	p.indicator.Hide()
	_ = p.wallpaper.Restore()
	p.displayModes.Restore()
	return nil
}

// --- Native DLL Loaders (letsassist_capture.dll & letsassist_ffmpeg.dll) ---

func resolveRuntimeDLL(relCandidates ...string) string {
	if exe, err := os.Executable(); err == nil {
		dir := filepath.Dir(exe)
		for _, rel := range relCandidates {
			cand := filepath.Join(dir, rel)
			if _, statErr := os.Stat(cand); statErr == nil {
				return cand
			}
		}
	}
	return relCandidates[len(relCandidates)-1]
}

type winCaptureDLL struct {
	dll                                            *windows.LazyDLL
	open                                           *windows.LazyProc
	close                                          *windows.LazyProc
	monitors                                       *windows.LazyProc
	selectMon                                      *windows.LazyProc
	frame                                          *windows.LazyProc
	cursor                                         *windows.LazyProc
	surface, surfaceFree, surfaceBGRA, surfaceNV12 *windows.LazyProc
	hasSurfaces                                    bool
	err                                            error
}

func errOrNil(d *winCaptureDLL) error {
	if d == nil {
		return errors.New("not loaded")
	}
	return d.err
}

func loadCaptureDLL() *winCaptureDLL {
	path := resolveRuntimeDLL("letsassist_capture.dll")
	dll := windows.NewLazyDLL(path)
	d := &winCaptureDLL{
		dll:         dll,
		open:        dll.NewProc("la_win_capture_open"),
		close:       dll.NewProc("la_win_capture_close"),
		monitors:    dll.NewProc("la_win_capture_monitors"),
		selectMon:   dll.NewProc("la_win_capture_select_monitor"),
		frame:       dll.NewProc("la_win_capture_frame"),
		cursor:      dll.NewProc("la_win_capture_cursor"),
		surface:     dll.NewProc("la_win_capture_surface"),
		surfaceFree: dll.NewProc("la_win_capture_surface_free"),
		surfaceBGRA: dll.NewProc("la_win_capture_surface_bgra"),
		surfaceNV12: dll.NewProc("la_win_capture_surface_nv12"),
	}
	d.err = dll.Load()
	d.hasSurfaces = d.err == nil && d.surface.Find() == nil && d.surfaceFree.Find() == nil &&
		d.surfaceBGRA.Find() == nil && d.surfaceNV12.Find() == nil
	return d
}

type winFFmpegDLL struct {
	dll          *windows.LazyDLL
	openCodec    *windows.LazyProc
	openHardware *windows.LazyProc
	openX264     *windows.LazyProc
	closeEnc     *windows.LazyProc
	sendBGRA     *windows.LazyProc
	sendNV12     *windows.LazyProc
	sendD3D11    *windows.LazyProc
	receive      *windows.LazyProc
	bitrate      *windows.LazyProc
	probeHevc    *windows.LazyProc

	decOpenCodec                   *windows.LazyProc
	decClose                       *windows.LazyProc
	decSend                        *windows.LazyProc
	decReceive                     *windows.LazyProc
	picFree                        *windows.LazyProc
	picBGRA                        *windows.LazyProc
	err                            error
	probeOnce                      sync.Once
	encodeProfiles, decodeProfiles []protocol.VideoCodecProfile
}

func ffmpegErrOrNil(d *winFFmpegDLL) error {
	if d == nil {
		return errors.New("not loaded")
	}
	return d.err
}

func loadFFmpegDLL() *winFFmpegDLL {
	path := resolveRuntimeDLL(filepath.Join("ffmpeg", "letsassist_ffmpeg.dll"), "letsassist_ffmpeg.dll")
	if filepath.Base(filepath.Dir(path)) == "ffmpeg" {
		_ = windows.SetDllDirectory(filepath.Dir(path))
	}
	dll := windows.NewLazyDLL(path)
	d := &winFFmpegDLL{
		dll:          dll,
		openCodec:    dll.NewProc("la_ffmpeg_open_codec"),
		openHardware: dll.NewProc("la_ffmpeg_open_hardware"),
		openX264:     dll.NewProc("la_ffmpeg_open_x264"),
		closeEnc:     dll.NewProc("la_ffmpeg_close"),
		sendBGRA:     dll.NewProc("la_ffmpeg_send"),
		sendNV12:     dll.NewProc("la_ffmpeg_send_nv12"),
		sendD3D11:    dll.NewProc("la_ffmpeg_send_d3d11"),
		receive:      dll.NewProc("la_ffmpeg_receive"),
		bitrate:      dll.NewProc("la_ffmpeg_bitrate"),
		probeHevc:    dll.NewProc("la_ffmpeg_probe_hevc"),
		decOpenCodec: dll.NewProc("la_ffmpeg_decoder_open_codec"),
		decClose:     dll.NewProc("la_ffmpeg_decoder_close"),
		decSend:      dll.NewProc("la_ffmpeg_decoder_send"),
		decReceive:   dll.NewProc("la_ffmpeg_decoder_receive"),
		picFree:      dll.NewProc("la_ffmpeg_picture_free"),
		picBGRA:      dll.NewProc("la_ffmpeg_picture_bgra"),
	}
	d.err = dll.Load()
	return d
}

func (d *winFFmpegDLL) probeHEVC() uint32 {
	if d == nil || d.err != nil {
		return 0
	}
	var errBuf [256]byte
	r1, _, _ := d.probeHevc.Call(uintptr(unsafe.Pointer(&errBuf[0])), 256)
	return uint32(r1)
}

func (d *winFFmpegDLL) probeProfiles() {
	d.probeOnce.Do(func() {
		if d.err != nil {
			return
		}
		for _, p := range []protocol.VideoCodecProfile{protocol.CodecProfileH264Hardware, protocol.CodecProfileH264Software} {
			enc := winEncoder{dll: d, profile: p, cfg: media.EncoderConfig{Codec: protocol.VideoCodecH264, Width: 640, Height: 360, FPS: 30, BitrateBps: 2000000}}
			if enc.openEncoder(0) == nil {
				d.encodeProfiles = append(d.encodeProfiles, p)
				enc.closeEncoder()
			}
		}
		for _, p := range []protocol.VideoCodecProfile{protocol.CodecProfileH264Hardware, protocol.CodecProfileH264Software} {
			decoder := winDecoder{dll: d, profile: p}
			if decoder.configure(protocol.VideoEncoderConfiguration{Codec: protocol.VideoCodecH264, Width: 640, Height: 360}, false) == nil {
				d.decodeProfiles = append(d.decodeProfiles, p)
				_ = decoder.Close()
			}
		}
		hevc := d.probeHEVC()
		if hevc&1 != 0 {
			d.encodeProfiles = append(d.encodeProfiles, protocol.CodecProfileHEVCHardware)
		}
		if hevc&2 != 0 {
			d.decodeProfiles = append(d.decodeProfiles, protocol.CodecProfileHEVCHardware)
		}
		if hevc&4 != 0 {
			d.decodeProfiles = append(d.decodeProfiles, protocol.CodecProfileHEVCSoftware)
		}
	})
}

// --- ScreenCapturer (DXGI Desktop Duplication + GDI Fallback) ---

type cWinMonitor struct {
	Index     int32
	X         int32
	Y         int32
	Width     uint32
	Height    uint32
	RefreshHz int32
	Primary   int32
	Name      [64]byte
}

type winCapturer struct {
	mu      sync.Mutex
	dll     *winCaptureDLL
	handle  uintptr
	buf     []byte
	display *winDisplayModes
	device  string
}

func cBytesToString(b []byte) string {
	for i, c := range b {
		if c == 0 {
			return string(b[:i])
		}
	}
	return string(b)
}

func (c *winCapturer) Monitors() ([]media.MonitorInfo, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.handle == 0 {
		return nil, errors.New("windows: capturer closed")
	}
	return c.monitorsLocked()
}

func (c *winCapturer) monitorsLocked() ([]media.MonitorInfo, error) {
	var raw [16]cWinMonitor
	r1, _, _ := c.dll.monitors.Call(c.handle, uintptr(unsafe.Pointer(&raw[0])), 16)
	n := int(int32(r1))
	if n <= 0 {
		return nil, errors.New("windows: no monitors detected")
	}
	out := make([]media.MonitorInfo, 0, n)
	for i := 0; i < n; i++ {
		name := cBytesToString(raw[i].Name[:])
		out = append(out, media.MonitorInfo{
			Index:     int(raw[i].Index),
			ID:        name,
			Name:      name,
			X:         int(raw[i].X),
			Y:         int(raw[i].Y),
			Width:     int(raw[i].Width),
			Height:    int(raw[i].Height),
			Scale:     1.0,
			RefreshHz: int(raw[i].RefreshHz),
			Primary:   raw[i].Primary != 0,
		})
	}
	return out, nil
}

func (c *winCapturer) SelectMonitor(index int) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.handle == 0 {
		return errors.New("windows: capturer closed")
	}
	monitors, err := c.monitorsLocked()
	if err != nil {
		return err
	}
	for _, monitor := range monitors {
		if monitor.Index == index {
			if err := c.selectLocked(monitor); err != nil {
				return err
			}
			return c.display.selectDevice(monitor.ID)
		}
	}
	return fmt.Errorf("windows: monitor %d is unavailable", index)
}

func (c *winCapturer) selectLocked(monitor media.MonitorInfo) error {
	r, _, _ := c.dll.selectMon.Call(c.handle, uintptr(monitor.Index))
	if int32(r) != 0 {
		return fmt.Errorf("windows: failed to select monitor %s", monitor.ID)
	}
	c.device = monitor.ID
	return nil
}

func (c *winCapturer) RestartCapture() (err error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	var handle uintptr
	r, _, _ := c.dll.open.Call(uintptr(unsafe.Pointer(&handle)))
	if int32(r) != 0 || handle == 0 {
		return errors.New("windows: reopening capture failed")
	}
	c.handle = handle
	defer func() {
		if err != nil {
			c.dll.close.Call(c.handle)
			c.handle = 0
		}
	}()
	monitors, err := c.monitorsLocked()
	if err != nil {
		return err
	}
	for _, monitor := range monitors {
		if monitor.ID == c.device {
			return c.selectLocked(monitor)
		}
	}
	return fmt.Errorf("windows: capture monitor %s is unavailable", c.device)
}

func (c *winCapturer) CaptureFrame(ctx context.Context) (*media.RawFrame, protocol.RemoteCursorState, bool, error) {
	if err := ctx.Err(); err != nil {
		return nil, protocol.RemoteCursorState{}, false, err
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.handle == 0 {
		return nil, protocol.RemoteCursorState{}, false, errors.New("windows: capturer closed")
	}

	var curVals [11]uint32
	var curPx [96 * 96 * 4]byte
	var cur protocol.RemoteCursorState
	rcCur, _, _ := c.dll.cursor.Call(
		c.handle,
		uintptr(unsafe.Pointer(&curVals[0])),
		uintptr(unsafe.Pointer(&curPx[0])),
		uintptr(len(curPx)),
	)
	if int32(rcCur) > 0 {
		cur = protocol.RemoteCursorState{
			Visible:  curVals[0] != 0,
			NormX:    uint16(curVals[1]),
			NormY:    uint16(curVals[2]),
			Shape:    protocol.CursorShapeArrow,
			Width:    uint16(curVals[3]),
			Height:   uint16(curVals[4]),
			HotspotX: uint16(curVals[5]),
			HotspotY: uint16(curVals[6]),
		}
		iw, ih := uint16(curVals[7]), uint16(curVals[8])
		ihx, ihy := uint16(curVals[9]), uint16(curVals[10])
		nb := int(iw) * int(ih) * 4
		if iw > 0 && ih > 0 && nb <= len(curPx) {
			bgra := make([]byte, nb)
			copy(bgra, curPx[:nb])
			cur.ImageID = protocol.CursorImageFingerprint(iw, ih, ihx, ihy, bgra)
			cur.ImageWidth = iw
			cur.ImageHeight = ih
			cur.ImageHotX = ihx
			cur.ImageHotY = ihy
			cur.ImageBGRA = bgra
		}
	}

	if c.dll.hasSurfaces {
		var handle uintptr
		var width, height uint32
		var pts uint64
		r, _, _ := c.dll.surface.Call(c.handle, uintptr(unsafe.Pointer(&handle)), uintptr(unsafe.Pointer(&width)), uintptr(unsafe.Pointer(&height)), uintptr(unsafe.Pointer(&pts)))
		switch int32(r) {
		case 0:
			return nil, cur, false, nil
		case 1:
			return &media.RawFrame{Width: int(width), Height: int(height), Format: media.FormatBGRA, TimestampMs: pts,
				GPUHandle: handle, ReleaseFn: func() { c.dll.surfaceFree.Call(handle) }}, cur, true, nil
		}
	}
	target := c.display.target.Load()
	if target == nil {
		return nil, cur, false, errors.New("windows: no capture monitor selected")
	}
	maxBytes := int(target.region.w) * int(target.region.h) * 4
	if maxBytes <= 0 || maxBytes > 512*1024*1024 {
		return nil, cur, false, errors.New("windows: invalid capture size")
	}
	if len(c.buf) < maxBytes {
		c.buf = make([]byte, maxBytes)
	}
	var w, h, stride uint32
	var pts uint64
	var d3dDev uintptr
	r1, _, _ := c.dll.frame.Call(
		c.handle,
		uintptr(unsafe.Pointer(&c.buf[0])),
		uintptr(len(c.buf)),
		uintptr(unsafe.Pointer(&w)),
		uintptr(unsafe.Pointer(&h)),
		uintptr(unsafe.Pointer(&stride)),
		uintptr(unsafe.Pointer(&pts)),
		uintptr(unsafe.Pointer(&d3dDev)),
	)
	rc := int32(r1)
	if rc < 0 {
		return nil, cur, false, fmt.Errorf("windows: frame capture failed (rc=%d)", rc)
	}
	if rc == 0 || w < 2 || h < 2 {
		return nil, cur, false, nil
	}
	needed := int(stride) * int(h)
	bgra := make([]byte, needed)
	copy(bgra, c.buf[:needed])
	return &media.RawFrame{
		Width:       int(w),
		Height:      int(h),
		Format:      media.FormatBGRA,
		BGRA:        bgra,
		BGRAStride:  int(stride),
		TimestampMs: pts,
	}, cur, true, nil
}

func (c *winCapturer) Close() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.handle != 0 {
		c.dll.close.Call(c.handle)
		c.handle = 0
	}
	return nil
}

// --- VideoEncoder & VideoDecoder (letsassist_ffmpeg.dll: QSV/AMF/NVENC/MF/x264 + D3D11VA) ---

type winEncoder struct {
	capture     *winCaptureDLL
	gpuDevice   uintptr
	gpuDisabled bool
	cpuBGRA     []byte

	mu       sync.Mutex
	dll      *winFFmpegDLL
	profile  protocol.VideoCodecProfile
	cfg      media.EncoderConfig
	handle   uintptr
	hw       bool
	nv12Pack []byte
	packets  []*media.EncodedPacket
}

func (e *winEncoder) Profile() protocol.VideoCodecProfile { return e.profile }
func (e *winEncoder) IsHardware() bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.hw
}

func (e *winEncoder) Configure(cfg media.EncoderConfig) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.closeEncoder()
	cfg.Width &= ^1
	cfg.Height &= ^1
	if cfg.Width < 2 || cfg.Height < 2 {
		return errors.New("windows: invalid encoder dimensions")
	}
	if cfg.FPS == 0 {
		cfg.FPS = 30
	}
	if cfg.BitrateBps < 100000 {
		cfg.BitrateBps = 2000000
	}
	e.cfg, e.gpuDisabled = cfg, false
	e.hw = e.isHardwareProfile()
	if !e.hw {
		return e.openEncoder(0)
	}
	return nil
}

func (e *winEncoder) isHardwareProfile() bool {
	return e.profile != protocol.CodecProfileH264Software && e.profile != protocol.CodecProfileHEVCSoftware
}

func (e *winEncoder) NeedsIdleFrameDrain() bool { return e.isHardwareProfile() }

func (e *winEncoder) closeEncoder() {
	if e.handle != 0 {
		e.dll.closeEnc.Call(e.handle)
	}
	e.handle, e.gpuDevice = 0, 0
	e.packets = nil
}

func (e *winEncoder) openEncoder(device uintptr) error {
	var handle uintptr
	var errBuf [512]byte
	cfg := e.cfg
	var r uintptr
	if !e.isHardwareProfile() && cfg.Codec == protocol.VideoCodecH264 {
		r, _, _ = e.dll.openX264.Call(uintptr(cfg.Width), uintptr(cfg.Height), uintptr(cfg.FPS), 1, uintptr(cfg.BitrateBps),
			uintptr(unsafe.Pointer(&handle)), uintptr(unsafe.Pointer(&errBuf[0])), uintptr(len(errBuf)))
	} else {
		codec := uintptr(0)
		if cfg.Codec == protocol.VideoCodecHEVC {
			codec = 1
		}
		if e.dll.openHardware.Find() == nil {
			r, _, _ = e.dll.openHardware.Call(0, codec, device, uintptr(cfg.Width), uintptr(cfg.Height), uintptr(cfg.FPS), 1, uintptr(cfg.BitrateBps),
				uintptr(unsafe.Pointer(&handle)), uintptr(unsafe.Pointer(&errBuf[0])), uintptr(len(errBuf)))
		} else {
			r, _, _ = e.dll.openCodec.Call(codec, device, uintptr(cfg.Width), uintptr(cfg.Height), uintptr(cfg.FPS), 1, uintptr(cfg.BitrateBps),
				uintptr(unsafe.Pointer(&handle)), uintptr(unsafe.Pointer(&errBuf[0])), uintptr(len(errBuf)))
		}
	}
	if int32(r) != 0 || handle == 0 {
		return fmt.Errorf("windows: encoder open failed: %s", cBytesToString(errBuf[:]))
	}
	e.handle, e.gpuDevice = handle, device
	return nil
}

func (e *winEncoder) UpdateBitrate(bitrateBps uint32) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle == 0 {
		e.cfg.BitrateBps = bitrateBps
		return nil
	}
	r, _, _ := e.dll.bitrate.Call(e.handle, uintptr(bitrateBps))
	if int32(r) == -2 {
		if e.cfg.KeepEncoderOnBitrateChange {
			// Media Foundation accepts this rate only when opening the
			// transform. Keep the current rate and input/output continuity.
			return nil
		}
		e.closeEncoder()
	} else if int32(r) < 0 {
		return errors.New("windows: encoder bitrate update failed")
	}
	e.cfg.BitrateBps = bitrateBps
	return nil
}

func (e *winEncoder) surfaceSender(frame *media.RawFrame, key uintptr) func() int32 {
	if e.gpuDisabled || !e.isHardwareProfile() || e.dll.sendD3D11.Find() != nil {
		return nil
	}
	var device, texture uintptr
	r, _, _ := e.capture.surfaceNV12.Call(frame.GPUHandle, uintptr(e.cfg.Width), uintptr(e.cfg.Height), uintptr(unsafe.Pointer(&device)), uintptr(unsafe.Pointer(&texture)))
	if int32(r) != 0 || device == 0 || texture == 0 {
		return nil
	}
	if e.handle == 0 || device != e.gpuDevice {
		e.closeEncoder()
		if err := e.openEncoder(device); err != nil {
			return nil
		}
		key = 1
	}
	return func() int32 {
		status, _, _ := e.dll.sendD3D11.Call(e.handle, texture, uintptr(frame.TimestampMs), key)
		return int32(status)
	}
}

func (e *winEncoder) Encode(frame *media.RawFrame, forceKeyFrame bool) (*media.EncodedPacket, error) {
	if frame == nil {
		return nil, errors.New("windows: nil frame")
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.cfg.Width < 2 || e.cfg.Height < 2 {
		return nil, errors.New("windows: encoder is unconfigured")
	}
	start := time.Now()
	fk := uintptr(0)
	if forceKeyFrame {
		fk = 1
	}

	drain := func() error { return e.drainPackets(start) }
	if frame.GPUHandle != 0 {
		if send := e.surfaceSender(frame, fk); send != nil {
			if err := media.SubmitFFmpegFrame(send, drain); err == nil {
				return e.popPacket(), nil
			}
		}
	}
	if frame.GPUHandle != 0 && e.isHardwareProfile() {
		e.gpuDisabled = true
	}
	if e.handle == 0 || e.gpuDevice != 0 {
		e.closeEncoder()
		if err := e.openEncoder(0); err != nil {
			return nil, err
		}
		fk = 1
	}
	var send func() int32
	switch frame.Format {
	case media.FormatBGRA:
		pixels, stride := frame.BGRA, frame.BGRAStride
		if frame.GPUHandle != 0 {
			stride = frame.Width * 4
			length := stride * frame.Height
			if length <= 0 || length > 512*1024*1024 {
				return nil, errors.New("windows: invalid capture surface dimensions")
			}
			if cap(e.cpuBGRA) < length {
				e.cpuBGRA = make([]byte, length)
			}
			pixels = e.cpuBGRA[:length]
			r, _, _ := e.capture.surfaceBGRA.Call(frame.GPUHandle, uintptr(unsafe.Pointer(&pixels[0])), uintptr(stride))
			if int32(r) != 0 {
				return nil, errors.New("windows: D3D11 capture readback failed")
			}
		}
		if len(pixels) == 0 {
			return nil, errors.New("windows: missing BGRA pixels")
		}
		send = func() int32 {
			status, _, _ := e.dll.sendBGRA.Call(
				e.handle,
				uintptr(unsafe.Pointer(&pixels[0])),
				uintptr(len(pixels)),
				uintptr(stride),
				uintptr(frame.TimestampMs),
				fk,
			)
			return int32(status)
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
			status, _, _ := e.dll.sendNV12.Call(
				e.handle,
				uintptr(unsafe.Pointer(&buf[0])),
				uintptr(len(buf)),
				uintptr(w),
				uintptr(frame.TimestampMs),
				fk,
			)
			return int32(status)
		}
	default:
		return nil, fmt.Errorf("windows: unsupported raw format %v", frame.Format)
	}
	if err := media.SubmitFFmpegFrame(send, drain); err != nil {
		return nil, fmt.Errorf("windows: %w", err)
	}
	return e.popPacket(), nil
}

func (e *winEncoder) popPacket() *media.EncodedPacket {
	if len(e.packets) == 0 {
		return nil
	}
	packet := e.packets[0]
	e.packets[0] = nil
	e.packets = e.packets[1:]
	return packet
}

func (e *winEncoder) TakeEncodedPackets() []*media.EncodedPacket {
	e.mu.Lock()
	defer e.mu.Unlock()
	packets := e.packets
	e.packets = nil
	return packets
}

func (e *winEncoder) drainPackets(start time.Time) error {
	for {
		var dataPtr uintptr
		var nBytes, isKey uint32
		var pts int64
		rRecv, _, _ := e.dll.receive.Call(
			e.handle,
			uintptr(unsafe.Pointer(&dataPtr)),
			uintptr(unsafe.Pointer(&nBytes)),
			uintptr(unsafe.Pointer(&pts)),
			uintptr(unsafe.Pointer(&isKey)),
		)
		if int32(rRecv) < 0 {
			return errors.New("windows: encoder receive failed")
		}
		if int32(rRecv) > 0 || nBytes == 0 || dataPtr == 0 {
			return nil
		}
		src := unsafe.Slice((*byte)(unsafe.Pointer(dataPtr)), int(nBytes))
		payload := make([]byte, len(src))
		copy(payload, src)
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
			BitrateBps:     e.cfg.BitrateBps,
			EncodeDuration: time.Since(start),
			Hardware:       e.hw,
		})
	}
}

func (e *winEncoder) Close() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.closeEncoder()
	e.cfg = media.EncoderConfig{}
	e.cpuBGRA = nil
	return nil
}

type winDecoder struct {
	mu      sync.Mutex
	dll     *winFFmpegDLL
	profile protocol.VideoCodecProfile
	codec   protocol.VideoCodec
	handle  uintptr
	hw      bool
}

func (d *winDecoder) Profile() protocol.VideoCodecProfile { return d.profile }
func (d *winDecoder) IsHardware() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.hw
}

func (d *winDecoder) Configure(cfg protocol.VideoEncoderConfiguration) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.configure(cfg, true)
}

func (d *winDecoder) configure(cfg protocol.VideoEncoderConfiguration, allowSoftware bool) error {
	if d.handle != 0 {
		d.dll.decClose.Call(d.handle)
		d.handle = 0
	}
	d.codec = cfg.Codec
	gpu := d.profile != protocol.CodecProfileH264Software && d.profile != protocol.CodecProfileHEVCSoftware
	if err := d.openDecoder(cfg, gpu); err != nil {
		if !gpu || !allowSoftware {
			return err
		}
		if swErr := d.openDecoder(cfg, false); swErr != nil {
			return errors.Join(err, swErr)
		}
	}
	return nil
}

func (d *winDecoder) openDecoder(cfg protocol.VideoEncoderConfiguration, gpu bool) error {
	var handle uintptr
	var errBuf [512]byte
	mode := uintptr(0)
	if gpu {
		mode = 1
	}
	r, _, _ := d.dll.decOpenCodec.Call(uintptr(cfg.Codec), uintptr(cfg.Width), uintptr(cfg.Height), mode,
		uintptr(unsafe.Pointer(&handle)), uintptr(unsafe.Pointer(&errBuf[0])), uintptr(len(errBuf)))
	if int32(r) != 0 || handle == 0 {
		return fmt.Errorf("windows: decoder open failed: %s", cBytesToString(errBuf[:]))
	}
	d.handle, d.hw = handle, gpu
	return nil
}

func (d *winDecoder) Decode(msg protocol.VideoWireMessage) (*media.DecodedFrame, error) {
	if msg.MessageType != protocol.VideoMsgFrame || len(msg.Payload) == 0 {
		return nil, nil
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.handle == 0 {
		return nil, errors.New("windows: decoder closed")
	}
	return decodeFFmpegPacket(func() int32 {
		status, _, _ := d.dll.decSend.Call(
			d.handle,
			uintptr(unsafe.Pointer(&msg.Payload[0])),
			uintptr(len(msg.Payload)),
			uintptr(msg.TimestampMs),
		)
		return int32(status)
	}, d.receiveFrame)
}

func (d *winDecoder) receiveFrame() (*media.DecodedFrame, error) {
	var pic uintptr
	var w, h, isGPU uint32
	var pts int64
	rRecv, _, _ := d.dll.decReceive.Call(
		d.handle,
		uintptr(unsafe.Pointer(&pic)),
		uintptr(unsafe.Pointer(&w)),
		uintptr(unsafe.Pointer(&h)),
		uintptr(unsafe.Pointer(&pts)),
		uintptr(unsafe.Pointer(&isGPU)),
	)
	if int32(rRecv) < 0 {
		return nil, errors.New("windows: decoder receive failed")
	}
	if int32(rRecv) > 0 || pic == 0 {
		return nil, nil
	}
	d.hw = isGPU != 0
	dllRef := d.dll
	return &media.DecodedFrame{
		Width:       int(w),
		Height:      int(h),
		TimestampMs: uint64(pts),
		Codec:       d.codec,
		Hardware:    d.hw,
		GPUHandle:   pic,
		ReleaseFn: func() {
			dllRef.picFree.Call(pic)
		},
	}, nil
}

func decodeFFmpegPacket(send func() int32, receive func() (*media.DecodedFrame, error)) (*media.DecodedFrame, error) {
	var latest *media.DecodedFrame
	drain := func() error {
		for {
			frame, err := receive()
			if err != nil || frame == nil {
				return err
			}
			latest.Release()
			latest = frame
		}
	}

	status := send()
	if status == 1 {
		if err := drain(); err != nil {
			latest.Release()
			return nil, err
		}
		status = send()
	}
	if status != 0 {
		latest.Release()
		return nil, fmt.Errorf("windows: decoder send failed (status %d)", status)
	}
	if err := drain(); err != nil {
		latest.Release()
		return nil, err
	}
	// Presenters keep the latest frame. Release earlier pictures as we drain
	// so a burst of decoded frames cannot exhaust the hardware surface pool.
	return latest, nil
}

func (d *winDecoder) Close() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.handle != 0 {
		d.dll.decClose.Call(d.handle)
		d.handle = 0
	}
	return nil
}

type winGPUInterop struct {
	dll *winFFmpegDLL
}

func (g *winGPUInterop) PresentGPUSurface(_ uintptr, _, _ int) bool { return false }

func (g *winGPUInterop) MaterializeGPUSurfaceRGBA(gpuHandle uintptr, width, height int, dstRGBA []byte, dstStride int) bool {
	if gpuHandle == 0 || width <= 0 || height <= 0 || len(dstRGBA) < height*dstStride {
		return false
	}
	var errBuf [256]byte
	r1, _, _ := g.dll.picBGRA.Call(
		gpuHandle,
		uintptr(unsafe.Pointer(&dstRGBA[0])),
		uintptr(len(dstRGBA)),
		uintptr(dstStride),
		uintptr(unsafe.Pointer(&errBuf[0])),
		256,
	)
	if int32(r1) != 0 {
		return false
	}
	// Swizzle BGRA -> RGBA in place
	for y := 0; y < height; y++ {
		row := dstRGBA[y*dstStride : y*dstStride+width*4]
		for x := 0; x < width; x++ {
			row[x*4+0], row[x*4+2] = row[x*4+2], row[x*4+0]
		}
	}
	return true
}

func (g *winGPUInterop) Close() {}

// --- Win32 SendInput + USB HID Page 0x07 -> PS/2 Set-1 ScanCode ---

type mouseInput struct {
	dx          int32
	dy          int32
	mouseData   uint32
	dwFlags     uint32
	time        uint32
	_           uint32
	dwExtraInfo uintptr
}

type mouseInputPacket struct {
	inputType uint32
	_         uint32
	mi        mouseInput
}

type keybdInput struct {
	wVk         uint16
	wScan       uint16
	dwFlags     uint32
	time        uint32
	_           uint32
	dwExtraInfo uintptr
	_           [8]byte
}

type keyInputPacket struct {
	inputType uint32
	_         uint32
	ki        keybdInput
}

const (
	inputMouse    = 0
	inputKeyboard = 1

	mouseEventMove        = 0x0001
	mouseEventLeftDown    = 0x0002
	mouseEventLeftUp      = 0x0004
	mouseEventRightDown   = 0x0008
	mouseEventRightUp     = 0x0010
	mouseEventMiddleDown  = 0x0020
	mouseEventMiddleUp    = 0x0040
	mouseEventXDown       = 0x0080
	mouseEventXUp         = 0x0100
	mouseEventWheel       = 0x0800
	mouseEventVirtualDesk = 0x4000
	mouseEventAbsolute    = 0x8000

	keyEventExtendedKey = 0x0001
	keyEventKeyUp       = 0x0002
	keyEventUnicode     = 0x0004
	keyEventScanCode    = 0x0008
)

var hidToWinScanCode = [256]uint16{
	0x04: 0x1E, 0x05: 0x30, 0x06: 0x2E, 0x07: 0x20, 0x08: 0x12, 0x09: 0x21,
	0x0A: 0x22, 0x0B: 0x23, 0x0C: 0x17, 0x0D: 0x24, 0x0E: 0x25, 0x0F: 0x26,
	0x10: 0x32, 0x11: 0x31, 0x12: 0x18, 0x13: 0x19, 0x14: 0x10, 0x15: 0x13,
	0x16: 0x1F, 0x17: 0x14, 0x18: 0x16, 0x19: 0x2F, 0x1A: 0x11, 0x1B: 0x2D,
	0x1C: 0x15, 0x1D: 0x2C,
	0x1E: 0x02, 0x1F: 0x03, 0x20: 0x04, 0x21: 0x05, 0x22: 0x06, 0x23: 0x07,
	0x24: 0x08, 0x25: 0x09, 0x26: 0x0A, 0x27: 0x0B,
	0x28: 0x1C, 0x29: 0x01, 0x2A: 0x0E, 0x2B: 0x0F, 0x2C: 0x39,
	0x2D: 0x0C, 0x2E: 0x0D, 0x2F: 0x1A, 0x30: 0x1B, 0x31: 0x2B, 0x32: 0x2B,
	0x33: 0x27, 0x34: 0x28, 0x35: 0x29, 0x36: 0x33, 0x37: 0x34, 0x38: 0x35,
	0x39: 0x3A,
	0x3A: 0x3B, 0x3B: 0x3C, 0x3C: 0x3D, 0x3D: 0x3E, 0x3E: 0x3F, 0x3F: 0x40,
	0x40: 0x41, 0x41: 0x42, 0x42: 0x43, 0x43: 0x44, 0x44: 0x57, 0x45: 0x58,
	0x46: 0xE037, 0x47: 0x46, 0x49: 0xE052, 0x4A: 0xE047, 0x4B: 0xE049,
	0x4C: 0xE053, 0x4D: 0xE04F, 0x4E: 0xE051,
	0x4F: 0xE04D, 0x50: 0xE04B, 0x51: 0xE050, 0x52: 0xE048,
	0x53: 0x45, 0x54: 0xE035, 0x55: 0x37, 0x56: 0x4A, 0x57: 0x4E, 0x58: 0xE01C,
	0x59: 0x4F, 0x5A: 0x50, 0x5B: 0x51, 0x5C: 0x4B, 0x5D: 0x4C, 0x5E: 0x4D,
	0x5F: 0x47, 0x60: 0x48, 0x61: 0x49, 0x62: 0x52, 0x63: 0x53, 0x64: 0x56, 0x65: 0xE05D,
	0xE0: 0x1D, 0xE1: 0x2A, 0xE2: 0x38, 0xE3: 0xE05B,
	0xE4: 0xE01D, 0xE5: 0x36, 0xE6: 0xE038, 0xE7: 0xE05C,
}

type winInputInjector struct {
	mu        sync.Mutex
	enabled   bool
	indicator *winIndicator
	display   *winDisplayModes
	keys      [256]bool
	buttons   [8]bool
	sendMouse func(mouseInput) error
	sendKey   func(uint16, bool) error
}

func (in *winInputInjector) SetEnabled(enabled bool) {
	in.mu.Lock()
	defer in.mu.Unlock()
	in.enabled = enabled
	if enabled {
		return
	}
	for id, held := range in.keys {
		if held {
			if in.sendKey(hidToWinScanCode[id], true) == nil {
				in.keys[id] = false
			}
		}
	}
	for id, held := range in.buttons {
		if held {
			if in.sendButton(protocol.MouseButton(id), false) == nil {
				in.buttons[id] = false
			}
		}
	}
}

func (in *winInputInjector) Inject(ev protocol.RemoteInputEvent) error {
	in.mu.Lock()
	defer in.mu.Unlock()
	if !in.enabled {
		return nil
	}
	target := in.display.target.Load()
	if target == nil {
		return nil
	}

	switch ev.Kind {
	case protocol.InputKindMouseMove, protocol.InputKindMouseButton, protocol.InputKindMouseWheel:
		if in.indicator != nil && in.indicator.isLocalMouseOverrideActive() {
			in.indicator.fireLocalMouseOverride()
			return nil
		}
	}
	down := ev.Action == protocol.InputActionPress
	switch ev.Kind {
	case protocol.InputKindMouseMove:
		desktop := displayRegion{systemMetric(76), systemMetric(77), systemMetric(78), systemMetric(79)}
		x, y := mapPointer(target.region, desktop, ev.NormX, ev.NormY)
		return in.sendMouse(mouseInput{dx: x, dy: y, dwFlags: mouseEventMove | mouseEventAbsolute | mouseEventVirtualDesk})
	case protocol.InputKindMouseButton:
		if int(ev.Button) >= len(in.buttons) {
			return nil
		}
		if err := in.sendButton(ev.Button, down); err != nil {
			return err
		}
		in.buttons[ev.Button] = down
	case protocol.InputKindMouseWheel:
		return in.sendMouse(mouseInput{mouseData: uint32(ev.WheelDelta), dwFlags: mouseEventWheel})
	case protocol.InputKindKey:
		if ev.HIDUsagePage != 0x07 || ev.HIDUsageID >= 256 || hidToWinScanCode[ev.HIDUsageID] == 0 {
			return nil
		}
		if err := in.sendKey(hidToWinScanCode[ev.HIDUsageID], !down); err != nil {
			return err
		}
		in.keys[ev.HIDUsageID] = down
	case protocol.InputKindText:
		units, err := syscall.UTF16FromString(string(rune(ev.CodePoint)))
		if err != nil {
			return err
		}
		var packets [4]keyInputPacket
		count := 0
		for _, unit := range units[:len(units)-1] {
			packets[count] = keyInputPacket{inputType: inputKeyboard, ki: keybdInput{wScan: unit, dwFlags: keyEventUnicode}}
			packets[count+1] = keyInputPacket{inputType: inputKeyboard, ki: keybdInput{wScan: unit, dwFlags: keyEventUnicode | keyEventKeyUp}}
			count += 2
		}
		n, _, err := procSendInput.Call(uintptr(count), uintptr(unsafe.Pointer(&packets[0])), unsafe.Sizeof(packets[0]))
		if int(n) != count {
			if int(n)%2 != 0 && int(n) < count {
				procSendInput.Call(1, uintptr(unsafe.Pointer(&packets[n])), unsafe.Sizeof(packets[0]))
			}
			return fmt.Errorf("windows: SendInput text: %w", err)
		}
	}
	return nil
}

func mapPointer(target, desktop displayRegion, x, y uint16) (int32, int32) {
	return normalizeAxis(target.x, target.w, desktop.x, desktop.w, x), normalizeAxis(target.y, target.h, desktop.y, desktop.h, y)
}

func normalizeAxis(origin, size, desktopOrigin, desktopSize int32, position uint16) int32 {
	if size < 2 || desktopSize < 2 {
		return 0
	}
	pixel := int64(origin) + int64(position)*int64(size-1)/65535
	return int32(max(0, min(65535, (pixel-int64(desktopOrigin))*65535/int64(desktopSize-1))))
}

func systemMetric(index uintptr) int32 {
	v, _, _ := procGetSystemMetrics.Call(index)
	return int32(v)
}

func sendMouse(mouse mouseInput) error {
	packet := mouseInputPacket{inputType: inputMouse, mi: mouse}
	n, _, err := procSendInput.Call(1, uintptr(unsafe.Pointer(&packet)), unsafe.Sizeof(packet))
	if n != 1 {
		return fmt.Errorf("windows: SendInput mouse: %w", err)
	}
	return nil
}

func (in *winInputInjector) sendButton(button protocol.MouseButton, down bool) error {
	var press, release, data uint32
	switch button {
	case protocol.MouseButtonLeft:
		press, release = mouseEventLeftDown, mouseEventLeftUp
	case protocol.MouseButtonRight:
		press, release = mouseEventRightDown, mouseEventRightUp
	case protocol.MouseButtonMiddle:
		press, release = mouseEventMiddleDown, mouseEventMiddleUp
	case protocol.MouseButtonBack:
		press, release, data = mouseEventXDown, mouseEventXUp, 1
	case protocol.MouseButtonForward:
		press, release, data = mouseEventXDown, mouseEventXUp, 2
	default:
		return nil
	}
	flags := release
	if down {
		flags = press
	}
	return in.sendMouse(mouseInput{mouseData: data, dwFlags: flags})
}

func sendKey(scan uint16, release bool) error {
	flags := uint32(keyEventScanCode)
	if scan&0xE000 == 0xE000 {
		flags |= keyEventExtendedKey
		scan &= 0xFF
	}
	if release {
		flags |= keyEventKeyUp
	}
	packet := keyInputPacket{inputType: inputKeyboard, ki: keybdInput{wScan: scan, dwFlags: flags}}
	n, _, err := procSendInput.Call(1, uintptr(unsafe.Pointer(&packet)), unsafe.Sizeof(packet))
	if n != 1 {
		return fmt.Errorf("windows: SendInput keyboard: %w", err)
	}
	return nil
}

// --- SessionIndicator (Win32 WDA_EXCLUDEFROMCAPTURE Border + Banner + WH_MOUSE_LL) ---

var globalWinIndicator atomic.Pointer[winIndicator]

type msllHookStruct struct {
	ptX       int32
	ptY       int32
	mouseData uint32
	flags     uint32
	time      uint32
	extraInfo uintptr
}

var llMouseHookCallback = syscall.NewCallback(func(nCode int, wParam uintptr, lParam uintptr) uintptr {
	if nCode >= 0 && wParam == 0x0200 && lParam != 0 { // WM_MOUSEMOVE
		info := (*msllHookStruct)(unsafe.Pointer(lParam))
		if info.flags&0x03 == 0 { // Physical hardware mouse (not LLMHF_INJECTED)
			if ind := globalWinIndicator.Load(); ind != nil {
				ind.lastPhysMouseNano.Store(time.Now().UnixNano())
			}
		}
	}
	ret, _, _ := procCallNextHookEx.Call(0, uintptr(nCode), wParam, lParam)
	return ret
})

type winRect struct {
	Left, Top, Right, Bottom int32
}

type paintStruct struct {
	hdc         uintptr
	fErase      int32
	rcPaint     winRect
	fRestore    int32
	fIncUpdate  int32
	rgbReserved [32]byte
}

type wndClassExW struct {
	cbSize        uint32
	style         uint32
	lpfnWndProc   uintptr
	cbClsExtra    int32
	cbWndExtra    int32
	hInstance     uintptr
	hIcon         uintptr
	hCursor       uintptr
	hbrBackground uintptr
	lpszMenuName  *uint16
	lpszClassName *uint16
	hIconSm       uintptr
}

type winMsg struct {
	hwnd    uintptr
	message uint32
	wParam  uintptr
	lParam  uintptr
	time    uint32
	ptX     int32
	ptY     int32
	private uint32
}

const (
	bannerTextFlags   = 0x0001 | 0x0010 | 0x0800 // DT_CENTER | DT_WORDBREAK | DT_NOPREFIX
	drawCalculateRect = 0x0400
	arrowCursorID     = 32512
)

func indicatorDPI(hwnd uintptr) int32 {
	dpi, _, _ := procGetDpiForWindow.Call(hwnd)
	if dpi == 0 {
		return 96
	}
	return int32(dpi)
}

func scaleIndicatorPixels(pixels, dpi int32) int32 { return (pixels*dpi + 48) / 96 }

func measureIndicatorBanner(hwnd uintptr, caption string, maxWidth, dpi int32) (int32, int32) {
	padX, padY := scaleIndicatorPixels(12, dpi), scaleIndicatorPixels(6, dpi)
	available := max(1, maxWidth-2*padX)
	bounds := winRect{Right: available, Bottom: scaleIndicatorPixels(18, dpi)}
	if dc, _, _ := procGetDC.Call(hwnd); dc != 0 {
		text, _ := syscall.UTF16PtrFromString(caption)
		procDrawTextW.Call(dc, uintptr(unsafe.Pointer(text)), ^uintptr(0), uintptr(unsafe.Pointer(&bounds)), bannerTextFlags|drawCalculateRect)
		procReleaseDC.Call(hwnd, dc)
	}
	return min(maxWidth, bounds.Right+2*padX), max(1, bounds.Bottom+2*padY)
}

var indicatorWndProc = syscall.NewCallback(func(hwnd uintptr, msg uint32, wParam, lParam uintptr) uintptr {
	ind := globalWinIndicator.Load()
	switch msg {
	case 0x0020: // WM_SETCURSOR
		if ind != nil && hwnd == ind.bannerHwnd.Load() {
			arrow, _, _ := procLoadCursorW.Call(0, arrowCursorID)
			procSetCursor.Call(arrow)
			return 1
		}
	case 0x0201: // WM_LBUTTONDOWN on banner
		if ind != nil && hwnd == ind.bannerHwnd.Load() {
			ind.mu.Lock()
			toggle := ind.onPause
			ind.mu.Unlock()
			if toggle != nil {
				go toggle()
			}
			return 0
		}
	case 0x000F: // WM_PAINT
		if ind != nil {
			var ps paintStruct
			hdc, _, _ := procBeginPaint.Call(hwnd, uintptr(unsafe.Pointer(&ps)))
			if hwnd == ind.borderHwnd.Load() {
				w := int32(ind.screenW.Load())
				h := int32(ind.screenH.Load())
				keyBrush, _, _ := procCreateSolidBrush.Call(0x00FF00FF) // Magenta color-key center
				full := winRect{0, 0, w, h}
				procFillRect.Call(hdc, uintptr(unsafe.Pointer(&full)), keyBrush)
				procDeleteObject.Call(keyBrush)

				col := uintptr(0x003539E5) // BGR bright red
				if ind.paused.Load() {
					col = 0x00327D2E // BGR green
				}
				bBrush, _, _ := procCreateSolidBrush.Call(col)
				edges := [4]winRect{
					{0, 0, w, 3},
					{0, h - 3, w, h},
					{0, 0, 3, h},
					{w - 3, 0, w, h},
				}
				for i := range edges {
					procFillRect.Call(hdc, uintptr(unsafe.Pointer(&edges[i])), bBrush)
				}
				procDeleteObject.Call(bBrush)
			} else if hwnd == ind.bannerHwnd.Load() {
				bgBrush, _, _ := procCreateSolidBrush.Call(0x00C2F4FF) // BGR #FFF4C2
				var rc winRect
				procGetClientRect.Call(hwnd, uintptr(unsafe.Pointer(&rc)))
				procFillRect.Call(hdc, uintptr(unsafe.Pointer(&rc)), bgBrush)
				procDeleteObject.Call(bgBrush)
				dpi := indicatorDPI(hwnd)
				padX, padY := scaleIndicatorPixels(12, dpi), scaleIndicatorPixels(6, dpi)
				rc.Left, rc.Top = padX, padY
				rc.Right, rc.Bottom = rc.Right-padX, rc.Bottom-padY
				procSetBkMode.Call(hdc, 1) // TRANSPARENT
				procSetTextColor.Call(hdc, 0x00141414)
				ind.mu.Lock()
				caption := ind.caption
				ind.mu.Unlock()
				u16, _ := syscall.UTF16PtrFromString(caption)
				procDrawTextW.Call(hdc, uintptr(unsafe.Pointer(u16)), ^uintptr(0), uintptr(unsafe.Pointer(&rc)), bannerTextFlags)
			}
			procEndPaint.Call(hwnd, uintptr(unsafe.Pointer(&ps)))
			return 0
		}
	}
	ret, _, _ := procDefWindowProcW.Call(hwnd, uintptr(msg), wParam, lParam)
	return ret
})

type winIndicator struct {
	mu                sync.Mutex
	caption           string
	paused            atomic.Bool
	onPause           func()
	onMouseOver       func()
	lastPhysMouseNano atomic.Int64
	borderHwnd        atomic.Uintptr
	bannerHwnd        atomic.Uintptr
	screenW           atomic.Int32
	screenH           atomic.Int32
	display           *winDisplayModes
	threadID          atomic.Uint32
	stopped           chan struct{}
	running           atomic.Bool
}

func (ind *winIndicator) isLocalMouseOverrideActive() bool {
	last := ind.lastPhysMouseNano.Load()
	return last != 0 && time.Since(time.Unix(0, last)) < 500*time.Millisecond
}

func (ind *winIndicator) Show(onPauseToggle func()) error {
	ind.mu.Lock()
	ind.paused.Store(false)
	ind.onPause = onPauseToggle
	ind.caption = platform.SessionIndicatorCaption(false)
	globalWinIndicator.Store(ind)
	if ind.stopped == nil {
		ind.lastPhysMouseNano.Store(0)
		ind.running.Store(true)
		ind.stopped = make(chan struct{})
		go ind.uiThreadLoop(ind.stopped)
	} else {
		if b := ind.borderHwnd.Load(); b != 0 {
			procInvalidateRect.Call(b, 0, 1)
		}
		if bn := ind.bannerHwnd.Load(); bn != 0 {
			procInvalidateRect.Call(bn, 0, 1)
		}
	}
	ind.mu.Unlock()
	return nil
}

func applyExcludeFromCapture(hwnd uintptr) {
	// WDA_EXCLUDEFROMCAPTURE = 0x11 (Windows 10 2004+); fallback WDA_MONITOR = 0x01
	r, _, _ := procSetWindowDisplayAffinity.Call(hwnd, 0x00000011)
	if r == 0 {
		procSetWindowDisplayAffinity.Call(hwnd, 0x00000001)
	}
}

func (ind *winIndicator) region() displayRegion {
	if target := ind.display.target.Load(); target != nil {
		return target.region
	}
	return displayRegion{w: systemMetric(0), h: systemMetric(1)}
}

func (ind *winIndicator) uiThreadLoop(stopped chan struct{}) {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	defer close(stopped)
	defer ind.threadID.Store(0)

	var msg winMsg
	// Create the message queue before publishing the thread ID to Hide.
	procPeekMessageW.Call(uintptr(unsafe.Pointer(&msg)), 0, 0, 0, 0)
	tid, _, _ := procGetCurrentThreadId.Call()
	ind.threadID.Store(uint32(tid))

	clsName, _ := syscall.UTF16PtrFromString("LetsAssistIndicatorOverlay")
	instance, _, _ := procGetModuleHandleW.Call(0)
	arrow, _, _ := procLoadCursorW.Call(0, arrowCursorID)
	wcx := wndClassExW{
		cbSize:        uint32(unsafe.Sizeof(wndClassExW{})),
		lpfnWndProc:   indicatorWndProc,
		hInstance:     instance,
		hCursor:       arrow,
		lpszClassName: clsName,
	}
	procRegisterClassExW.Call(uintptr(unsafe.Pointer(&wcx)))

	region := ind.region()
	ind.screenW.Store(region.w)
	ind.screenH.Store(region.h)

	const (
		wsPopup         = 0x80000000
		wsExTopmost     = 0x00000008
		wsExTransparent = 0x00000020
		wsExToolWindow  = 0x00000080
		wsExLayered     = 0x00080000
		wsExNoActivate  = 0x08000000
	)
	borderTitle, _ := syscall.UTF16PtrFromString("LetsAssist screen sharing border")
	border, _, _ := procCreateWindowExW.Call(
		wsExTopmost|wsExTransparent|wsExToolWindow|wsExLayered|wsExNoActivate,
		uintptr(unsafe.Pointer(clsName)),
		uintptr(unsafe.Pointer(borderTitle)),
		wsPopup,
		uintptr(region.x), uintptr(region.y), uintptr(region.w), uintptr(region.h), 0, 0, instance, 0,
	)
	if border != 0 {
		procSetLayeredWindowAttributes.Call(border, 0x00FF00FF, 255, 0x01) // LWA_COLORKEY
		applyExcludeFromCapture(border)
		ind.borderHwnd.Store(border)
		procShowWindow.Call(border, 4) // SW_SHOWNOACTIVATE
	}

	bannerTitle, _ := syscall.UTF16PtrFromString("LetsAssist indicator")
	banner, _, _ := procCreateWindowExW.Call(
		wsExTopmost|wsExToolWindow|wsExNoActivate,
		uintptr(unsafe.Pointer(clsName)),
		uintptr(unsafe.Pointer(bannerTitle)),
		wsPopup,
		uintptr(region.x+region.w/2), uintptr(region.y+8), 1, 1, 0, 0, instance, 0,
	)
	if banner != 0 {
		applyExcludeFromCapture(banner)
		ind.bannerHwnd.Store(banner)
	}

	hook, _, _ := procSetWindowsHookExW.Call(14 /* WH_MOUSE_LL */, llMouseHookCallback, instance, 0)

	var bannerCaption string
	var bannerDPI int32
	for ind.running.Load() {
		next := ind.region()
		regionChanged := next != region
		if regionChanged {
			region = next
			ind.screenW.Store(region.w)
			ind.screenH.Store(region.h)
			if border != 0 {
				procMoveWindow.Call(border, uintptr(region.x), uintptr(region.y), uintptr(region.w), uintptr(region.h), 1)
			}
		}
		if banner != 0 {
			ind.mu.Lock()
			caption := ind.caption
			ind.mu.Unlock()
			dpi := indicatorDPI(banner)
			if regionChanged || caption != bannerCaption || dpi != bannerDPI {
				width, height := measureIndicatorBanner(banner, caption, region.w, dpi)
				procMoveWindow.Call(banner, uintptr(region.x+(region.w-width)/2), uintptr(region.y+scaleIndicatorPixels(8, dpi)), uintptr(width), uintptr(height), 1)
				if bannerDPI == 0 {
					procShowWindow.Call(banner, 4) // SW_SHOWNOACTIVATE
				}
				bannerCaption, bannerDPI = caption, dpi
			}
		}
		for {
			r, _, _ := procPeekMessageW.Call(uintptr(unsafe.Pointer(&msg)), 0, 0, 0, 1)
			if r == 0 {
				break
			}
			if msg.message == 0x0012 { // WM_QUIT
				ind.running.Store(false)
				break
			}
			procTranslateMessage.Call(uintptr(unsafe.Pointer(&msg)))
			procDispatchMessageW.Call(uintptr(unsafe.Pointer(&msg)))
		}
		if ind.running.Load() {
			// The low-level mouse hook runs on this thread. Wake for incoming
			// messages immediately, with a timeout for monitor geometry changes.
			procMsgWaitForMultipleObjectsEx.Call(0, 0, 100, 0x04FF /* QS_ALLINPUT */, 0x0004 /* MWMO_INPUTAVAILABLE */)
		}
	}

	if hook != 0 {
		procUnhookWindowsHookEx.Call(hook)
	}
	if banner != 0 {
		procDestroyWindow.Call(banner)
		ind.bannerHwnd.Store(0)
	}
	if border != 0 {
		procDestroyWindow.Call(border)
		ind.borderHwnd.Store(0)
	}
}

func (ind *winIndicator) SetPaused(paused bool) {
	ind.paused.Store(paused)
	ind.mu.Lock()
	ind.caption = platform.SessionIndicatorCaption(paused)
	ind.mu.Unlock()
	if b := ind.borderHwnd.Load(); b != 0 {
		procInvalidateRect.Call(b, 0, 1)
	}
	if bn := ind.bannerHwnd.Load(); bn != 0 {
		procInvalidateRect.Call(bn, 0, 1)
	}
}

func (ind *winIndicator) SetOnLocalMouseOverride(fn func()) {
	ind.mu.Lock()
	ind.onMouseOver = fn
	ind.mu.Unlock()
}

func (ind *winIndicator) fireLocalMouseOverride() {
	ind.mu.Lock()
	fn := ind.onMouseOver
	ind.mu.Unlock()
	if fn != nil {
		fn()
	}
}

func (ind *winIndicator) Hide() {
	ind.mu.Lock()
	stopped := ind.stopped
	if stopped == nil {
		ind.mu.Unlock()
		return
	}
	ind.running.Store(false)
	if tid := ind.threadID.Load(); tid != 0 {
		procPostThreadMessageW.Call(uintptr(tid), 0, 0, 0) // WM_NULL wakes the message wait.
	}
	ind.mu.Unlock()
	<-stopped
	ind.mu.Lock()
	if ind.stopped == stopped {
		ind.stopped = nil
	}
	ind.mu.Unlock()
	globalWinIndicator.CompareAndSwap(ind, nil)
}

// --- WallpaperController (SystemParametersInfoW) ---

type winWallpaper struct {
	mu        sync.Mutex
	savedPath string
	hidden    bool
}

func (w *winWallpaper) Supported() bool { return true }

func (w *winWallpaper) Hide() error {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.hidden {
		return nil
	}
	var buf [windows.MAX_PATH]uint16
	r, _, _ := procSystemParametersInfoW.Call(0x0073 /* SPI_GETDESKWALLPAPER */, uintptr(len(buf)), uintptr(unsafe.Pointer(&buf[0])), 0)
	if r != 0 {
		w.savedPath = windows.UTF16ToString(buf[:])
	}
	empty, _ := syscall.UTF16PtrFromString("")
	procSystemParametersInfoW.Call(0x0014 /* SPI_SETDESKWALLPAPER */, 0, uintptr(unsafe.Pointer(empty)), 0)
	w.hidden = true
	return nil
}

func (w *winWallpaper) Restore() error {
	w.mu.Lock()
	defer w.mu.Unlock()
	if !w.hidden {
		return nil
	}
	if w.savedPath != "" {
		ptr, _ := syscall.UTF16PtrFromString(w.savedPath)
		procSystemParametersInfoW.Call(0x0014 /* SPI_SETDESKWALLPAPER */, 0, uintptr(unsafe.Pointer(ptr)), 0)
	}
	w.hidden = false
	return nil
}

// --- DisplayModeController (EnumDisplaySettingsExW / ChangeDisplaySettingsExW) ---

// --- PrivilegeManager (UAC Elevation Detection & ShellExecuteW "runas") ---

type winPrivileges struct{}

func (p *winPrivileges) NeedsElevationBanner() bool {
	tok := windows.GetCurrentProcessToken()
	return !tok.IsElevated()
}

func (p *winPrivileges) RestartElevated(args []string) error {
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	allArgs := append([]string{platform.ElevationRestartFlag, strconv.Itoa(os.Getpid())}, args...)
	verb, _ := syscall.UTF16PtrFromString("runas")
	file, _ := syscall.UTF16PtrFromString(exe)
	params, err := syscall.UTF16PtrFromString(windows.ComposeCommandLine(allArgs))
	if err != nil {
		return err
	}
	dir, _ := syscall.UTF16PtrFromString(filepath.Dir(exe))
	return windows.ShellExecute(0, verb, file, params, dir, windows.SW_SHOWNORMAL)
}

func (p *winPrivileges) WaitForElevationRestart(args []string) {
	if len(args) < 2 || args[0] != platform.ElevationRestartFlag {
		return
	}
	pid, err := strconv.ParseUint(args[1], 10, 32)
	if err != nil || pid == 0 || pid == uint64(os.Getpid()) {
		return
	}
	parent, err := windows.OpenProcess(windows.SYNCHRONIZE, false, uint32(pid))
	if err != nil {
		return // The previous instance has usually already exited.
	}
	defer windows.CloseHandle(parent)
	// Let the previous instance release its listeners during normal shutdown.
	// Bound the wait so a stuck process cannot prevent startup.
	_, _ = windows.WaitForSingleObject(parent, 5000)
}
