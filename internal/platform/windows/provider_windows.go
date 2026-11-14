//go:build windows

package windows

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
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
	shell32  = windows.NewLazySystemDLL("shell32.dll")
	kernel32 = windows.NewLazySystemDLL("kernel32.dll")

	procSendInput                  = user32.NewProc("SendInput")
	procGetSystemMetrics           = user32.NewProc("GetSystemMetrics")
	procSystemParametersInfoW      = user32.NewProc("SystemParametersInfoW")
	procEnumDisplaySettingsExW     = user32.NewProc("EnumDisplaySettingsExW")
	procChangeDisplaySettingsExW   = user32.NewProc("ChangeDisplaySettingsExW")
	procRegisterClassExW           = user32.NewProc("RegisterClassExW")
	procCreateWindowExW            = user32.NewProc("CreateWindowExW")
	procDefWindowProcW             = user32.NewProc("DefWindowProcW")
	procShowWindow                 = user32.NewProc("ShowWindow")
	procDestroyWindow              = user32.NewProc("DestroyWindow")
	procMoveWindow                 = user32.NewProc("MoveWindow")
	procInvalidateRect             = user32.NewProc("InvalidateRect")
	procBeginPaint                 = user32.NewProc("BeginPaint")
	procEndPaint                   = user32.NewProc("EndPaint")
	procFillRect                   = user32.NewProc("FillRect")
	procDrawTextW                  = user32.NewProc("DrawTextW")
	procSetLayeredWindowAttributes = user32.NewProc("SetLayeredWindowAttributes")
	procSetWindowDisplayAffinity   = user32.NewProc("SetWindowDisplayAffinity")
	procSetWindowsHookExW          = user32.NewProc("SetWindowsHookExW")
	procUnhookWindowsHookEx        = user32.NewProc("UnhookWindowsHookEx")
	procCallNextHookEx             = user32.NewProc("CallNextHookEx")
	procPeekMessageW               = user32.NewProc("PeekMessageW")
	procTranslateMessage           = user32.NewProc("TranslateMessage")
	procDispatchMessageW           = user32.NewProc("DispatchMessageW")
	procPostThreadMessageW         = user32.NewProc("PostThreadMessageW")
	procCreateSolidBrush           = gdi32.NewProc("CreateSolidBrush")
	procDeleteObject               = gdi32.NewProc("DeleteObject")
	procSetBkMode                  = gdi32.NewProc("SetBkMode")
	procSetTextColor               = gdi32.NewProc("SetTextColor")
	procShellExecuteW              = shell32.NewProc("ShellExecuteW")
	procGetCurrentThreadId         = kernel32.NewProc("GetCurrentThreadId")
)

// Provider implements platform.Provider on Windows 10/11 (x64 & ARM64).
type Provider struct {
	capDLL *winCaptureDLL
	ffDLL  *winFFmpegDLL

	indicator    *winIndicator
	wallpaper    *winWallpaper
	displayModes *winDisplayModes
	privileges   *winPrivileges
}

func NewProvider() *Provider {
	p := &Provider{
		capDLL:       loadCaptureDLL(),
		ffDLL:        loadFFmpegDLL(),
		indicator:    &winIndicator{},
		wallpaper:    &winWallpaper{},
		displayModes: &winDisplayModes{catalogID: 1},
		privileges:   &winPrivileges{},
	}
	return p
}

func (p *Provider) Name() string { return "windows-dxgi-d3d11va-ffmpeg" }

func (p *Provider) SupportedEncodeProfiles() []protocol.VideoCodecProfile {
	out := []protocol.VideoCodecProfile{
		protocol.CodecProfileH264Hardware,
		protocol.CodecProfileH264Software,
	}
	if p.ffDLL != nil && p.ffDLL.probeHEVC()&1 != 0 {
		out = append(out, protocol.CodecProfileHEVCHardware)
	}
	return out
}

func (p *Provider) SupportedDecodeProfiles() []protocol.VideoCodecProfile {
	out := []protocol.VideoCodecProfile{
		protocol.CodecProfileH264Hardware,
		protocol.CodecProfileH264Software,
	}
	if p.ffDLL != nil {
		hevc := p.ffDLL.probeHEVC()
		if hevc&2 != 0 {
			out = append(out, protocol.CodecProfileHEVCHardware)
		}
		if hevc&4 != 0 {
			out = append(out, protocol.CodecProfileHEVCSoftware)
		}
	}
	return out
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
	return &winCapturer{dll: p.capDLL, handle: handle}, nil
}

func (p *Provider) NewEncoder(profile protocol.VideoCodecProfile) (media.VideoEncoder, error) {
	if p.ffDLL == nil || p.ffDLL.err != nil {
		return nil, fmt.Errorf("windows: letsassist_ffmpeg.dll unavailable: %v", ffmpegErrOrNil(p.ffDLL))
	}
	return &winEncoder{dll: p.ffDLL, profile: profile}, nil
}

func (p *Provider) NewDecoder(profile protocol.VideoCodecProfile) (media.VideoDecoder, error) {
	if p.ffDLL == nil || p.ffDLL.err != nil {
		return nil, fmt.Errorf("windows: letsassist_ffmpeg.dll unavailable: %v", ffmpegErrOrNil(p.ffDLL))
	}
	return &winDecoder{dll: p.ffDLL, profile: profile}, nil
}

func (p *Provider) NewInputInjector() session.InputInjector {
	return &winInputInjector{indicator: p.indicator}
}

func (p *Provider) NewClipboard(app fyne.App) session.TextClipboard {
	return platform.NewFyneTextClipboard(app)
}

func (p *Provider) Indicator() platform.SessionIndicator         { return p.indicator }
func (p *Provider) Wallpaper() platform.WallpaperController      { return p.wallpaper }
func (p *Provider) DisplayModes() platform.DisplayModeController { return p.displayModes }
func (p *Provider) Privileges() platform.PrivilegeManager        { return p.privileges }
func (p *Provider) Permissions() platform.PermissionsChecker     { return platform.NoopPermissions{} }

func (p *Provider) TryWrapZeroCopyPresenter(_ fyne.Window, fallback media.VideoPresenter) media.VideoPresenter {
	if p.ffDLL == nil || p.ffDLL.err != nil {
		return fallback
	}
	return viewer.NewGLInteropVideoPresenter(&winGPUInterop{dll: p.ffDLL}, fallback)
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
	dll       *windows.LazyDLL
	open      *windows.LazyProc
	close     *windows.LazyProc
	monitors  *windows.LazyProc
	selectMon *windows.LazyProc
	frame     *windows.LazyProc
	cursor    *windows.LazyProc
	err       error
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
		dll:       dll,
		open:      dll.NewProc("la_win_capture_open"),
		close:     dll.NewProc("la_win_capture_close"),
		monitors:  dll.NewProc("la_win_capture_monitors"),
		selectMon: dll.NewProc("la_win_capture_select_monitor"),
		frame:     dll.NewProc("la_win_capture_frame"),
		cursor:    dll.NewProc("la_win_capture_cursor"),
	}
	d.err = dll.Load()
	return d
}

type winFFmpegDLL struct {
	dll       *windows.LazyDLL
	openCodec *windows.LazyProc
	openX264  *windows.LazyProc
	closeEnc  *windows.LazyProc
	sendBGRA  *windows.LazyProc
	sendNV12  *windows.LazyProc
	receive   *windows.LazyProc
	bitrate   *windows.LazyProc
	probeHevc *windows.LazyProc

	decOpenCodec *windows.LazyProc
	decClose     *windows.LazyProc
	decSend      *windows.LazyProc
	decReceive   *windows.LazyProc
	picFree      *windows.LazyProc
	picBGRA      *windows.LazyProc
	err          error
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
		openX264:     dll.NewProc("la_ffmpeg_open_x264"),
		closeEnc:     dll.NewProc("la_ffmpeg_close"),
		sendBGRA:     dll.NewProc("la_ffmpeg_send"),
		sendNV12:     dll.NewProc("la_ffmpeg_send_nv12"),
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
	mu     sync.Mutex
	dll    *winCaptureDLL
	handle uintptr
	buf    []byte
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
	r1, _, _ := c.dll.selectMon.Call(c.handle, uintptr(index))
	if int32(r1) != 0 {
		return fmt.Errorf("windows: failed to select monitor %d", index)
	}
	return nil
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

	const maxBytes = 4096 * 2304 * 4
	if len(c.buf) < maxBytes {
		c.buf = make([]byte, maxBytes)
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
	mu       sync.Mutex
	dll      *winFFmpegDLL
	profile  protocol.VideoCodecProfile
	cfg      media.EncoderConfig
	handle   uintptr
	hw       bool
	nv12Pack []byte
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
	if e.handle != 0 {
		e.dll.closeEnc.Call(e.handle)
		e.handle = 0
	}
	w, h := uint32(cfg.Width&^1), uint32(cfg.Height&^1)
	fps := cfg.FPS
	if fps == 0 {
		fps = 30
	}
	bitrate := cfg.BitrateBps
	if bitrate < 100_000 {
		bitrate = 2_000_000
	}
	codec := uint32(0)
	if cfg.Codec == protocol.VideoCodecHEVC || e.profile == protocol.CodecProfileHEVCHardware || e.profile == protocol.CodecProfileHEVCSoftware {
		codec = 1
	}
	forceSW := e.profile == protocol.CodecProfileH264Software || e.profile == protocol.CodecProfileHEVCSoftware

	var handle uintptr
	var errBuf [512]byte
	var r1 uintptr
	if forceSW && codec == 0 {
		r1, _, _ = e.dll.openX264.Call(uintptr(w), uintptr(h), uintptr(fps), 1, uintptr(bitrate),
			uintptr(unsafe.Pointer(&handle)), uintptr(unsafe.Pointer(&errBuf[0])), 512)
	} else {
		r1, _, _ = e.dll.openCodec.Call(uintptr(codec), 0, uintptr(w), uintptr(h), uintptr(fps), 1, uintptr(bitrate),
			uintptr(unsafe.Pointer(&handle)), uintptr(unsafe.Pointer(&errBuf[0])), 512)
	}
	if int32(r1) != 0 || handle == 0 {
		return fmt.Errorf("windows: encoder open failed: %s", cBytesToString(errBuf[:]))
	}
	e.handle = handle
	e.cfg = cfg
	e.cfg.Width = int(w)
	e.cfg.Height = int(h)
	e.hw = !forceSW
	return nil
}

func (e *winEncoder) UpdateBitrate(bitrateBps uint32) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle == 0 {
		return errors.New("windows: encoder closed")
	}
	r1, _, _ := e.dll.bitrate.Call(e.handle, uintptr(bitrateBps))
	rc := int32(r1)
	if rc == -2 {
		cfg := e.cfg
		cfg.BitrateBps = bitrateBps
		e.mu.Unlock()
		err := e.Configure(cfg)
		e.mu.Lock()
		return err
	}
	if rc < 0 {
		return errors.New("windows: encoder bitrate update failed")
	}
	e.cfg.BitrateBps = bitrateBps
	return nil
}

func (e *winEncoder) Encode(frame *media.RawFrame, forceKeyFrame bool) (*media.EncodedPacket, error) {
	if frame == nil {
		return nil, errors.New("windows: nil frame")
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle == 0 {
		return nil, errors.New("windows: encoder closed")
	}
	start := time.Now()
	fk := uintptr(0)
	if forceKeyFrame {
		fk = 1
	}

	var rSend uintptr
	switch frame.Format {
	case media.FormatBGRA:
		rSend, _, _ = e.dll.sendBGRA.Call(
			e.handle,
			uintptr(unsafe.Pointer(&frame.BGRA[0])),
			uintptr(len(frame.BGRA)),
			uintptr(frame.BGRAStride),
			uintptr(frame.TimestampMs),
			fk,
		)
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
		rSend, _, _ = e.dll.sendNV12.Call(
			e.handle,
			uintptr(unsafe.Pointer(&buf[0])),
			uintptr(len(buf)),
			uintptr(w),
			uintptr(frame.TimestampMs),
			fk,
		)
	default:
		return nil, fmt.Errorf("windows: unsupported raw format %v", frame.Format)
	}
	if int32(rSend) < 0 {
		return nil, errors.New("windows: encoder send failed")
	}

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
		return nil, errors.New("windows: encoder receive failed")
	}
	if int32(rRecv) > 0 || nBytes == 0 || dataPtr == 0 {
		return nil, nil
	}
	src := unsafe.Slice((*byte)(unsafe.Pointer(dataPtr)), int(nBytes))
	payload := make([]byte, len(src))
	copy(payload, src)
	durMs := uint32(33)
	if e.cfg.FPS > 0 {
		durMs = 1000 / e.cfg.FPS
	}
	return &media.EncodedPacket{
		Codec:          e.cfg.Codec,
		KeyFrame:       isKey != 0,
		Payload:        payload,
		Width:          e.cfg.Width,
		Height:         e.cfg.Height,
		TimestampMs:    uint64(pts),
		DurationMs:     durMs,
		EncodeDuration: time.Since(start),
		Hardware:       e.hw,
	}, nil
}

func (e *winEncoder) Close() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.handle != 0 {
		e.dll.closeEnc.Call(e.handle)
		e.handle = 0
	}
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
	if d.handle != 0 {
		d.dll.decClose.Call(d.handle)
		d.handle = 0
	}
	gpu := uintptr(1)
	if d.profile == protocol.CodecProfileH264Software || d.profile == protocol.CodecProfileHEVCSoftware {
		gpu = 0
	}
	var handle uintptr
	var errBuf [512]byte
	r1, _, _ := d.dll.decOpenCodec.Call(
		uintptr(cfg.Codec), uintptr(cfg.Width), uintptr(cfg.Height), gpu,
		uintptr(unsafe.Pointer(&handle)), uintptr(unsafe.Pointer(&errBuf[0])), 512,
	)
	if int32(r1) != 0 || handle == 0 {
		return fmt.Errorf("windows: decoder open failed: %s", cBytesToString(errBuf[:]))
	}
	d.handle = handle
	d.codec = cfg.Codec
	d.hw = gpu != 0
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
	rSend, _, _ := d.dll.decSend.Call(
		d.handle,
		uintptr(unsafe.Pointer(&msg.Payload[0])),
		uintptr(len(msg.Payload)),
		uintptr(msg.TimestampMs),
	)
	if int32(rSend) < 0 {
		return nil, errors.New("windows: decoder send failed")
	}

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
	0x5F: 0x47, 0x60: 0x48, 0x61: 0x49, 0x62: 0x52, 0x63: 0x53, 0x64: 0x56,
	0xE0: 0x1D, 0xE1: 0x2A, 0xE2: 0x38, 0xE3: 0xE05B,
	0xE4: 0xE01D, 0xE5: 0x36, 0xE6: 0xE038, 0xE7: 0xE05C,
}

type winInputInjector struct {
	mu        sync.Mutex
	enabled   bool
	indicator *winIndicator
}

func (in *winInputInjector) SetEnabled(enabled bool) {
	in.mu.Lock()
	in.enabled = enabled
	in.mu.Unlock()
}

func (in *winInputInjector) Inject(ev protocol.RemoteInputEvent) error {
	in.mu.Lock()
	en := in.enabled
	in.mu.Unlock()
	if !en {
		return nil
	}

	if ev.Kind == protocol.InputKindMouseMove || ev.Kind == protocol.InputKindMouseButton || ev.Kind == protocol.InputKindMouseWheel {
		if in.indicator != nil && in.indicator.isLocalMouseOverrideActive() {
			in.indicator.fireLocalMouseOverride()
			return nil
		}
	}

	switch ev.Kind {
	case protocol.InputKindMouseMove:
		pkt := mouseInputPacket{
			inputType: inputMouse,
			mi: mouseInput{
				dx:      int32(ev.NormX),
				dy:      int32(ev.NormY),
				dwFlags: mouseEventMove | mouseEventAbsolute | mouseEventVirtualDesk,
			},
		}
		procSendInput.Call(1, uintptr(unsafe.Pointer(&pkt)), unsafe.Sizeof(pkt))

	case protocol.InputKindMouseButton:
		var flags, data uint32
		down := ev.Action == protocol.InputActionPress
		switch ev.Button {
		case protocol.MouseButtonLeft:
			if down {
				flags = mouseEventLeftDown
			} else {
				flags = mouseEventLeftUp
			}
		case protocol.MouseButtonRight:
			if down {
				flags = mouseEventRightDown
			} else {
				flags = mouseEventRightUp
			}
		case protocol.MouseButtonMiddle:
			if down {
				flags = mouseEventMiddleDown
			} else {
				flags = mouseEventMiddleUp
			}
		case protocol.MouseButtonBack:
			data = 1
			if down {
				flags = mouseEventXDown
			} else {
				flags = mouseEventXUp
			}
		case protocol.MouseButtonForward:
			data = 2
			if down {
				flags = mouseEventXDown
			} else {
				flags = mouseEventXUp
			}
		}
		if flags != 0 {
			pkt := mouseInputPacket{
				inputType: inputMouse,
				mi:        mouseInput{mouseData: data, dwFlags: flags},
			}
			procSendInput.Call(1, uintptr(unsafe.Pointer(&pkt)), unsafe.Sizeof(pkt))
		}

	case protocol.InputKindMouseWheel:
		pkt := mouseInputPacket{
			inputType: inputMouse,
			mi: mouseInput{
				mouseData: uint32(ev.WheelDelta),
				dwFlags:   mouseEventWheel,
			},
		}
		procSendInput.Call(1, uintptr(unsafe.Pointer(&pkt)), unsafe.Sizeof(pkt))

	case protocol.InputKindKey:
		if ev.HIDUsagePage != 0x07 || ev.HIDUsageID >= 256 {
			return nil
		}
		sc := hidToWinScanCode[ev.HIDUsageID]
		if sc == 0 {
			return nil
		}
		flags := uint32(keyEventScanCode)
		if sc&0xE000 == 0xE000 {
			flags |= keyEventExtendedKey
			sc &= 0xFF
		}
		if ev.Action == protocol.InputActionRelease {
			flags |= keyEventKeyUp
		}
		pkt := keyInputPacket{
			inputType: inputKeyboard,
			ki:        keybdInput{wScan: sc, dwFlags: flags},
		}
		procSendInput.Call(1, uintptr(unsafe.Pointer(&pkt)), unsafe.Sizeof(pkt))

	case protocol.InputKindText:
		r := rune(ev.CodePoint)
		u16, err := syscall.UTF16FromString(string(r))
		if err != nil {
			return err
		}
		for _, ch := range u16 {
			if ch == 0 {
				continue
			}
			down := keyInputPacket{
				inputType: inputKeyboard,
				ki:        keybdInput{wScan: ch, dwFlags: keyEventUnicode},
			}
			up := keyInputPacket{
				inputType: inputKeyboard,
				ki:        keybdInput{wScan: ch, dwFlags: keyEventUnicode | keyEventKeyUp},
			}
			procSendInput.Call(1, uintptr(unsafe.Pointer(&down)), unsafe.Sizeof(down))
			procSendInput.Call(1, uintptr(unsafe.Pointer(&up)), unsafe.Sizeof(up))
		}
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
}

var indicatorWndProc = syscall.NewCallback(func(hwnd uintptr, msg uint32, wParam, lParam uintptr) uintptr {
	ind := globalWinIndicator.Load()
	switch msg {
	case 0x0201: // WM_LBUTTONDOWN on banner
		if ind != nil && hwnd == ind.bannerHwnd.Load() {
			ind.mu.Lock()
			disc := ind.onDisconnect
			ind.mu.Unlock()
			if disc != nil {
				go disc()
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
				rc := winRect{0, 0, 420, 30}
				procFillRect.Call(hdc, uintptr(unsafe.Pointer(&rc)), bgBrush)
				procDeleteObject.Call(bgBrush)
				procSetBkMode.Call(hdc, 1) // TRANSPARENT
				procSetTextColor.Call(hdc, 0x00141414)
				ind.mu.Lock()
				caption := ind.caption
				ind.mu.Unlock()
				u16, _ := syscall.UTF16PtrFromString(caption)
				procDrawTextW.Call(hdc, uintptr(unsafe.Pointer(u16)), ^uintptr(0), uintptr(unsafe.Pointer(&rc)), 0x25) // DT_CENTER|DT_VCENTER|DT_SINGLELINE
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
	peerName          string
	paused            atomic.Bool
	onDisconnect      func()
	onMouseOver       func()
	lastPhysMouseNano atomic.Int64
	borderHwnd        atomic.Uintptr
	bannerHwnd        atomic.Uintptr
	screenW           atomic.Int32
	screenH           atomic.Int32
	threadID          atomic.Uint32
	running           atomic.Bool
}

func (ind *winIndicator) isLocalMouseOverrideActive() bool {
	last := ind.lastPhysMouseNano.Load()
	return last != 0 && time.Since(time.Unix(0, last)) < 500*time.Millisecond
}

func (ind *winIndicator) Show(peerName string, _ func() bool, onDisconnect func()) error {
	ind.mu.Lock()
	ind.peerName = peerName
	ind.paused.Store(false)
	ind.onDisconnect = onDisconnect
	ind.caption = fmt.Sprintf("LetsAssist — %s (Active) • Click to stop", peerName)
	ind.mu.Unlock()

	globalWinIndicator.Store(ind)
	if ind.running.CompareAndSwap(false, true) {
		go ind.uiThreadLoop()
	} else {
		if b := ind.borderHwnd.Load(); b != 0 {
			procInvalidateRect.Call(b, 0, 1)
		}
		if bn := ind.bannerHwnd.Load(); bn != 0 {
			procInvalidateRect.Call(bn, 0, 1)
		}
	}
	return nil
}

func applyExcludeFromCapture(hwnd uintptr) {
	// WDA_EXCLUDEFROMCAPTURE = 0x11 (Windows 10 2004+); fallback WDA_MONITOR = 0x01
	r, _, _ := procSetWindowDisplayAffinity.Call(hwnd, 0x00000011)
	if r == 0 {
		procSetWindowDisplayAffinity.Call(hwnd, 0x00000001)
	}
}

func (ind *winIndicator) uiThreadLoop() {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	defer ind.running.Store(false)

	tid, _, _ := procGetCurrentThreadId.Call()
	ind.threadID.Store(uint32(tid))

	clsName, _ := syscall.UTF16PtrFromString("LetsAssistIndicatorOverlay")
	wcx := wndClassExW{
		cbSize:        uint32(unsafe.Sizeof(wndClassExW{})),
		lpfnWndProc:   indicatorWndProc,
		lpszClassName: clsName,
	}
	procRegisterClassExW.Call(uintptr(unsafe.Pointer(&wcx)))

	sw, _, _ := procGetSystemMetrics.Call(0)
	sh, _, _ := procGetSystemMetrics.Call(1)
	ind.screenW.Store(int32(sw))
	ind.screenH.Store(int32(sh))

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
		0, 0, sw, sh, 0, 0, 0, 0,
	)
	if border != 0 {
		procSetLayeredWindowAttributes.Call(border, 0x00FF00FF, 255, 0x01) // LWA_COLORKEY
		applyExcludeFromCapture(border)
		ind.borderHwnd.Store(border)
		procShowWindow.Call(border, 4) // SW_SHOWNOACTIVATE
	}

	bx := (int(sw) - 420) / 2
	bannerTitle, _ := syscall.UTF16PtrFromString("LetsAssist indicator")
	banner, _, _ := procCreateWindowExW.Call(
		wsExTopmost|wsExToolWindow|wsExNoActivate,
		uintptr(unsafe.Pointer(clsName)),
		uintptr(unsafe.Pointer(bannerTitle)),
		wsPopup,
		uintptr(bx), 8, 420, 30, 0, 0, 0, 0,
	)
	if banner != 0 {
		applyExcludeFromCapture(banner)
		ind.bannerHwnd.Store(banner)
		procShowWindow.Call(banner, 4)
	}

	hook, _, _ := procSetWindowsHookExW.Call(14 /* WH_MOUSE_LL */, llMouseHookCallback, 0, 0)

	var msg winMsg
	for ind.running.Load() {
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
		time.Sleep(15 * time.Millisecond)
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
	state := "Active"
	if paused {
		state = "Paused"
	}
	ind.caption = fmt.Sprintf("LetsAssist — %s (%s) • Click to stop", ind.peerName, state)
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
	if ind.running.Swap(false) {
		if tid := ind.threadID.Load(); tid != 0 {
			procPostThreadMessageW.Call(uintptr(tid), 0x0012 /* WM_QUIT */, 0, 0)
		}
	}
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

type devModeW struct {
	dmDeviceName    [32]uint16
	dmSpecVersion   uint16
	dmDriverVersion uint16
	dmSize          uint16
	dmDriverExtra   uint16
	dmFields        uint32
	_               [16]byte
	dmColor         int16
	dmDuplex        int16
	dmYResolution   int16
	dmTTOption      int16
	dmCollate       int16
	dmFormName      [32]uint16
	dmLogPixels     uint16
	dmBitsPerPel    uint32
	dmPelsWidth     uint32
	dmPelsHeight    uint32
	dmDisplayFlags  uint32
	dmDisplayFreq   uint32
	_               [40]byte
}

type winDisplayModes struct {
	mu        sync.Mutex
	catalogID uint32
	seq       uint32
	modes     []protocol.ResolutionMode
	origMode  *protocol.ResolutionMode
}

func (dm *winDisplayModes) Supported() bool { return true }

func (dm *winDisplayModes) CatalogWire() (string, error) {
	dm.mu.Lock()
	defer dm.mu.Unlock()
	dm.seq++
	return dm.catalogWireLocked(dm.seq)
}

func (dm *winDisplayModes) catalogWireLocked(seq uint32) (string, error) {
	if seq == 0 {
		dm.seq++
		seq = dm.seq
	} else {
		dm.seq = seq
	}

	var cur devModeW
	cur.dmSize = uint16(unsafe.Sizeof(cur))
	procEnumDisplaySettingsExW.Call(0, ^uintptr(0) /* ENUM_CURRENT_SETTINGS = -1 */, uintptr(unsafe.Pointer(&cur)), 0)

	var modes []protocol.ResolutionMode
	var selected uint32
	for idx := uintptr(0); idx < 512 && len(modes) < 64; idx++ {
		var m devModeW
		m.dmSize = uint16(unsafe.Sizeof(m))
		r, _, _ := procEnumDisplaySettingsExW.Call(0, idx, uintptr(unsafe.Pointer(&m)), 0)
		if r == 0 {
			break
		}
		if m.dmPelsWidth < 640 || m.dmPelsHeight < 480 || m.dmBitsPerPel < 24 {
			continue
		}
		dup := false
		for _, ex := range modes {
			if ex.Width == m.dmPelsWidth && ex.Height == m.dmPelsHeight {
				dup = true
				break
			}
		}
		if dup {
			continue
		}
		rm := protocol.ResolutionMode{
			Width:          m.dmPelsWidth,
			Height:         m.dmPelsHeight,
			PhysicalWidth:  m.dmPelsWidth,
			PhysicalHeight: m.dmPelsHeight,
		}
		if m.dmPelsWidth == cur.dmPelsWidth && m.dmPelsHeight == cur.dmPelsHeight {
			selected = uint32(len(modes) + 1)
			if dm.origMode == nil {
				orig := rm
				dm.origMode = &orig
			}
		}
		modes = append(modes, rm)
	}
	if len(modes) == 0 {
		return "", errors.New("windows: no display modes enumerated")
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

func (dm *winDisplayModes) ApplyWire(setPayload string) (string, error) {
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
		return "", errors.New("windows: expected resolution set command")
	}
	dm.mu.Lock()
	if msg.CatalogID != dm.catalogID || msg.Selected == 0 || int(msg.Selected) > len(dm.modes) {
		dm.mu.Unlock()
		return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{Kind: protocol.ResMsgError, Sequence: msg.Sequence})
	}
	target := dm.modes[msg.Selected-1]
	dm.mu.Unlock()

	if !applyWinDisplaySize(target.Width, target.Height) {
		return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{Kind: protocol.ResMsgError, Sequence: msg.Sequence})
	}
	dm.mu.Lock()
	defer dm.mu.Unlock()
	return dm.catalogWireLocked(msg.Sequence)
}

func applyWinDisplaySize(w, h uint32) bool {
	var m devModeW
	m.dmSize = uint16(unsafe.Sizeof(m))
	m.dmFields = 0x00080000 | 0x00100000 // DM_PELSWIDTH | DM_PELSHEIGHT
	m.dmPelsWidth = w
	m.dmPelsHeight = h
	r, _, _ := procChangeDisplaySettingsExW.Call(0, uintptr(unsafe.Pointer(&m)), 0, 0x00000004 /* CDS_FULLSCREEN */, 0)
	return int32(r) == 0 // DISP_CHANGE_SUCCESSFUL
}

func (dm *winDisplayModes) Restore() {
	dm.mu.Lock()
	orig := dm.origMode
	dm.origMode = nil
	dm.mu.Unlock()
	if orig != nil {
		procChangeDisplaySettingsExW.Call(0, 0, 0, 0, 0)
	}
}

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
	allArgs := append([]string{"--elevation-restart"}, args...)
	verb, _ := syscall.UTF16PtrFromString("runas")
	file, _ := syscall.UTF16PtrFromString(exe)
	paramStr := strings.Join(allArgs, " ")
	params, _ := syscall.UTF16PtrFromString(paramStr)
	dir, _ := syscall.UTF16PtrFromString(filepath.Dir(exe))
	r, _, _ := procShellExecuteW.Call(0, uintptr(unsafe.Pointer(verb)), uintptr(unsafe.Pointer(file)),
		uintptr(unsafe.Pointer(params)), uintptr(unsafe.Pointer(dir)), 1 /* SW_SHOWNORMAL */)
	if r <= 32 {
		return fmt.Errorf("windows: UAC elevation declined or failed (code=%d)", r)
	}
	return nil
}
