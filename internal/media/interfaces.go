package media

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

// ErrCaptureStopped marks a fatal screen capture error (e.g. Wayland portal closed
// or captured display removed) that should terminate the sender pipeline cleanly.
var ErrCaptureStopped = errors.New("screen capture stopped")

// PixelFormat identifies the layout of raw or decoded video frames.
type PixelFormat uint8

const (
	FormatNV12 PixelFormat = iota + 1
	FormatBGRA
	FormatRGBA
)

func (f PixelFormat) String() string {
	switch f {
	case FormatNV12:
		return "NV12"
	case FormatBGRA:
		return "BGRA"
	case FormatRGBA:
		return "RGBA"
	default:
		return "Unknown"
	}
}

// QualityPreset maps to the wire MsgVideoQuality values ("quality", "balanced", "data-saver").
type QualityPreset uint8

const (
	QualityBalanced QualityPreset = iota
	QualityHigh
	QualityDataSaver
)

func (q QualityPreset) WireName() string {
	switch q {
	case QualityHigh:
		return "quality"
	case QualityDataSaver:
		return "data-saver"
	default:
		return "balanced"
	}
}

func ParseQualityPreset(wire string) (QualityPreset, bool) {
	switch strings.ToLower(strings.TrimSpace(wire)) {
	case "quality":
		return QualityHigh, true
	case "balanced":
		return QualityBalanced, true
	case "data-saver":
		return QualityDataSaver, true
	default:
		return QualityBalanced, false
	}
}

// QualityProfile defines initial/min/max bitrate and target FPS for a QualityPreset.
type QualityProfile struct {
	InitialBitrateBps   uint32
	MinBitrateBps       uint32
	MaxBitrateBps       uint32
	TargetFPS           uint32
	IdleFPS             uint32
	MaxWidth, MaxHeight int
}

// ProfileForPreset returns the encoder rate-control envelope for a preset and pixel area.
func ProfileForPreset(preset QualityPreset, width, height int) QualityProfile {
	pixels := width * height
	highRes := pixels >= 2560*1440
	switch preset {
	case QualityHigh:
		if highRes {
			return QualityProfile{
				InitialBitrateBps: 8_000_000,
				MinBitrateBps:     1_500_000,
				MaxBitrateBps:     24_000_000,
				TargetFPS:         60,
			}
		}
		return QualityProfile{
			InitialBitrateBps: 5_000_000,
			MinBitrateBps:     1_000_000,
			MaxBitrateBps:     16_000_000,
			TargetFPS:         60,
		}
	case QualityDataSaver:
		return QualityProfile{
			InitialBitrateBps: 1_000_000,
			MinBitrateBps:     350_000,
			MaxBitrateBps:     2_500_000,
			TargetFPS:         20,
		}
	default: // QualityBalanced
		if highRes {
			return QualityProfile{
				InitialBitrateBps: 4_500_000,
				MinBitrateBps:     900_000,
				MaxBitrateBps:     12_000_000,
				TargetFPS:         30,
			}
		}
		return QualityProfile{
			InitialBitrateBps: 3_000_000,
			MinBitrateBps:     600_000,
			MaxBitrateBps:     8_000_000,
			TargetFPS:         30,
		}
	}
}

// MonitorInfo describes a local display available for capture.
type MonitorInfo struct {
	Index     int
	ID        string
	Name      string
	X         int
	Y         int
	Width     int
	Height    int
	Scale     float32
	RefreshHz int
	Primary   bool
}

// RawFrame represents a captured desktop frame (NV12 or BGRA, plus optional zero-copy GPU handle).
type RawFrame struct {
	Width       int
	Height      int
	Format      PixelFormat
	YPlane      []byte
	UVPlane     []byte
	BGRA        []byte
	YStride     int
	UVStride    int
	BGRAStride  int
	TimestampMs uint64
	GPUHandle   uintptr

	releaseOnce sync.Once
	ReleaseFn   func()
}

// Release frees any underlying OS/C buffer or GPU surface idempotently.
func (f *RawFrame) Release() {
	if f == nil {
		return
	}
	f.releaseOnce.Do(func() {
		if f.ReleaseFn != nil {
			f.ReleaseFn()
		}
	})
}

// EncodedPacket holds an encoded H.264 or HEVC access unit ready for LAV1 framing.
type EncodedPacket struct {
	Codec          protocol.VideoCodec
	KeyFrame       bool
	Payload        []byte
	Width          int
	Height         int
	TimestampMs    uint64
	DurationMs     uint32
	FPS            uint32 // Nominal frame rate of the encoder that produced this packet, if known.
	BitrateBps     uint32 // Configured encoder target, if reported by the backend.
	EncodeDuration time.Duration
	Hardware       bool
}

// DecodedFrame represents a decoded video frame ready for presentation (Stage 1 SIMD or Stage 2 GPU).
type DecodedFrame struct {
	Width       int
	Height      int
	Format      PixelFormat
	YPlane      []byte
	UVPlane     []byte
	RGBA        []byte
	YStride     int
	UVStride    int
	RGBAStride  int
	TimestampMs uint64
	Codec       protocol.VideoCodec
	Hardware    bool
	GPUHandle   uintptr // IOSurfaceRef / ID3D11Texture2D* / DMA-BUF fd when Stage 2 zero-copy is active

	releaseOnce sync.Once
	ReleaseFn   func()
}

// Release returns underlying decoder buffers or GPU surfaces idempotently.
func (f *DecodedFrame) Release() {
	if f == nil {
		return
	}
	f.releaseOnce.Do(func() {
		if f.ReleaseFn != nil {
			f.ReleaseFn()
		}
	})
}

// EncoderConfig specifies codec, even dimensions, frame rate, and target bitrate.
type EncoderConfig struct {
	Codec                      protocol.VideoCodec
	Width                      int
	Height                     int
	FPS                        uint32
	BitrateBps                 uint32
	KeepEncoderOnBitrateChange bool
}

// ScreenCapturer abstracts platform screen + cursor capture (ScreenCaptureKit, Wayland PipeWire, X11 XShm, DXGI/GDI).
type ScreenCapturer interface {
	Monitors() ([]MonitorInfo, error)
	SelectMonitor(index int) error
	CaptureFrame(ctx context.Context) (frame *RawFrame, cursor protocol.RemoteCursorState, changed bool, err error)
	Close() error
}

// IndependentCursorCapture can read the cursor without acquiring a video frame.
type IndependentCursorCapture interface {
	CaptureVideoFrame(ctx context.Context) (frame *RawFrame, changed bool, err error)
	SampleCursor() protocol.RemoteCursorState
}

// CaptureEventSource signals new frames, cursor changes and capture failures.
// A nil channel selects the timer-based capture loop.
type CaptureEventSource interface {
	CaptureEvents() <-chan struct{}
}

// CaptureOutput is the native capture budget, in pixels and frames per second.
type CaptureOutput struct {
	Width, Height  int
	FPS            uint32
	EmbeddedCursor bool
}

// RestartableCapture can reopen the same display after its mode changes.
type RestartableCapture interface {
	ScreenCapturer
	RestartCapture() error
}

// OutputControlledCapture can resize the native stream without CPU readback.
type OutputControlledCapture interface {
	RestartableCapture
	SetCaptureOutput(CaptureOutput) (bool, error)
	FrameReady() <-chan struct{}
}

// VideoEncoder abstracts platform hardware/software H.264/HEVC encoding.
type VideoEncoder interface {
	Configure(cfg EncoderConfig) error
	UpdateBitrate(bitrateBps uint32) error
	Encode(frame *RawFrame, forceKeyFrame bool) (*EncodedPacket, error)
	Profile() protocol.VideoCodecProfile
	IsHardware() bool
	Close() error
}

// VideoDecoder abstracts platform hardware/software H.264/HEVC decoding.
type VideoDecoder interface {
	Configure(cfg protocol.VideoEncoderConfiguration) error
	Decode(msg protocol.VideoWireMessage) (*DecodedFrame, error)
	Profile() protocol.VideoCodecProfile
	IsHardware() bool
	Close() error
}

// PresenterStats reports viewer frame presentation and stale-replacement counters.
type PresenterStats struct {
	PresentedFrames     uint64
	StaleFramesReplaced uint64
	DisplayedFPSTenths  uint16
	DisplayQueueMs      uint16
}

// VideoPresenter renders DecodedFrames onto the Fyne viewer surface (Stage 1 SIMD or Stage 2 GLInterop).
type VideoPresenter interface {
	Present(frame *DecodedFrame)
	Stats() PresenterStats
	Close()
}

func (m MonitorInfo) Preference() string {
	return fmt.Sprintf("display %dx%d at %d,%d", m.Width, m.Height, m.X, m.Y)
}
func RememberedMonitor(displays []MonitorInfo, preference string) int {
	if len(displays) == 0 {
		return 0
	}
	fallback := displays[0].Index
	for _, m := range displays {
		if m.Preference() == preference {
			return m.Index
		}
		if m.Primary {
			fallback = m.Index
		}
	}
	return fallback
}
