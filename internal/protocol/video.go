package protocol

import (
	"bytes"
	"encoding/binary"
	"fmt"
)

const (
	VideoWireHeaderSize        = 32
	VideoWireConfigurationSize = 20
	VideoWireMaxPayloadSize    = 8 * 1024 * 1024
	VideoWireVersion           = 1
)

var videoMagic = [4]byte{'L', 'A', 'V', '1'}

// VideoWireMessageType identifies a LAV1 stream message type (1..3).
type VideoWireMessageType uint8

const (
	VideoMsgConfiguration VideoWireMessageType = 1
	VideoMsgFrame         VideoWireMessageType = 2
	VideoMsgEndOfStream   VideoWireMessageType = 3
)

// VideoCodec identifies the wire codec byte in LAV1 (0 = H264, 1 = HEVC).
type VideoCodec uint8

const (
	VideoCodecH264 VideoCodec = 0
	VideoCodecHEVC VideoCodec = 1
)

const VideoFlagKeyFrame uint8 = 0x01

// VideoEncoderConfiguration describes the 20-byte LAV1 Configuration payload.
type VideoEncoderConfiguration struct {
	Codec      VideoCodec
	Width      uint32
	Height     uint32
	FPSNum     uint32
	FPSDen     uint32
	BitrateBps uint32
}

// Validate checks bounds matching ValidateVideoEncoderConfiguration in Pascal.
func (c VideoEncoderConfiguration) Validate() error {
	if c.Codec > VideoCodecHEVC {
		return fmt.Errorf("%w: invalid video codec %d", ErrProtocol, c.Codec)
	}
	if c.Width < 2 || c.Width > 16384 || (c.Width%2) != 0 ||
		c.Height < 2 || c.Height > 16384 || (c.Height%2) != 0 {
		return fmt.Errorf("%w: invalid video dimensions %dx%d", ErrProtocol, c.Width, c.Height)
	}
	if c.FPSNum == 0 || c.FPSDen == 0 || c.FPSNum > 240*c.FPSDen {
		return fmt.Errorf("%w: invalid frame rate %d/%d", ErrProtocol, c.FPSNum, c.FPSDen)
	}
	if c.BitrateBps < 50_000 || c.BitrateBps > 200_000_000 {
		return fmt.Errorf("%w: invalid bitrate %d", ErrProtocol, c.BitrateBps)
	}
	return nil
}

// VideoWireMessage represents a single LAV1 message on the video stream.
type VideoWireMessage struct {
	MessageType VideoWireMessageType
	Codec       VideoCodec
	KeyFrame    bool
	Sequence    uint64
	TimestampMs uint64
	DurationMs  uint32
	Payload     []byte
}

func (m *VideoWireMessage) Clear() {
	if m != nil {
		clear(m.Payload)
		m.Payload = nil
	}
}

// ValidateVideoWireMessage enforces LAV1 invariants per message type.
func ValidateVideoWireMessage(m VideoWireMessage) error {
	if m.Codec > VideoCodecHEVC {
		return fmt.Errorf("%w: invalid video codec %d", ErrProtocol, m.Codec)
	}
	if len(m.Payload) > VideoWireMaxPayloadSize {
		return fmt.Errorf("%w: video payload exceeds 8 MiB", ErrProtocol)
	}
	switch m.MessageType {
	case VideoMsgConfiguration:
		if m.KeyFrame || len(m.Payload) != VideoWireConfigurationSize {
			return fmt.Errorf("%w: invalid video configuration frame", ErrProtocol)
		}
	case VideoMsgFrame:
		if len(m.Payload) == 0 {
			return fmt.Errorf("%w: empty video frame payload", ErrProtocol)
		}
	case VideoMsgEndOfStream:
		if m.KeyFrame || len(m.Payload) != 0 {
			return fmt.Errorf("%w: invalid video EOS frame", ErrProtocol)
		}
	default:
		return fmt.Errorf("%w: unknown video message type %d", ErrProtocol, m.MessageType)
	}
	return nil
}

// EncodeVideoWireMessage serializes a 32-byte LAV1 header plus payload.
func EncodeVideoWireMessage(m VideoWireMessage) ([]byte, error) {
	if err := ValidateVideoWireMessage(m); err != nil {
		return nil, err
	}
	out := make([]byte, VideoWireHeaderSize+len(m.Payload))
	copy(out[0:4], videoMagic[:])
	out[4] = VideoWireVersion
	out[5] = byte(m.MessageType)
	out[6] = byte(m.Codec)
	if m.KeyFrame {
		out[7] = VideoFlagKeyFrame
	}
	binary.BigEndian.PutUint64(out[8:16], m.Sequence)
	binary.BigEndian.PutUint64(out[16:24], m.TimestampMs)
	binary.BigEndian.PutUint32(out[24:28], m.DurationMs)
	binary.BigEndian.PutUint32(out[28:32], uint32(len(m.Payload)))
	copy(out[VideoWireHeaderSize:], m.Payload)
	return out, nil
}

// EncodeVideoConfiguration serializes a VideoEncoderConfiguration at sequence.
func EncodeVideoConfiguration(cfg VideoEncoderConfiguration, sequence uint64) ([]byte, error) {
	if err := cfg.Validate(); err != nil {
		return nil, err
	}
	var payload [VideoWireConfigurationSize]byte
	binary.BigEndian.PutUint32(payload[0:4], cfg.Width)
	binary.BigEndian.PutUint32(payload[4:8], cfg.Height)
	binary.BigEndian.PutUint32(payload[8:12], cfg.FPSNum)
	binary.BigEndian.PutUint32(payload[12:16], cfg.FPSDen)
	binary.BigEndian.PutUint32(payload[16:20], cfg.BitrateBps)
	return EncodeVideoWireMessage(VideoWireMessage{
		MessageType: VideoMsgConfiguration,
		Codec:       cfg.Codec,
		Sequence:    sequence,
		Payload:     payload[:],
	})
}

// DecodeVideoConfiguration parses the 20-byte configuration payload.
func DecodeVideoConfiguration(m VideoWireMessage) (VideoEncoderConfiguration, error) {
	if m.MessageType != VideoMsgConfiguration || len(m.Payload) != VideoWireConfigurationSize {
		return VideoEncoderConfiguration{}, fmt.Errorf("%w: invalid video configuration message", ErrProtocol)
	}
	cfg := VideoEncoderConfiguration{
		Codec:      m.Codec,
		Width:      binary.BigEndian.Uint32(m.Payload[0:4]),
		Height:     binary.BigEndian.Uint32(m.Payload[4:8]),
		FPSNum:     binary.BigEndian.Uint32(m.Payload[8:12]),
		FPSDen:     binary.BigEndian.Uint32(m.Payload[12:16]),
		BitrateBps: binary.BigEndian.Uint32(m.Payload[16:20]),
	}
	if err := cfg.Validate(); err != nil {
		return VideoEncoderConfiguration{}, err
	}
	return cfg, nil
}

// TryReadVideoFrameTrace extracts (sequence, timestampMs) from an encoded LAV1 frame buffer.
func TryReadVideoFrameTrace(data []byte) (sequence uint64, timestampMs uint64, ok bool) {
	if len(data) < VideoWireHeaderSize || !bytes.Equal(data[0:4], videoMagic[:]) ||
		data[4] != VideoWireVersion || VideoWireMessageType(data[5]) != VideoMsgFrame {
		return 0, 0, false
	}
	return binary.BigEndian.Uint64(data[8:16]), binary.BigEndian.Uint64(data[16:24]), true
}

// VideoStreamParser buffers and parses incoming LAV1 stream chunks.
type VideoStreamParser struct {
	buf []byte
}

func (p *VideoStreamParser) Append(data []byte) {
	if len(data) > 0 {
		p.buf = append(p.buf, data...)
	}
}

func (p *VideoStreamParser) Clear() {
	clear(p.buf)
	p.buf = nil
}

func (p *VideoStreamParser) BufferedByteCount() int { return len(p.buf) }

func (p *VideoStreamParser) TryRead() (VideoWireMessage, bool, error) {
	if len(p.buf) < VideoWireHeaderSize {
		return VideoWireMessage{}, false, nil
	}
	if !bytes.Equal(p.buf[0:4], videoMagic[:]) {
		return VideoWireMessage{}, false, fmt.Errorf("%w: invalid LAV1 magic", ErrProtocol)
	}
	if p.buf[4] != VideoWireVersion {
		return VideoWireMessage{}, false, fmt.Errorf("%w: unsupported LAV1 version %d", ErrProtocol, p.buf[4])
	}
	msgType := VideoWireMessageType(p.buf[5])
	codec := VideoCodec(p.buf[6])
	flags := p.buf[7]
	if (flags &^ VideoFlagKeyFrame) != 0 {
		return VideoWireMessage{}, false, fmt.Errorf("%w: unknown LAV1 flags 0x%02x", ErrProtocol, flags)
	}
	seq := binary.BigEndian.Uint64(p.buf[8:16])
	ts := binary.BigEndian.Uint64(p.buf[16:24])
	dur := binary.BigEndian.Uint32(p.buf[24:28])
	payloadLen := binary.BigEndian.Uint32(p.buf[28:32])
	if payloadLen > VideoWireMaxPayloadSize {
		return VideoWireMessage{}, false, fmt.Errorf("%w: LAV1 payload %d exceeds max", ErrProtocol, payloadLen)
	}
	total := VideoWireHeaderSize + int(payloadLen)
	if len(p.buf) < total {
		return VideoWireMessage{}, false, nil
	}
	var payload []byte
	if payloadLen > 0 {
		payload = bytes.Clone(p.buf[VideoWireHeaderSize:total])
	}
	msg := VideoWireMessage{
		MessageType: msgType,
		Codec:       codec,
		KeyFrame:    (flags & VideoFlagKeyFrame) != 0,
		Sequence:    seq,
		TimestampMs: ts,
		DurationMs:  dur,
		Payload:     payload,
	}
	if err := ValidateVideoWireMessage(msg); err != nil {
		clear(payload)
		return VideoWireMessage{}, false, err
	}
	if total >= len(p.buf) {
		clear(p.buf)
		p.buf = p.buf[:0]
	} else {
		rem := copy(p.buf, p.buf[total:])
		clear(p.buf[rem:])
		p.buf = p.buf[:rem]
	}
	return msg, true, nil
}

// VideoStreamStateValidator enforces monotonic sequence, configuration-before-frame,
// keyframe-after-codec-switch, and no-messages-after-EOS invariants.
type VideoStreamStateValidator struct {
	AllowCodecChanges bool
	codec             VideoCodec
	configured        bool
	needsKeyFrame     bool
	expectedSequence  uint64
	finished          bool
}

func (v *VideoStreamStateValidator) ExpectedSequence() uint64 { return v.expectedSequence }
func (v *VideoStreamStateValidator) IsFinished() bool         { return v.finished }

func (v *VideoStreamStateValidator) Accept(m VideoWireMessage) error {
	if err := ValidateVideoWireMessage(m); err != nil {
		return err
	}
	if v.finished {
		return fmt.Errorf("%w: video message after EOS", ErrProtocol)
	}
	if m.Sequence != v.expectedSequence {
		return fmt.Errorf("%w: expected video seq %d, got %d", ErrProtocol, v.expectedSequence, m.Sequence)
	}
	if v.configured && m.Codec != v.codec && !(v.AllowCodecChanges && m.MessageType == VideoMsgConfiguration) {
		return fmt.Errorf("%w: unexpected video codec change", ErrProtocol)
	}
	switch m.MessageType {
	case VideoMsgConfiguration:
		if _, err := DecodeVideoConfiguration(m); err != nil {
			return err
		}
		if v.AllowCodecChanges {
			v.needsKeyFrame = true
		}
		v.codec = m.Codec
		v.configured = true
	case VideoMsgFrame:
		if !v.configured {
			return fmt.Errorf("%w: video frame before configuration", ErrProtocol)
		}
		if v.needsKeyFrame && !m.KeyFrame {
			return fmt.Errorf("%w: codec switch must start with key frame", ErrProtocol)
		}
		v.needsKeyFrame = false
	case VideoMsgEndOfStream:
		if !v.configured {
			return fmt.Errorf("%w: video EOS before configuration", ErrProtocol)
		}
		v.finished = true
	}
	v.expectedSequence++
	return nil
}
