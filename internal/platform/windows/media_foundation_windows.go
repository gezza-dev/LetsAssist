//go:build windows

package windows

import (
	"errors"
	"fmt"
	"runtime"
	"slices"
	"sync"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

type mfDLL struct {
	open, close, submit, receive, bitrate *windows.LazyProc
	probeOnce                             sync.Once
	canEncode, canDecode                  bool
}

func loadMediaFoundation() *mfDLL {
	dll := windows.NewLazyDLL(resolveRuntimeDLL("letsassist_mf.dll"))
	d := &mfDLL{
		open: dll.NewProc("la_win_mf_open"), close: dll.NewProc("la_win_mf_close"),
		submit: dll.NewProc("la_win_mf_submit"), receive: dll.NewProc("la_win_mf_receive"),
		bitrate: dll.NewProc("la_win_mf_bitrate"),
	}
	for _, proc := range []*windows.LazyProc{d.open, d.close, d.submit, d.receive, d.bitrate} {
		if proc.Find() != nil {
			return nil
		}
	}
	return d
}

func (d *mfDLL) probe() {
	d.probeOnce.Do(func() {
		var c mfCodec
		d.canEncode = c.open(d, true, 640, 360, 30, 2_000_000) == nil
		c.close()
		d.canDecode = c.open(d, false, 640, 360, 30, 0) == nil
		c.close()
	})
}

func addMFSoftwareProfile(profiles []protocol.VideoCodecProfile, available bool) []protocol.VideoCodecProfile {
	if available && !slices.Contains(profiles, protocol.CodecProfileH264Software) {
		return append(profiles, protocol.CodecProfileH264Software)
	}
	return profiles
}

// mfCodec keeps the transform and its COM apartment on the same OS thread.
// Its owner serializes Configure, processing, and Close.
type mfCodec struct {
	work   chan func()
	done   chan struct{}
	handle uintptr
	dll    *mfDLL
}

func (c *mfCodec) run(fn func()) {
	finished := make(chan struct{})
	c.work <- func() {
		fn()
		close(finished)
	}
	<-finished
}

func (c *mfCodec) open(d *mfDLL, encoder bool, width, height int, fps, bitrate uint32) error {
	c.close()
	c.work, c.done, c.dll = make(chan func()), make(chan struct{}), d
	work, done := c.work, c.done
	go func() {
		runtime.LockOSThread()
		defer close(done)
		defer runtime.UnlockOSThread()
		for fn := range work {
			fn()
		}
	}()

	var err error
	c.run(func() {
		var encode uintptr
		if encoder {
			encode = 1
		}
		result, _, _ := d.open.Call(encode, uintptr(width), uintptr(height), uintptr(fps),
			uintptr(bitrate), uintptr(unsafe.Pointer(&c.handle)))
		err = mfError("open H.264 transform", result)
	})
	if err != nil {
		c.close()
	}
	return err
}

func (c *mfCodec) close() {
	if c.work == nil {
		return
	}
	c.run(func() {
		if c.handle != 0 {
			c.dll.close.Call(c.handle)
			c.handle = 0
		}
	})
	close(c.work)
	<-c.done
	c.work, c.done = nil, nil
}

func mfError(operation string, result uintptr) error {
	if int32(result) >= 0 {
		return nil
	}
	return fmt.Errorf("windows: Media Foundation %s: HRESULT 0x%08X", operation, uint32(result))
}

type mfOutput struct {
	data      []byte
	timestamp uint64
	key       bool
}

func (c *mfCodec) process(data []byte, stride int, timestamp uint64, key bool, limit int) (mfOutput, error) {
	if c.work == nil || len(data) == 0 {
		return mfOutput{}, errors.New("windows: Media Foundation has no configured transform or input")
	}
	var output mfOutput
	var err error
	c.run(func() {
		var force uintptr
		if key {
			force = 1
		}
		result, _, _ := c.dll.submit.Call(c.handle, uintptr(unsafe.Pointer(&data[0])),
			uintptr(len(data)), uintptr(stride), uintptr(timestamp), force)
		runtime.KeepAlive(data)
		if err = mfError("submit H.264 sample", result); err != nil {
			return
		}
		var addr uintptr
		var length, keyFrame uint32
		var pts int64
		result, _, _ = c.dll.receive.Call(c.handle, uintptr(unsafe.Pointer(&addr)), uintptr(unsafe.Pointer(&length)),
			uintptr(unsafe.Pointer(&pts)), uintptr(unsafe.Pointer(&keyFrame)))
		if err = mfError("receive H.264 output", result); err != nil || result != 0 {
			return
		}
		if addr == 0 || length == 0 || int(length) > limit {
			err = errors.New("windows: invalid Media Foundation output length")
			return
		}
		output = mfOutput{
			data:      slices.Clone(unsafe.Slice((*byte)(unsafe.Pointer(addr)), int(length))),
			timestamp: uint64(max(0, pts)), key: keyFrame != 0,
		}
	})
	return output, err
}

type mfEncoder struct {
	mu      sync.Mutex
	dll     *mfDLL
	capture *winCaptureDLL
	codec   mfCodec
	cfg     media.EncoderConfig
	pixels  []byte
}

func (*mfEncoder) Profile() protocol.VideoCodecProfile { return protocol.CodecProfileH264Software }
func (*mfEncoder) IsHardware() bool                    { return false }

func (e *mfEncoder) Configure(cfg media.EncoderConfig) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if cfg.Codec != protocol.VideoCodecH264 {
		return errors.New("windows: Media Foundation fallback supports H.264")
	}
	cfg.Width &= ^1
	cfg.Height &= ^1
	if cfg.FPS == 0 {
		cfg.FPS = 30
	}
	if cfg.BitrateBps < 100_000 {
		cfg.BitrateBps = 2_000_000
	}
	e.cfg = cfg
	return e.codec.open(e.dll, true, cfg.Width, cfg.Height, cfg.FPS, cfg.BitrateBps)
}

func (e *mfEncoder) UpdateBitrate(bps uint32) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.codec.work == nil {
		return errors.New("windows: Media Foundation encoder is unconfigured")
	}
	if e.cfg.BitrateBps == bps {
		return nil
	}
	var err error
	e.codec.run(func() {
		r, _, _ := e.dll.bitrate.Call(e.codec.handle, uintptr(bps))
		err = mfError("set H.264 bitrate", r)
	})
	if err != nil {
		return err
	}
	e.cfg.BitrateBps = bps
	return nil
}

func (e *mfEncoder) Encode(frame *media.RawFrame, key bool) (*media.EncodedPacket, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	w, h := e.cfg.Width, e.cfg.Height
	if e.codec.work == nil || frame == nil || w != frame.Width&^1 || h != frame.Height&^1 {
		return nil, errors.New("windows: invalid frame for Media Foundation encoder")
	}
	started := time.Now()
	data, stride, err := e.frameBytes(frame)
	if err != nil {
		return nil, err
	}
	out, err := e.codec.process(data, stride, frame.TimestampMs, key, protocol.VideoWireMaxPayloadSize)
	if err != nil || out.data == nil {
		return nil, err
	}
	return &media.EncodedPacket{
		Codec: protocol.VideoCodecH264, KeyFrame: out.key, Payload: out.data,
		Width: w, Height: h, TimestampMs: out.timestamp, DurationMs: 1000 / e.cfg.FPS,
		EncodeDuration: time.Since(started),
	}, nil
}

func (e *mfEncoder) frameBytes(frame *media.RawFrame) ([]byte, int, error) {
	w, h := e.cfg.Width, e.cfg.Height
	if frame.GPUHandle != 0 {
		if e.capture == nil || !e.capture.hasSurfaces {
			return nil, 0, errors.New("windows: no capture surface reader")
		}
		stride := 4 * frame.Width
		size := stride * frame.Height
		e.pixels = slices.Grow(e.pixels[:0], size)[:size]
		r, _, _ := e.capture.surfaceBGRA.Call(frame.GPUHandle, uintptr(unsafe.Pointer(&e.pixels[0])), uintptr(stride))
		if int32(r) != 0 {
			return nil, 0, errors.New("windows: Media Foundation capture readback failed")
		}
		return e.pixels, stride, nil
	}
	switch frame.Format {
	case media.FormatBGRA:
		pitch := frame.BGRAStride
		if pitch >= w*4 && pitch <= len(frame.BGRA)/h {
			return frame.BGRA[:pitch*h], pitch, nil
		}
	case media.FormatNV12:
		if frame.YStride >= w && frame.YStride <= len(frame.YPlane)/h &&
			frame.UVStride >= w && frame.UVStride <= len(frame.UVPlane)/(h/2) {
			size := w * (h + h/2)
			e.pixels = slices.Grow(e.pixels[:0], size)[:size]
			for row := 0; row < h; row++ {
				copy(e.pixels[row*w:(row+1)*w], frame.YPlane[row*frame.YStride:row*frame.YStride+w])
			}
			for row := 0; row < h/2; row++ {
				copy(e.pixels[(h+row)*w:(h+row+1)*w], frame.UVPlane[row*frame.UVStride:row*frame.UVStride+w])
			}
			return e.pixels, 0, nil
		}
	}
	return nil, 0, errors.New("windows: invalid Media Foundation input pixels")
}

func (e *mfEncoder) Close() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.codec.close()
	e.pixels = nil
	return nil
}

type mfDecoder struct {
	// The outer Windows decoder serializes calls and chooses the backend.
	dll    *mfDLL
	codec  mfCodec
	width  int
	height int
}

func (*mfDecoder) Profile() protocol.VideoCodecProfile { return protocol.CodecProfileH264Software }
func (*mfDecoder) IsHardware() bool                    { return false }

func (d *mfDecoder) Configure(cfg protocol.VideoEncoderConfiguration) error {
	if cfg.Codec != protocol.VideoCodecH264 {
		return errors.New("windows: Media Foundation fallback supports H.264")
	}
	d.width, d.height = int(cfg.Width), int(cfg.Height)
	fps := uint32(30)
	if cfg.FPSNum != 0 && cfg.FPSDen != 0 {
		fps = max(1, cfg.FPSNum/cfg.FPSDen)
	}
	return d.codec.open(d.dll, false, d.width, d.height, fps, 0)
}

func (d *mfDecoder) Decode(msg protocol.VideoWireMessage) (*media.DecodedFrame, error) {
	if msg.MessageType != protocol.VideoMsgFrame || len(msg.Payload) == 0 {
		return nil, nil
	}
	w, h := d.width, d.height
	size := w * (h + h/2)
	out, err := d.codec.process(msg.Payload, 0, msg.TimestampMs, msg.KeyFrame, size)
	if err != nil || out.data == nil {
		return nil, err
	}
	if len(out.data) != size {
		return nil, errors.New("windows: invalid Media Foundation NV12 output")
	}
	return &media.DecodedFrame{
		Width: w, Height: h, Format: media.FormatNV12, Codec: protocol.VideoCodecH264,
		YPlane: out.data[:w*h], UVPlane: out.data[w*h:], YStride: w, UVStride: w,
		TimestampMs: out.timestamp,
	}, nil
}

func (d *mfDecoder) Close() error {
	d.codec.close()
	return nil
}

type windowsVideoDecoder struct {
	mu      sync.Mutex
	primary media.VideoDecoder
	mf      *mfDLL
	current media.VideoDecoder
	cfg     protocol.VideoEncoderConfiguration
}

func (d *windowsVideoDecoder) Profile() protocol.VideoCodecProfile {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.current != nil {
		return d.current.Profile()
	}
	if d.primary != nil {
		return d.primary.Profile()
	}
	return protocol.CodecProfileH264Software
}

func (d *windowsVideoDecoder) IsHardware() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.current != nil && d.current.IsHardware()
}

func (d *windowsVideoDecoder) Configure(cfg protocol.VideoEncoderConfiguration) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.closeCurrent()
	d.cfg = cfg
	if d.primary != nil {
		if err := d.primary.Configure(cfg); err != nil {
			_ = d.primary.Close()
			return d.useMF(err)
		}
		d.current = d.primary
		return nil
	}
	return d.useMF(errors.New("windows: FFmpeg decoder unavailable"))
}

func (d *windowsVideoDecoder) useMF(cause error) error {
	if d.mf == nil || d.cfg.Codec != protocol.VideoCodecH264 {
		return cause
	}
	native := &mfDecoder{dll: d.mf}
	if err := native.Configure(d.cfg); err != nil {
		return errors.Join(cause, err)
	}
	d.closeCurrent()
	d.current = native
	return nil
}

func (d *windowsVideoDecoder) Decode(msg protocol.VideoWireMessage) (*media.DecodedFrame, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.current == nil {
		return nil, errors.New("windows: video decoder is unconfigured")
	}
	frame, err := d.current.Decode(msg)
	if err == nil || d.current != d.primary {
		return frame, err
	}
	if fallbackErr := d.useMF(err); fallbackErr != nil {
		return nil, fallbackErr
	}
	if msg.KeyFrame {
		return d.current.Decode(msg)
	}
	return nil, err // The receiver requests a new keyframe when a delta cannot be decoded.
}

func (d *windowsVideoDecoder) closeCurrent() {
	if d.current != nil {
		_ = d.current.Close()
		d.current = nil
	}
}

func (d *windowsVideoDecoder) Close() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.closeCurrent()
	return nil
}
