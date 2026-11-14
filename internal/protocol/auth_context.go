package protocol

import (
	"bytes"
	"encoding/binary"
	"fmt"
)

const (
	authTranscriptHeader    = "LetsAssist OPAQUE transcript v4\x00"
	OpaqueServerIdentity    = "LetsAssist OPAQUE receiver v1"
	admissionNoChannelText  = "LetsAssist admission: no channel"
	MaxAuthDisplayNameBytes = 128
)

// AuthRole distinguishes the assisted receiver (0) from the remote assistant (1).
type AuthRole uint8

const (
	AuthRoleReceiver  AuthRole = 0
	AuthRoleAssistant AuthRole = 1
)

// AuthPeerTranscript holds one peer's contribution to the OPAQUE transcript v4.
type AuthPeerTranscript struct {
	DisplayName  string
	Nonce        [AuthNonceSize]byte
	Capabilities Capabilities
	Version      ProtocolVersion
}

// AdmissionChannelBinding returns the 32-byte placeholder channel binding used
// during pre-connection rendezvous OPAQUE admission before a QUIC TLS link exists.
func AdmissionChannelBinding() [32]byte {
	var out [32]byte
	copy(out[:], admissionNoChannelText)
	return out
}

// BuildAuthenticationContext builds the canonical OPAQUE session_context byte slice
// matching LetsAssistAuthContext.pas byte-for-byte.
func BuildAuthenticationContext(
	channelBinding [32]byte,
	receiver AuthPeerTranscript,
	assistant AuthPeerTranscript,
) ([]byte, error) {
	if err := validateAuthPeerName(receiver.DisplayName); err != nil {
		return nil, fmt.Errorf("receiver display name: %w", err)
	}
	if err := validateAuthPeerName(assistant.DisplayName); err != nil {
		return nil, fmt.Errorf("assistant display name: %w", err)
	}

	var buf bytes.Buffer
	buf.Grow(len(authTranscriptHeader) + 32 + 2*(1+1+64+32+8+3))
	buf.WriteString(authTranscriptHeader)
	buf.Write(channelBinding[:])

	writePeer := func(role AuthRole, p AuthPeerTranscript) {
		buf.WriteByte(byte(role))
		buf.WriteByte(byte(len(p.DisplayName)))
		buf.WriteString(p.DisplayName)
		buf.Write(p.Nonce[:])
		var capBuf [8]byte
		binary.BigEndian.PutUint64(capBuf[:], uint64(p.Capabilities))
		buf.Write(capBuf[:])
		buf.WriteByte(p.Version.Major)
		buf.WriteByte(p.Version.Minor)
		buf.WriteByte(p.Version.Patch)
	}

	writePeer(AuthRoleReceiver, receiver)
	writePeer(AuthRoleAssistant, assistant)
	return buf.Bytes(), nil
}

func validateAuthPeerName(name string) error {
	if len(name) == 0 || len(name) > MaxAuthDisplayNameBytes {
		return fmt.Errorf("%w: display name must be 1..%d UTF-8 bytes", ErrProtocol, MaxAuthDisplayNameBytes)
	}
	return ValidateUTF8Text(name, MaxAuthDisplayNameBytes)
}
