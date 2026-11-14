// Package protocol implements LetsAssist's binary wire protocols with 100%
// byte-level compatibility with LetsAssist 1.0.0: LAS1 control framing, OPAQUE
// transcript v4 context, LAV1 video framing, LAI1 input events, LAC2 v2/v3
// cursor states, and display resolution negotiation.
package protocol

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/LetsAssistProject/letsassist/internal/version"
)

const (
	ALPN                 = version.ALPN
	ProtocolMajor        = 1
	ProtocolMinor        = 0
	ProtocolPatch        = 0
	ProtocolMinimumMinor = 0

	FrameHeaderSize      = 12
	MaxPayloadSize       = 64 * 1024
	AuthNonceSize        = 32
	MaxAuthMessageSize   = 4096
	MaxClipboardTextSize = 16 * 1024
	MaxLogBatchSize      = 8 * 1024
)

var controlMagic = [4]byte{'L', 'A', 'S', '1'}

var ErrProtocol = errors.New("protocol error")

// Capabilities is the 64-bit session capability bitmask exchanged in LAS1.
type Capabilities uint64

const (
	CapScreenCapture       Capabilities = 0x01
	CapScreenView          Capabilities = 0x02
	CapRemoteInputSend     Capabilities = 0x04
	CapRemoteInputReceive  Capabilities = 0x08
	CapClipboardText       Capabilities = 0x10
	CapRemoteCursorSend    Capabilities = 0x20
	CapRemoteCursorReceive Capabilities = 0x40
	CapVideoFeedbackSend   Capabilities = 0x80
	CapVideoFeedbackRecv   Capabilities = 0x100
	CapVideoCodecH264      Capabilities = 0x200
	CapVideoCodecHEVC      Capabilities = 0x400
	CapVideoSenderActivity Capabilities = 0x800
	CapLogArchive          Capabilities = 0x1000
	CapLogCompression      Capabilities = 0x2000
	CapFileTransfer        Capabilities = 0x4000
	CapFileTransferV2      Capabilities = 0x8000
	CapFileTransferShared  Capabilities = 0x10000
	CapDesktopWallpaper    Capabilities = 0x20000
	CapVideoQuality        Capabilities = 0x40000
	CapProxyStatus         Capabilities = 0x80000
	CapProxyEnabled        Capabilities = 0x100000
	CapVideoCodecSelection Capabilities = 0x200000
	CapVideoPreferH264     Capabilities = 0x400000
	CapH264Hardware        Capabilities = 0x800000
	CapH264Software        Capabilities = 0x1000000
	CapHEVCHardware        Capabilities = 0x2000000
	CapHEVCSoftware        Capabilities = 0x4000000
	CapScreenResolution    Capabilities = 0x8000000
	CapCursorImages        Capabilities = 0x10000000

	KnownCapabilities Capabilities = 0x1FFFFFFF
)

// MessageType identifies a LAS1 control frame message type (1..31).
type MessageType uint16

const (
	MsgHello                        MessageType = 1
	MsgProtocolVersion              MessageType = 2
	MsgPing                         MessageType = 3
	MsgPong                         MessageType = 4
	MsgDisconnect                   MessageType = 5
	MsgAuthNonce                    MessageType = 6
	MsgOpaqueCredentialRequest      MessageType = 7
	MsgOpaqueCredentialResponse     MessageType = 8
	MsgOpaqueCredentialFinalization MessageType = 9
	MsgAuthenticationSuccess        MessageType = 10
	MsgConsentRequest               MessageType = 11
	MsgConsentGranted               MessageType = 12
	MsgConsentDenied                MessageType = 13
	MsgVideoReceiveReady            MessageType = 14
	MsgControlRequest               MessageType = 15
	MsgControlGranted               MessageType = 16
	MsgControlDenied                MessageType = 17
	MsgControlRevoked               MessageType = 18
	MsgRemoteInputEvent             MessageType = 19
	MsgClipboardText                MessageType = 20
	MsgSessionCapabilities          MessageType = 21
	MsgRemoteCursorState            MessageType = 22
	MsgVideoKeyFrameRequest         MessageType = 23
	MsgVideoReceiverFeedback        MessageType = 24
	MsgLogLines                     MessageType = 25
	MsgVideoSenderActivity          MessageType = 26
	MsgFileTransfer                 MessageType = 27
	MsgDesktopWallpaper             MessageType = 28
	MsgVideoQuality                 MessageType = 29
	MsgVideoCodec                   MessageType = 30
	MsgScreenResolution             MessageType = 31

	minKnownMessageType = MsgHello
	maxKnownMessageType = MsgScreenResolution
)

func (m MessageType) String() string {
	switch m {
	case MsgHello:
		return "HELLO"
	case MsgProtocolVersion:
		return "PROTOCOL_VERSION"
	case MsgPing:
		return "PING"
	case MsgPong:
		return "PONG"
	case MsgDisconnect:
		return "DISCONNECT"
	case MsgAuthNonce:
		return "AUTH_NONCE"
	case MsgOpaqueCredentialRequest:
		return "OPAQUE_CREDENTIAL_REQUEST"
	case MsgOpaqueCredentialResponse:
		return "OPAQUE_CREDENTIAL_RESPONSE"
	case MsgOpaqueCredentialFinalization:
		return "OPAQUE_CREDENTIAL_FINALIZATION"
	case MsgAuthenticationSuccess:
		return "AUTHENTICATION_SUCCESS"
	case MsgConsentRequest:
		return "CONSENT_REQUEST"
	case MsgConsentGranted:
		return "CONSENT_GRANTED"
	case MsgConsentDenied:
		return "CONSENT_DENIED"
	case MsgVideoReceiveReady:
		return "VIDEO_RECEIVE_READY"
	case MsgControlRequest:
		return "CONTROL_REQUEST"
	case MsgControlGranted:
		return "CONTROL_GRANTED"
	case MsgControlDenied:
		return "CONTROL_DENIED"
	case MsgControlRevoked:
		return "CONTROL_REVOKED"
	case MsgRemoteInputEvent:
		return "REMOTE_INPUT_EVENT"
	case MsgClipboardText:
		return "CLIPBOARD_TEXT"
	case MsgSessionCapabilities:
		return "SESSION_CAPABILITIES"
	case MsgRemoteCursorState:
		return "REMOTE_CURSOR_STATE"
	case MsgVideoKeyFrameRequest:
		return "VIDEO_KEYFRAME_REQUEST"
	case MsgVideoReceiverFeedback:
		return "VIDEO_RECEIVER_FEEDBACK"
	case MsgLogLines:
		return "LOG_LINES"
	case MsgVideoSenderActivity:
		return "VIDEO_SENDER_ACTIVITY"
	case MsgFileTransfer:
		return "FILE_TRANSFER"
	case MsgDesktopWallpaper:
		return "DESKTOP_WALLPAPER"
	case MsgVideoQuality:
		return "VIDEO_QUALITY"
	case MsgVideoCodec:
		return "VIDEO_CODEC"
	case MsgScreenResolution:
		return "SCREEN_RESOLUTION"
	default:
		return fmt.Sprintf("UNKNOWN(%d)", uint16(m))
	}
}

// NegotiatedVideoCodec identifies the negotiated session codec.
type NegotiatedVideoCodec uint8

const (
	NegotiatedCodecNone NegotiatedVideoCodec = iota
	NegotiatedCodecH264
	NegotiatedCodecHEVC
)

func (c NegotiatedVideoCodec) String() string {
	switch c {
	case NegotiatedCodecH264:
		return "H.264"
	case NegotiatedCodecHEVC:
		return "H.265/HEVC"
	default:
		return "none"
	}
}

// VideoCodecProfile identifies a hardware/software codec profile (1..4 on wire).
type VideoCodecProfile uint8

const (
	CodecProfileNone VideoCodecProfile = iota
	CodecProfileH264Hardware
	CodecProfileH264Software
	CodecProfileHEVCHardware
	CodecProfileHEVCSoftware
)

// CodecCommand identifies an dynamic codec switch action in MsgVideoCodec.
type CodecCommand uint8

const (
	CodecCmdRequest CodecCommand = iota
	CodecCmdApplied
	CodecCmdError
	CodecCmdBackend
)

// ProtocolVersion carries a 3-byte semantic protocol version.
type ProtocolVersion struct {
	Major uint8
	Minor uint8
	Patch uint8
}

func (v ProtocolVersion) String() string {
	return fmt.Sprintf("%d.%d.%d", v.Major, v.Minor, v.Patch)
}

func (v ProtocolVersion) Tuple() [3]byte {
	return [3]byte{v.Major, v.Minor, v.Patch}
}

// IsCompatibleProtocolVersion returns true when Major == 1 and Minor >= 0.
func IsCompatibleProtocolVersion(v ProtocolVersion) bool {
	return v.Major == ProtocolMajor && v.Minor >= ProtocolMinimumMinor
}

// ControlFrame represents a decoded LAS1 control message.
type ControlFrame struct {
	Version     ProtocolVersion
	MessageType MessageType
	Payload     []byte
}

// VideoReceiverFeedback carries receiver-side decode/display/CPU metrics (10 bytes).
type VideoReceiverFeedback struct {
	DisplayQueueMs      uint16
	DecodedFPSTenths    uint16
	DisplayedFPSTenths  uint16
	StaleFramesReplaced uint16
	CpuPercentTenths    uint16 // 0..1000
}

// VideoSenderActivity reports whether the sender capture loop is idle (9 bytes).
type VideoSenderActivity struct {
	Idle                 bool
	LastFrameTimestampMs uint64
}

// ControlDecoder buffers stream bytes and decodes LAS1 frames while safely
// skipping unknown future message types within the valid 64 KiB frame limit.
type ControlDecoder struct {
	buf             []byte
	skippedCount    uint64
	lastSkippedType uint16
}

func (d *ControlDecoder) Append(data []byte) {
	if len(data) > 0 {
		d.buf = append(d.buf, data...)
	}
}

func (d *ControlDecoder) Clear() {
	clear(d.buf)
	d.buf = nil
	d.skippedCount = 0
	d.lastSkippedType = 0
}

func (d *ControlDecoder) BufferedByteCount() int    { return len(d.buf) }
func (d *ControlDecoder) SkippedFrameCount() uint64 { return d.skippedCount }
func (d *ControlDecoder) LastSkippedType() uint16   { return d.lastSkippedType }

func (d *ControlDecoder) consume(n int) {
	if n >= len(d.buf) {
		clear(d.buf)
		d.buf = d.buf[:0]
		return
	}
	remaining := copy(d.buf, d.buf[n:])
	clear(d.buf[remaining:])
	d.buf = d.buf[:remaining]
}

// TryReadFrame decodes the next complete known LAS1 frame, returning (frame, true, nil),
// (zero, false, nil) if more bytes are needed, or an error if framing is violated.
func (d *ControlDecoder) TryReadFrame() (ControlFrame, bool, error) {
	for {
		if len(d.buf) < FrameHeaderSize {
			return ControlFrame{}, false, nil
		}
		if !bytes.Equal(d.buf[:4], controlMagic[:]) {
			return ControlFrame{}, false, fmt.Errorf("%w: invalid LAS1 magic", ErrProtocol)
		}
		ver := ProtocolVersion{
			Major: d.buf[4],
			Minor: d.buf[5],
			Patch: 0,
		}
		if !IsCompatibleProtocolVersion(ver) {
			return ControlFrame{}, false, fmt.Errorf("%w: incompatible frame version %s", ErrProtocol, ver)
		}
		rawType := binary.BigEndian.Uint16(d.buf[6:8])
		payloadLen := binary.BigEndian.Uint32(d.buf[8:12])
		if payloadLen > MaxPayloadSize {
			return ControlFrame{}, false, fmt.Errorf("%w: payload length %d exceeds %d", ErrProtocol, payloadLen, MaxPayloadSize)
		}
		totalLen := FrameHeaderSize + int(payloadLen)
		if len(d.buf) < totalLen {
			return ControlFrame{}, false, nil
		}
		if rawType < uint16(minKnownMessageType) || rawType > uint16(maxKnownMessageType) {
			d.skippedCount++
			d.lastSkippedType = rawType
			d.consume(totalLen)
			continue
		}
		var payload []byte
		if payloadLen > 0 {
			payload = bytes.Clone(d.buf[FrameHeaderSize:totalLen])
		}
		d.consume(totalLen)
		return ControlFrame{
			Version:     ver,
			MessageType: MessageType(rawType),
			Payload:     payload,
		}, true, nil
	}
}

// EncodeFrame serializes a LAS1 header + payload.
func EncodeFrame(msgType MessageType, payload []byte) ([]byte, error) {
	if msgType < minKnownMessageType || msgType > maxKnownMessageType {
		return nil, fmt.Errorf("%w: unknown message type %d", ErrProtocol, msgType)
	}
	if len(payload) > MaxPayloadSize {
		return nil, fmt.Errorf("%w: payload length %d exceeds %d", ErrProtocol, len(payload), MaxPayloadSize)
	}
	out := make([]byte, FrameHeaderSize+len(payload))
	copy(out[0:4], controlMagic[:])
	out[4] = ProtocolMajor
	out[5] = ProtocolMinor
	binary.BigEndian.PutUint16(out[6:8], uint16(msgType))
	binary.BigEndian.PutUint32(out[8:12], uint32(len(payload)))
	copy(out[FrameHeaderSize:], payload)
	return out, nil
}

// ValidateUTF8Text rejects NUL bytes, invalid UTF-8 sequences, surrogates, and
// strings exceeding maxBytes (matching Pascal ValidateUtf8Text).
func ValidateUTF8Text(text string, maxBytes int) error {
	if len(text) > maxBytes {
		return fmt.Errorf("%w: UTF-8 text exceeds %d bytes", ErrProtocol, maxBytes)
	}
	if strings.IndexByte(text, 0) >= 0 {
		return fmt.Errorf("%w: UTF-8 text contains NUL byte", ErrProtocol)
	}
	if !utf8.ValidString(text) {
		return fmt.Errorf("%w: invalid UTF-8 sequence", ErrProtocol)
	}
	return nil
}

func EncodeTextMessage(msgType MessageType, text string) ([]byte, error) {
	if err := ValidateUTF8Text(text, MaxPayloadSize); err != nil {
		return nil, err
	}
	return EncodeFrame(msgType, []byte(text))
}

func DecodeTextPayload(frame ControlFrame) (string, error) {
	s := string(frame.Payload)
	if err := ValidateUTF8Text(s, MaxPayloadSize); err != nil {
		return "", err
	}
	return s, nil
}

func EncodeProtocolVersionFrame() ([]byte, error) {
	return EncodeFrame(MsgProtocolVersion, []byte{ProtocolMajor, ProtocolMinor, ProtocolPatch})
}

func DecodeProtocolVersionFrame(frame ControlFrame) (ProtocolVersion, error) {
	if frame.MessageType != MsgProtocolVersion || len(frame.Payload) != 3 {
		return ProtocolVersion{}, fmt.Errorf("%w: invalid PROTOCOL_VERSION payload", ErrProtocol)
	}
	return ProtocolVersion{
		Major: frame.Payload[0],
		Minor: frame.Payload[1],
		Patch: frame.Payload[2],
	}, nil
}

func EncodeSessionCapabilitiesFrame(caps Capabilities) ([]byte, error) {
	var buf [8]byte
	binary.BigEndian.PutUint64(buf[:], uint64(caps))
	return EncodeFrame(MsgSessionCapabilities, buf[:])
}

func DecodeSessionCapabilitiesFrame(frame ControlFrame) (Capabilities, error) {
	if frame.MessageType != MsgSessionCapabilities || len(frame.Payload) != 8 {
		return 0, fmt.Errorf("%w: invalid SESSION_CAPABILITIES payload", ErrProtocol)
	}
	return Capabilities(binary.BigEndian.Uint64(frame.Payload)), nil
}

func EncodeNonceMessage(msgType MessageType, nonce uint64) ([]byte, error) {
	if msgType != MsgPing && msgType != MsgPong {
		return nil, fmt.Errorf("%w: nonce only valid for PING/PONG", ErrProtocol)
	}
	var buf [8]byte
	binary.BigEndian.PutUint64(buf[:], nonce)
	return EncodeFrame(msgType, buf[:])
}

func DecodeNonceFrame(frame ControlFrame) (uint64, error) {
	if (frame.MessageType != MsgPing && frame.MessageType != MsgPong) || len(frame.Payload) != 8 {
		return 0, fmt.Errorf("%w: invalid PING/PONG payload", ErrProtocol)
	}
	return binary.BigEndian.Uint64(frame.Payload), nil
}

func EncodeAuthenticationMessage(msgType MessageType, payload []byte) ([]byte, error) {
	switch msgType {
	case MsgAuthNonce:
		if len(payload) != AuthNonceSize {
			return nil, fmt.Errorf("%w: invalid AUTH_NONCE length", ErrProtocol)
		}
	case MsgOpaqueCredentialRequest, MsgOpaqueCredentialResponse, MsgOpaqueCredentialFinalization:
		if len(payload) == 0 || len(payload) > MaxAuthMessageSize {
			return nil, fmt.Errorf("%w: invalid OPAQUE message length", ErrProtocol)
		}
	case MsgAuthenticationSuccess:
		if len(payload) != 0 {
			return nil, fmt.Errorf("%w: invalid AUTHENTICATION_SUCCESS payload", ErrProtocol)
		}
	default:
		return nil, fmt.Errorf("%w: not an authentication message", ErrProtocol)
	}
	return EncodeFrame(msgType, payload)
}

func DecodeAuthenticationPayload(frame ControlFrame) ([]byte, error) {
	switch frame.MessageType {
	case MsgAuthNonce:
		if len(frame.Payload) != AuthNonceSize {
			return nil, fmt.Errorf("%w: invalid AUTH_NONCE length", ErrProtocol)
		}
	case MsgOpaqueCredentialRequest, MsgOpaqueCredentialResponse, MsgOpaqueCredentialFinalization:
		if len(frame.Payload) == 0 || len(frame.Payload) > MaxAuthMessageSize {
			return nil, fmt.Errorf("%w: invalid OPAQUE message length", ErrProtocol)
		}
	case MsgAuthenticationSuccess:
		if len(frame.Payload) != 0 {
			return nil, fmt.Errorf("%w: invalid AUTHENTICATION_SUCCESS payload", ErrProtocol)
		}
	default:
		return nil, fmt.Errorf("%w: not an authentication message", ErrProtocol)
	}
	return bytes.Clone(frame.Payload), nil
}

func EncodeClipboardTextFrame(text string) ([]byte, error) {
	if err := ValidateUTF8Text(text, MaxClipboardTextSize); err != nil {
		return nil, err
	}
	return EncodeFrame(MsgClipboardText, []byte(text))
}

func DecodeClipboardTextFrame(frame ControlFrame) (string, error) {
	if frame.MessageType != MsgClipboardText {
		return "", fmt.Errorf("%w: expected CLIPBOARD_TEXT", ErrProtocol)
	}
	s := string(frame.Payload)
	if err := ValidateUTF8Text(s, MaxClipboardTextSize); err != nil {
		return "", err
	}
	return s, nil
}

func EncodeLogLinesFrame(text string) ([]byte, error) {
	if len(text) == 0 {
		return nil, fmt.Errorf("%w: empty LOG_LINES batch", ErrProtocol)
	}
	if err := ValidateUTF8Text(text, MaxLogBatchSize); err != nil {
		return nil, err
	}
	return EncodeFrame(MsgLogLines, []byte(text))
}

func DecodeLogLinesFrame(frame ControlFrame) (string, error) {
	if frame.MessageType != MsgLogLines || len(frame.Payload) == 0 {
		return "", fmt.Errorf("%w: invalid LOG_LINES frame", ErrProtocol)
	}
	s := string(frame.Payload)
	if err := ValidateUTF8Text(s, MaxLogBatchSize); err != nil {
		return "", err
	}
	return s, nil
}

func EncodeVideoReceiverFeedbackFrame(fb VideoReceiverFeedback) ([]byte, error) {
	if fb.CpuPercentTenths > 1000 {
		return nil, fmt.Errorf("%w: CpuPercentTenths > 1000", ErrProtocol)
	}
	var buf [10]byte
	binary.BigEndian.PutUint16(buf[0:2], fb.DisplayQueueMs)
	binary.BigEndian.PutUint16(buf[2:4], fb.DecodedFPSTenths)
	binary.BigEndian.PutUint16(buf[4:6], fb.DisplayedFPSTenths)
	binary.BigEndian.PutUint16(buf[6:8], fb.StaleFramesReplaced)
	binary.BigEndian.PutUint16(buf[8:10], fb.CpuPercentTenths)
	return EncodeFrame(MsgVideoReceiverFeedback, buf[:])
}

func DecodeVideoReceiverFeedbackFrame(frame ControlFrame) (VideoReceiverFeedback, error) {
	if frame.MessageType != MsgVideoReceiverFeedback || len(frame.Payload) != 10 {
		return VideoReceiverFeedback{}, fmt.Errorf("%w: invalid VIDEO_RECEIVER_FEEDBACK payload", ErrProtocol)
	}
	fb := VideoReceiverFeedback{
		DisplayQueueMs:      binary.BigEndian.Uint16(frame.Payload[0:2]),
		DecodedFPSTenths:    binary.BigEndian.Uint16(frame.Payload[2:4]),
		DisplayedFPSTenths:  binary.BigEndian.Uint16(frame.Payload[4:6]),
		StaleFramesReplaced: binary.BigEndian.Uint16(frame.Payload[6:8]),
		CpuPercentTenths:    binary.BigEndian.Uint16(frame.Payload[8:10]),
	}
	if fb.CpuPercentTenths > 1000 {
		return VideoReceiverFeedback{}, fmt.Errorf("%w: CpuPercentTenths > 1000", ErrProtocol)
	}
	return fb, nil
}

func EncodeVideoSenderActivityFrame(act VideoSenderActivity) ([]byte, error) {
	if act.Idle && act.LastFrameTimestampMs == 0 {
		return nil, fmt.Errorf("%w: idle activity requires non-zero timestamp", ErrProtocol)
	}
	var buf [9]byte
	if act.Idle {
		buf[0] = 1
	}
	binary.BigEndian.PutUint64(buf[1:9], act.LastFrameTimestampMs)
	return EncodeFrame(MsgVideoSenderActivity, buf[:])
}

func DecodeVideoSenderActivityFrame(frame ControlFrame) (VideoSenderActivity, error) {
	if frame.MessageType != MsgVideoSenderActivity || len(frame.Payload) != 9 {
		return VideoSenderActivity{}, fmt.Errorf("%w: invalid VIDEO_SENDER_ACTIVITY payload", ErrProtocol)
	}
	if frame.Payload[0] > 1 {
		return VideoSenderActivity{}, fmt.Errorf("%w: invalid VIDEO_SENDER_ACTIVITY idle flag", ErrProtocol)
	}
	act := VideoSenderActivity{
		Idle:                 frame.Payload[0] == 1,
		LastFrameTimestampMs: binary.BigEndian.Uint64(frame.Payload[1:9]),
	}
	if act.Idle && act.LastFrameTimestampMs == 0 {
		return VideoSenderActivity{}, fmt.Errorf("%w: idle activity with zero timestamp", ErrProtocol)
	}
	return act, nil
}

// CodecProfileCapabilities maps supported VideoCodecProfiles to capability bits.
func CodecProfileCapabilities(profiles []VideoCodecProfile) Capabilities {
	var caps Capabilities
	for _, p := range profiles {
		switch p {
		case CodecProfileH264Hardware:
			caps |= CapH264Hardware
		case CodecProfileH264Software:
			caps |= CapH264Software
		case CodecProfileHEVCHardware:
			caps |= CapHEVCHardware
		case CodecProfileHEVCSoftware:
			caps |= CapHEVCSoftware
		}
	}
	return caps
}

// SessionCodecProfiles returns the selectable profiles supported by both peers.
// Matches LetsAssistProtocol.pas: only H264HW, H264SW, and HEVCHW are selectable.
func SessionCodecProfiles(local, peer Capabilities) []VideoCodecProfile {
	if (local & peer & CapVideoCodecSelection) == 0 {
		return nil
	}
	var out []VideoCodecProfile
	common := local & peer
	if (common & CapH264Hardware) != 0 {
		out = append(out, CodecProfileH264Hardware)
	}
	if (common & CapH264Software) != 0 {
		out = append(out, CodecProfileH264Software)
	}
	if (common & CapHEVCHardware) != 0 {
		out = append(out, CodecProfileHEVCHardware)
	}
	return out
}

func containsProfile(list []VideoCodecProfile, target VideoCodecProfile) bool {
	for _, p := range list {
		if p == target {
			return true
		}
	}
	return false
}

// DefaultCodecProfile picks the initial codec profile when CapVideoCodecSelection is active.
func DefaultCodecProfile(local, peer Capabilities) VideoCodecProfile {
	avail := SessionCodecProfiles(local, peer)
	preferH264 := ((local | peer) & CapVideoPreferH264) != 0
	if !preferH264 && containsProfile(avail, CodecProfileHEVCHardware) {
		return CodecProfileHEVCHardware
	}
	if containsProfile(avail, CodecProfileH264Hardware) {
		return CodecProfileH264Hardware
	}
	if containsProfile(avail, CodecProfileH264Software) {
		return CodecProfileH264Software
	}
	if containsProfile(avail, CodecProfileHEVCHardware) {
		return CodecProfileHEVCHardware
	}
	return CodecProfileNone
}

// CodecProfileCodec maps a VideoCodecProfile to its underlying NegotiatedVideoCodec.
func CodecProfileCodec(p VideoCodecProfile) NegotiatedVideoCodec {
	switch p {
	case CodecProfileH264Hardware, CodecProfileH264Software:
		return NegotiatedCodecH264
	case CodecProfileHEVCHardware, CodecProfileHEVCSoftware:
		return NegotiatedCodecHEVC
	default:
		return NegotiatedCodecNone
	}
}

// NegotiateVideoCodec selects the common codec between local and peer capabilities.
func NegotiateVideoCodec(local, peer Capabilities) NegotiatedVideoCodec {
	if (local & peer & CapVideoCodecSelection) != 0 {
		return CodecProfileCodec(DefaultCodecProfile(local, peer))
	}
	common := local & peer
	if (common & CapVideoCodecHEVC) != 0 {
		return NegotiatedCodecHEVC
	}
	if (common & CapVideoCodecH264) != 0 {
		return NegotiatedCodecH264
	}
	return NegotiatedCodecNone
}

// CodecProfileName returns the human-readable menu label for a profile.
func CodecProfileName(p VideoCodecProfile) string {
	switch p {
	case CodecProfileH264Hardware:
		return "H.264 hardware"
	case CodecProfileH264Software:
		return "H.264 software"
	case CodecProfileHEVCHardware:
		return "H.265 hardware"
	case CodecProfileHEVCSoftware:
		return "H.265 software"
	default:
		return "None"
	}
}

// CodecMonitorName returns the compact HUD codec label (e.g., "H.264 hw", "H.265 hw").
func CodecMonitorName(codec NegotiatedVideoCodec, profile VideoCodecProfile) string {
	res := codec.String()
	if codec == NegotiatedCodecHEVC {
		res = "H.265"
	}
	if CodecProfileCodec(profile) != codec {
		return res
	}
	switch profile {
	case CodecProfileH264Software, CodecProfileHEVCSoftware:
		return res + " sw"
	case CodecProfileH264Hardware, CodecProfileHEVCHardware:
		return res + " hw"
	default:
		return res
	}
}

// EncodeCodecCommand formats "<request|applied|error|backend>:<revision>:<1..4>".
func EncodeCodecCommand(cmd CodecCommand, revision uint32, profile VideoCodecProfile) (string, error) {
	if revision == 0 || profile < CodecProfileH264Hardware || profile > CodecProfileHEVCSoftware {
		return "", fmt.Errorf("%w: invalid codec command", ErrProtocol)
	}
	var prefix string
	switch cmd {
	case CodecCmdRequest:
		prefix = "request"
	case CodecCmdApplied:
		prefix = "applied"
	case CodecCmdError:
		prefix = "error"
	case CodecCmdBackend:
		prefix = "backend"
	default:
		return "", fmt.Errorf("%w: unknown codec command", ErrProtocol)
	}
	return fmt.Sprintf("%s:%d:%d", prefix, revision, uint8(profile)), nil
}

// DecodeCodecCommand parses "<request|applied|error|backend>:<revision>:<1..4>".
func DecodeCodecCommand(text string) (CodecCommand, uint32, VideoCodecProfile, bool) {
	if len(text) < 9 || len(text) > 40 {
		return CodecCmdError, 0, CodecProfileNone, false
	}
	parts := strings.Split(text, ":")
	if len(parts) != 3 || len(parts[1]) == 0 || len(parts[1]) > 10 || len(parts[2]) != 1 {
		return CodecCmdError, 0, CodecProfileNone, false
	}
	for i := 0; i < len(parts[1]); i++ {
		if parts[1][i] < '0' || parts[1][i] > '9' {
			return CodecCmdError, 0, CodecProfileNone, false
		}
	}
	rev64, err := strconv.ParseUint(parts[1], 10, 32)
	if err != nil || rev64 == 0 {
		return CodecCmdError, 0, CodecProfileNone, false
	}
	pDigit := parts[2][0]
	if pDigit < '1' || pDigit > '4' {
		return CodecCmdError, 0, CodecProfileNone, false
	}
	var cmd CodecCommand
	switch parts[0] {
	case "request":
		cmd = CodecCmdRequest
	case "applied":
		cmd = CodecCmdApplied
	case "error":
		cmd = CodecCmdError
	case "backend":
		cmd = CodecCmdBackend
	default:
		return CodecCmdError, 0, CodecProfileNone, false
	}
	return cmd, uint32(rev64), VideoCodecProfile(pDigit - '0'), true
}
