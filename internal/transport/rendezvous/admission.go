package rendezvous

import (
	"crypto/rand"
	"encoding/base64"
	"errors"
	"fmt"
	"strconv"
	"strings"

	"github.com/LetsAssistProject/letsassist/internal/crypto"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/version"
)

const (
	AdmissionNonceBytes     = 32
	MaxAdmissionPeerNameLen = 128
	AdmissionTransportInfo  = "admission-transport-v1"
)

// Role identifies whether the local participant is the Receiver (assisted) or Assistant (technician).
type Role int

const (
	RoleReceiver Role = iota
	RoleAssistant
)

// AdmissionStep tracks progress through the OPAQUE RFC 9807 admission exchange.
type AdmissionStep int

const (
	StepIdle AdmissionStep = iota
	StepOffered
	StepAwaitingPassword
	StepAwaitingResponse
	StepAwaitingProof
	StepAwaitingConfirmation
	StepGranted
	StepRefused
	StepFailed
)

// IsAdmissionEnvelope reports whether text is an `admit-*` OPAQUE admission wire message.
func IsAdmissionEnvelope(text string) bool {
	return text == "admit-ok" ||
		text == "admit-no" ||
		strings.HasPrefix(text, "admit-offer ") ||
		strings.HasPrefix(text, "admit-request ") ||
		strings.HasPrefix(text, "admit-response ") ||
		strings.HasPrefix(text, "admit-proof ")
}

func clampPeerName(name string) string {
	name = strings.TrimSpace(name)
	if name == "" {
		name = "LetsAssist"
	}
	if len(name) <= MaxAdmissionPeerNameLen {
		return name
	}
	return name[:MaxAdmissionPeerNameLen]
}

func formatSemVer(v protocol.ProtocolVersion) string {
	return fmt.Sprintf("%d.%d.%d", v.Major, v.Minor, v.Patch)
}

func parseSemVer(text string) (protocol.ProtocolVersion, bool) {
	parts := strings.Split(text, ".")
	if len(parts) != 3 {
		return protocol.ProtocolVersion{}, false
	}
	maj, err1 := strconv.ParseUint(parts[0], 10, 8)
	min, err2 := strconv.ParseUint(parts[1], 10, 8)
	pat, err3 := strconv.ParseUint(parts[2], 10, 8)
	if err1 != nil || err2 != nil || err3 != nil {
		return protocol.ProtocolVersion{}, false
	}
	return protocol.ProtocolVersion{
		Major: uint8(maj),
		Minor: uint8(min),
		Patch: uint8(pat),
	}, true
}

func decodeAdmissionPart(token string, minLen, maxLen int) ([]byte, bool) {
	if token == "" || len(token) > maxLen*2 {
		return nil, false
	}
	raw, err := base64.StdEncoding.DecodeString(token)
	if err != nil || len(raw) < minLen || len(raw) > maxLen {
		return nil, false
	}
	return raw, true
}

// AdmissionExchange implements the exact OPAQUE RFC 9807 public rendezvous admission state machine
// from LetsAssistAdmission.pas, binding both peers' identities, versions, nonces, and relay URL.
type AdmissionExchange struct {
	role             Role
	step             AdmissionStep
	localVersion     protocol.ProtocolVersion
	peerVersion      protocol.ProtocolVersion
	localName        string
	peerName         string
	transportBinding string
	channelBinding   [32]byte
	localNonce       [AdmissionNonceBytes]byte
	peerNonce        [AdmissionNonceBytes]byte

	server      *crypto.OpaqueServer
	serverLogin *crypto.OpaqueServerLogin
	clientLogin *crypto.OpaqueClientLogin
	sessionKey  []byte
	lastError   string
}

func newBaseExchange(role Role, localName string) (*AdmissionExchange, error) {
	ex := &AdmissionExchange{
		role:           role,
		step:           StepIdle,
		localVersion:   protocol.ProtocolVersion{Major: version.Major, Minor: version.Minor, Patch: version.Patch},
		localName:      clampPeerName(localName),
		channelBinding: protocol.AdmissionChannelBinding(),
	}
	if _, err := rand.Read(ex.localNonce[:]); err != nil {
		return nil, err
	}
	return ex, nil
}

func normalizeAdmissionPassword(password string) (string, bool) {
	norm := crypto.NormalizeTemporaryPassword(password)
	norm = strings.ReplaceAll(norm, " ", "")
	norm = strings.ReplaceAll(norm, "-", "")
	if !crypto.CheckTemporaryPassword(norm) {
		return "", false
	}
	return norm, true
}

// NewReceiverExchange initializes an OPAQUE server admission exchange for the given temporary password
// and returns the initial `admit-offer` envelope to send to the Assistant.
func NewReceiverExchange(localName, password, transportBinding string) (*AdmissionExchange, string, error) {
	normPW, ok := normalizeAdmissionPassword(password)
	if !ok {
		return nil, "", errors.New("invalid password format")
	}
	ex, err := newBaseExchange(RoleReceiver, localName)
	if err != nil {
		return nil, "", err
	}
	if err := ex.BindTransport(transportBinding); err != nil {
		return nil, "", err
	}
	srv, err := crypto.NewOpaqueServer(normPW, "")
	if err != nil {
		return nil, "", err
	}
	ex.server = srv
	ex.step = StepOffered
	offer := fmt.Sprintf(
		"admit-offer %s %s %s",
		formatSemVer(ex.localVersion),
		base64.StdEncoding.EncodeToString([]byte(ex.localName)),
		base64.StdEncoding.EncodeToString(ex.localNonce[:]),
	)
	return ex, offer, nil
}

// NewAssistantExchange initializes an OPAQUE client admission exchange waiting for `admit-offer`.
func NewAssistantExchange(localName string) (*AdmissionExchange, error) {
	return newBaseExchange(RoleAssistant, localName)
}

// BindTransport binds the OPAQUE authentication context to a verified public transport binding string.
func (ex *AdmissionExchange) BindTransport(binding string) error {
	if len(binding) > 1024 {
		return errors.New("admission transport binding exceeds 1024 bytes")
	}
	if ex.transportBinding == binding {
		return nil
	}
	if ex.step != StepIdle && ex.step != StepOffered && ex.step != StepAwaitingPassword {
		return errors.New("cannot rebind transport after OPAQUE login started")
	}
	if binding == "" {
		ex.channelBinding = protocol.AdmissionChannelBinding()
	} else {
		cb, err := crypto.DeriveKey([]byte(binding), AdmissionTransportInfo)
		if err != nil {
			return err
		}
		ex.channelBinding = cb
	}
	ex.transportBinding = binding
	return nil
}

func (ex *AdmissionExchange) Role() Role               { return ex.role }
func (ex *AdmissionExchange) Step() AdmissionStep      { return ex.step }
func (ex *AdmissionExchange) PeerName() string         { return ex.peerName }
func (ex *AdmissionExchange) TransportBinding() string { return ex.transportBinding }
func (ex *AdmissionExchange) LastError() string        { return ex.lastError }

// SessionKey returns a defensive copy of the 64-byte OPAQUE session key once Step == StepGranted.
func (ex *AdmissionExchange) SessionKey() []byte {
	if len(ex.sessionKey) == 0 {
		return nil
	}
	cp := make([]byte, len(ex.sessionKey))
	copy(cp, ex.sessionKey)
	return cp
}

// Close scrubs all sensitive OPAQUE state and session keys from memory.
func (ex *AdmissionExchange) Close() {
	if ex.clientLogin != nil {
		ex.clientLogin.Close()
		ex.clientLogin = nil
	}
	if ex.serverLogin != nil {
		ex.serverLogin.Close()
		ex.serverLogin = nil
	}
	if ex.server != nil {
		ex.server.Close()
		ex.server = nil
	}
	clear(ex.sessionKey)
	ex.sessionKey = nil
}

func (ex *AdmissionExchange) authContext() ([]byte, error) {
	localPeer := protocol.AuthPeerTranscript{
		DisplayName:  ex.localName,
		Nonce:        ex.localNonce,
		Capabilities: 0,
		Version:      ex.localVersion,
	}
	remotePeer := protocol.AuthPeerTranscript{
		DisplayName:  ex.peerName,
		Nonce:        ex.peerNonce,
		Capabilities: 0,
		Version:      ex.peerVersion,
	}
	if ex.role == RoleAssistant {
		return protocol.BuildAuthenticationContext(ex.channelBinding, remotePeer, localPeer)
	}
	return protocol.BuildAuthenticationContext(ex.channelBinding, localPeer, remotePeer)
}

func (ex *AdmissionExchange) fail(reason string) (AdmissionStep, string) {
	ex.step = StepFailed
	ex.lastError = reason
	return ex.step, ""
}

func (ex *AdmissionExchange) refuse(reason string) (AdmissionStep, string) {
	ex.step = StepRefused
	ex.lastError = reason
	return ex.step, "admit-no"
}

// SupplyPassword begins the Assistant OPAQUE login after receiving `admit-offer`, returning `admit-request ...`.
func (ex *AdmissionExchange) SupplyPassword(password string) (string, error) {
	if ex.role != RoleAssistant || ex.step != StepAwaitingPassword {
		return "", errors.New("admission exchange is not awaiting password")
	}
	normPW, ok := normalizeAdmissionPassword(password)
	if !ok {
		return "", errors.New("invalid password format")
	}
	authCtx, err := ex.authContext()
	if err != nil {
		ex.step = StepFailed
		ex.lastError = err.Error()
		return "", err
	}
	cl, ke1, err := crypto.StartOpaqueClientLogin(normPW, "", authCtx)
	if err != nil {
		ex.step = StepFailed
		ex.lastError = err.Error()
		return "", err
	}
	ex.clientLogin = cl
	ex.step = StepAwaitingResponse
	req := fmt.Sprintf(
		"admit-request %s %s %s %s",
		formatSemVer(ex.localVersion),
		base64.StdEncoding.EncodeToString([]byte(ex.localName)),
		base64.StdEncoding.EncodeToString(ex.localNonce[:]),
		base64.StdEncoding.EncodeToString(ke1),
	)
	return req, nil
}

// Accept processes the next `admit-*` wire message and returns the updated AdmissionStep and optional reply.
func (ex *AdmissionExchange) Accept(text string) (AdmissionStep, string) {
	if ex.step == StepGranted || ex.step == StepRefused || ex.step == StepFailed {
		return ex.step, ""
	}
	parts := strings.Split(text, " ")
	if len(parts) == 0 {
		return ex.fail("empty admission message")
	}

	switch parts[0] {
	case "admit-offer":
		if len(parts) != 4 || ex.role != RoleAssistant || ex.step != StepIdle {
			return ex.fail("unexpected admission offer")
		}
		pv, ok := parseSemVer(parts[1])
		if !ok || pv.Major != ex.localVersion.Major {
			return ex.fail("incompatible protocol version")
		}
		nameRaw, ok := decodeAdmissionPart(parts[2], 1, MaxAdmissionPeerNameLen)
		if !ok {
			return ex.fail("invalid peer name in admission offer")
		}
		nonceRaw, ok := decodeAdmissionPart(parts[3], AdmissionNonceBytes, AdmissionNonceBytes)
		if !ok {
			return ex.fail("invalid nonce in admission offer")
		}
		ex.peerVersion = pv
		ex.peerName = string(nameRaw)
		copy(ex.peerNonce[:], nonceRaw)
		ex.step = StepAwaitingPassword
		return ex.step, ""

	case "admit-request":
		if len(parts) != 5 || ex.role != RoleReceiver || ex.step != StepOffered || ex.server == nil {
			return ex.fail("unexpected admission request")
		}
		pv, ok := parseSemVer(parts[1])
		if !ok || pv.Major != ex.localVersion.Major {
			return ex.refuse("incompatible protocol version")
		}
		nameRaw, ok := decodeAdmissionPart(parts[2], 1, MaxAdmissionPeerNameLen)
		if !ok {
			return ex.refuse("invalid peer name in admission request")
		}
		nonceRaw, ok := decodeAdmissionPart(parts[3], AdmissionNonceBytes, AdmissionNonceBytes)
		if !ok {
			return ex.refuse("invalid nonce in admission request")
		}
		ke1, ok := decodeAdmissionPart(parts[4], 1, 512)
		if !ok {
			return ex.refuse("invalid OPAQUE KE1 in admission request")
		}
		ex.peerVersion = pv
		ex.peerName = string(nameRaw)
		copy(ex.peerNonce[:], nonceRaw)

		authCtx, err := ex.authContext()
		if err != nil {
			return ex.refuse("invalid authentication context")
		}
		sl, ke2, err := ex.server.StartLogin(ke1, authCtx)
		if err != nil {
			return ex.refuse("OPAQUE StartLogin failed")
		}
		ex.serverLogin = sl
		ex.step = StepAwaitingProof
		return ex.step, "admit-response " + base64.StdEncoding.EncodeToString(ke2)

	case "admit-response":
		if len(parts) != 2 || ex.role != RoleAssistant || ex.step != StepAwaitingResponse || ex.clientLogin == nil {
			return ex.fail("unexpected admission response")
		}
		ke2, ok := decodeAdmissionPart(parts[1], 1, 1024)
		if !ok {
			return ex.fail("invalid OPAQUE KE2 in admission response")
		}
		ke3, sk, err := ex.clientLogin.Finish(ke2)
		ex.clientLogin = nil
		if err != nil {
			ex.step = StepRefused
			ex.lastError = "incorrect password or channel binding mismatch"
			return ex.step, ""
		}
		ex.sessionKey = append([]byte(nil), sk[:]...)
		clear(sk[:])
		ex.step = StepAwaitingConfirmation
		return ex.step, "admit-proof " + base64.StdEncoding.EncodeToString(ke3)

	case "admit-proof":
		if len(parts) != 2 || ex.role != RoleReceiver || ex.step != StepAwaitingProof || ex.serverLogin == nil {
			return ex.fail("unexpected admission proof")
		}
		ke3, ok := decodeAdmissionPart(parts[1], 1, 512)
		if !ok {
			ex.serverLogin.Close()
			ex.serverLogin = nil
			return ex.refuse("invalid OPAQUE KE3 in admission proof")
		}
		sk, err := ex.serverLogin.Finish(ke3)
		ex.serverLogin = nil
		if err != nil {
			return ex.refuse("incorrect password")
		}
		ex.sessionKey = append([]byte(nil), sk[:]...)
		clear(sk[:])
		ex.step = StepGranted
		return ex.step, "admit-ok"

	case "admit-ok":
		if len(parts) != 1 || ex.role != RoleAssistant || ex.step != StepAwaitingConfirmation || len(ex.sessionKey) == 0 {
			return ex.fail("unexpected admission confirmation")
		}
		ex.step = StepGranted
		return ex.step, ""

	case "admit-no":
		if len(parts) != 1 || ex.role != RoleAssistant ||
			(ex.step != StepAwaitingResponse && ex.step != StepAwaitingConfirmation) {
			return ex.fail("unexpected admission refusal")
		}
		if ex.clientLogin != nil {
			ex.clientLogin.Close()
			ex.clientLogin = nil
		}
		clear(ex.sessionKey)
		ex.sessionKey = nil
		ex.step = StepRefused
		ex.lastError = "remote peer refused authentication"
		return ex.step, ""

	default:
		return ex.fail("unknown admission message")
	}
}
