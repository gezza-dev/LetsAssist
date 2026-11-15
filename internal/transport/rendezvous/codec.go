package rendezvous

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/url"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/LetsAssistProject/letsassist/internal/config"
	"github.com/LetsAssistProject/letsassist/internal/crypto"
)

const (
	PublicTopicDomain     = "LetsAssist/public-rendezvous/lookup/v1"
	PublicPacketDomain    = "LetsAssist/public-rendezvous/packet/v1"
	PublicAdmissionDomain = "LetsAssist/public-rendezvous/admission/v1"
	PublicPayloadInfo     = "public-rendezvous/payload/v1"
	PublicPayloadAAD      = "LetsAssist rendezvous endpoint v1"
	TailcatRequestPayload = "transport tailcat-derp-v1"

	MaxPublicPacketBytes = 4096
	MaxSealedPlainBytes  = 4096
	PacketTTLSeconds     = 90
	MaxClockSkewSeconds  = 100
)

// DigitsOnly strips spaces and dashes from a formatted 12-digit Device ID.
func DigitsOnly(id string) string {
	var b strings.Builder
	b.Grow(len(id))
	for i := 0; i < len(id); i++ {
		c := id[i]
		if c >= '0' && c <= '9' {
			b.WriteByte(c)
		}
	}
	return b.String()
}

// PublicIdentity derives the canonical 12-digit LetsAssist ID from an Ed25519 public key.
func PublicIdentity(pubKey ed25519.PublicKey) (string, error) {
	if len(pubKey) != ed25519.PublicKeySize {
		return "", errors.New("invalid Ed25519 public key length")
	}
	var arr [32]byte
	copy(arr[:], pubKey)
	return crypto.DeriveDeviceIDDigits(arr), nil
}

// PublicTopic matches the deployed Pascal v1 topic. Its fpjson constructor
// truncates the hash input at the NUL before the ID, so v1 shares one topic.
// The assistant still checks the signed receiver identity against the target ID.
func PublicTopic(id string) (string, error) {
	if len(DigitsOnly(id)) != 12 {
		return "", errors.New("invalid 12-digit rendezvous ID")
	}
	sum := sha256.Sum256([]byte(PublicTopicDomain))
	return hex.EncodeToString(sum[:]), nil
}

// FreshNonceB64 generates 16 cryptographically random bytes encoded as standard Base64.
func FreshNonceB64() (string, error) {
	var raw [16]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", err
	}
	return base64.StdEncoding.EncodeToString(raw[:]), nil
}

// PublicBinding builds the canonical JSON array string binding OPAQUE admission to the
// exact rendezvous backend, topic, attempt nonce, and Ed25519 peer identities.
func PublicBinding(backend, topic, attemptB64, receiverPubB64, assistantPubB64 string) string {
	var out strings.Builder
	writePascalJSONArrayStrings(&out, PublicAdmissionDomain, backend, topic, attemptB64, receiverPubB64, assistantPubB64)
	out.WriteByte(']')
	return out.String()
}

// PublicPacket represents a signed public rendezvous envelope (v1).
type PublicPacket struct {
	Topic     string
	Attempt   string
	Sender    string
	Recipient string
	MessageID string
	Kind      string
	Payload   string
	Signature string
	Expires   int64
	Sequence  int64
}

type wirePublicPacket struct {
	V       int    `json:"v"`
	Topic   string `json:"topic"`
	Attempt string `json:"attempt"`
	Sender  string `json:"sender"`
	To      string `json:"to"`
	MID     string `json:"mid"`
	Kind    string `json:"kind"`
	Expires int64  `json:"expires"`
	Seq     int64  `json:"seq"`
	Payload string `json:"payload"`
	Sig     string `json:"sig"`
}

// The signed packet and OPAQUE binding use the bytes of fpjson TJSONArray.AsJSON.
// fpjson uses comma-space separators, uppercase control escapes, and literal
// UTF-8 (including U+2028 and U+2029).
func writePascalJSONArrayStrings(out *strings.Builder, values ...string) {
	out.WriteByte('[')
	for i, value := range values {
		if i > 0 {
			out.WriteString(", ")
		}
		writePascalJSONString(out, value)
	}
}

func writePascalJSONString(out *strings.Builder, value string) {
	const hexDigits = "0123456789ABCDEF"
	out.WriteByte('"')
	for i := 0; i < len(value); i++ {
		c := value[i]
		switch c {
		case '"', '\\':
			out.WriteByte('\\')
			out.WriteByte(c)
		case '\b':
			out.WriteString(`\b`)
		case '\t':
			out.WriteString(`\t`)
		case '\n':
			out.WriteString(`\n`)
		case '\f':
			out.WriteString(`\f`)
		case '\r':
			out.WriteString(`\r`)
		default:
			if c < ' ' {
				out.WriteString(`\u00`)
				out.WriteByte(hexDigits[c>>4])
				out.WriteByte(hexDigits[c&0xf])
			} else {
				out.WriteByte(c)
			}
		}
	}
	out.WriteByte('"')
}

func publicCanonicalBytes(p PublicPacket) ([]byte, error) {
	fields := []string{
		PublicPacketDomain,
		p.Topic,
		p.Attempt,
		p.Sender,
		p.Recipient,
		p.MessageID,
		p.Kind,
	}
	for _, field := range append(fields, p.Payload) {
		// The Pascal array constructor truncates strings at NUL. Reject these
		// values so distinct packet fields cannot share the same signature.
		if !utf8.ValidString(field) || strings.IndexByte(field, 0) >= 0 {
			return nil, errors.New("invalid public rendezvous packet text")
		}
	}
	var out strings.Builder
	writePascalJSONArrayStrings(&out, fields...)
	out.WriteString(", ")
	out.WriteString(strconv.FormatInt(p.Expires, 10))
	out.WriteString(", ")
	out.WriteString(strconv.FormatInt(p.Sequence, 10))
	out.WriteString(", ")
	writePascalJSONString(&out, p.Payload)
	out.WriteByte(']')
	return []byte(out.String()), nil
}

// EncodePublicPacket signs and serializes a PublicPacket using the sender's Ed25519 private key.
func EncodePublicPacket(p PublicPacket, privKey ed25519.PrivateKey) (string, error) {
	if len(privKey) != ed25519.PrivateKeySize {
		return "", errors.New("invalid Ed25519 private key")
	}
	if p.Sender == "" {
		pub := privKey.Public().(ed25519.PublicKey)
		p.Sender = base64.StdEncoding.EncodeToString(pub)
	}
	canon, err := publicCanonicalBytes(p)
	if err != nil {
		return "", err
	}
	sig := ed25519.Sign(privKey, canon)
	w := wirePublicPacket{
		V:       1,
		Topic:   p.Topic,
		Attempt: p.Attempt,
		Sender:  p.Sender,
		To:      p.Recipient,
		MID:     p.MessageID,
		Kind:    p.Kind,
		Expires: p.Expires,
		Seq:     p.Sequence,
		Payload: p.Payload,
		Sig:     base64.StdEncoding.EncodeToString(sig),
	}
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(w); err != nil {
		return "", err
	}
	raw := string(bytes.TrimSuffix(buf.Bytes(), []byte("\n")))
	if len(raw) > MaxPublicPacketBytes {
		return "", errors.New("public rendezvous packet exceeds 4096 bytes")
	}
	return raw, nil
}

func decodeFixedB64(text string, expectedLen int) ([]byte, bool) {
	if text == "" {
		return nil, false
	}
	b, err := base64.StdEncoding.DecodeString(text)
	if err != nil || len(b) != expectedLen {
		return nil, false
	}
	return b, true
}

func validPacketKind(kind string) bool {
	switch kind {
	case "discover", "ready", "select", "selected", "data", "ack", "bye":
		return true
	default:
		return false
	}
}

// DecodePublicPacket strictly validates and verifies a signed PublicPacket JSON string
// matching LetsAssistPublicRendezvousCodec.pas byte-for-byte.
func DecodePublicPacket(raw, expectedTopic string, nowUnix int64) (PublicPacket, bool) {
	if raw == "" || len(raw) > MaxPublicPacketBytes || !utf8.ValidString(raw) {
		return PublicPacket{}, false
	}
	var rawMap map[string]json.RawMessage
	if err := json.Unmarshal([]byte(raw), &rawMap); err != nil || len(rawMap) != 11 {
		return PublicPacket{}, false
	}
	var w wirePublicPacket
	dec := json.NewDecoder(strings.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&w); err != nil {
		return PublicPacket{}, false
	}
	if w.V != 1 || w.Topic != expectedTopic || !validPacketKind(w.Kind) {
		return PublicPacket{}, false
	}
	if len(w.Payload) > 3072 {
		return PublicPacket{}, false
	}
	if _, ok := decodeFixedB64(w.Attempt, 16); !ok {
		return PublicPacket{}, false
	}
	if _, ok := decodeFixedB64(w.MID, 16); !ok {
		return PublicPacket{}, false
	}
	senderPub, ok := decodeFixedB64(w.Sender, ed25519.PublicKeySize)
	if !ok {
		return PublicPacket{}, false
	}
	if w.To != "" {
		if _, ok := decodeFixedB64(w.To, ed25519.PublicKeySize); !ok {
			return PublicPacket{}, false
		}
	}
	sigBytes, ok := decodeFixedB64(w.Sig, ed25519.SignatureSize)
	if !ok {
		return PublicPacket{}, false
	}
	if w.Expires <= nowUnix || w.Expires > nowUnix+MaxClockSkewSeconds {
		return PublicPacket{}, false
	}
	if w.Kind == "data" {
		if w.Seq < 1 || w.Seq > 1_000_000 {
			return PublicPacket{}, false
		}
	} else if w.Seq != 0 {
		return PublicPacket{}, false
	}

	pkt := PublicPacket{
		Topic:     w.Topic,
		Attempt:   w.Attempt,
		Sender:    w.Sender,
		Recipient: w.To,
		MessageID: w.MID,
		Kind:      w.Kind,
		Payload:   w.Payload,
		Signature: w.Sig,
		Expires:   w.Expires,
		Sequence:  w.Seq,
	}
	canon, err := publicCanonicalBytes(pkt)
	if err != nil {
		return PublicPacket{}, false
	}
	if !ed25519.Verify(ed25519.PublicKey(senderPub), canon, sigBytes) {
		return PublicPacket{}, false
	}
	return pkt, true
}

// SealPublicPayload encrypts an endpoint/transport offer under the 64-byte OPAQUE session key.
func SealPublicPayload(sessionKey []byte, plaintext string) (string, error) {
	if len(sessionKey) != crypto.OpaqueSessionKeyLen {
		return "", errors.New("invalid OPAQUE session key length")
	}
	if plaintext == "" || len(plaintext) > MaxSealedPlainBytes {
		return "", errors.New("invalid public payload length")
	}
	key, err := crypto.DeriveKey(sessionKey, PublicPayloadInfo)
	if err != nil {
		return "", err
	}
	defer clear(key[:])
	ct, err := crypto.Seal(key, []byte(PublicPayloadAAD), []byte(plaintext))
	if err != nil {
		return "", err
	}
	return "sealed " + base64.StdEncoding.EncodeToString(ct), nil
}

// OpenPublicPayload verifies and decrypts a "sealed <b64>" envelope under the 64-byte OPAQUE session key.
func OpenPublicPayload(sessionKey []byte, envelope string) (string, error) {
	if len(sessionKey) != crypto.OpaqueSessionKeyLen {
		return "", errors.New("invalid OPAQUE session key length")
	}
	if !strings.HasPrefix(envelope, "sealed ") {
		return "", errors.New("missing sealed prefix")
	}
	raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(envelope[7:]))
	if err != nil || len(raw) == 0 {
		return "", errors.New("invalid base64 sealed payload")
	}
	key, err := crypto.DeriveKey(sessionKey, PublicPayloadInfo)
	if err != nil {
		return "", err
	}
	defer clear(key[:])
	plain, err := crypto.Open(key, []byte(PublicPayloadAAD), raw)
	if err != nil {
		return "", err
	}
	if len(plain) == 0 || len(plain) > MaxSealedPlainBytes {
		return "", errors.New("invalid decrypted payload size")
	}
	return string(plain), nil
}

// FormatLocalAddressOffer formats a direct LAN IP+port endpoint offer ("address <ip> <port>").
func FormatLocalAddressOffer(ip string, port uint16) string {
	return fmt.Sprintf("address %s %d", strings.TrimSpace(ip), port)
}

// ParseLocalAddressOffer parses "address <ip> <port>".
func ParseLocalAddressOffer(plain string) (net.IP, uint16, bool) {
	if !strings.HasPrefix(plain, "address ") {
		return nil, 0, false
	}
	rest := strings.TrimSpace(plain[8:])
	fields := strings.Fields(rest)
	if len(fields) != 2 {
		return nil, 0, false
	}
	ip := net.ParseIP(fields[0])
	if ip == nil {
		return nil, 0, false
	}
	p, err := strconv.ParseUint(fields[1], 10, 16)
	if err != nil || p == 0 {
		return nil, 0, false
	}
	return ip, uint16(p), true
}

// FormatTailcatOffer formats a Tailcat overlay address offer ("tailcat <addr>").
func FormatTailcatOffer(tailcatAddr string) string {
	return "tailcat " + strings.TrimSpace(tailcatAddr)
}

// ParseTailcatOffer extracts `<addr>` from "tailcat <addr>".
func ParseTailcatOffer(plain string) (string, bool) {
	if !strings.HasPrefix(plain, "tailcat ") {
		return "", false
	}
	addr := strings.TrimSpace(plain[8:])
	if addr == "" || strings.ContainsAny(addr, " \t\r\n") {
		return "", false
	}
	return addr, true
}

// NormalizeNostrRelays validates and normalizes up to 5 Nostr relay URLs (defaulting to DefaultNostrRelays).
func NormalizeNostrRelays(relays []string) ([]string, error) {
	var out []string
	seen := make(map[string]struct{})
	for _, raw := range relays {
		for _, line := range strings.Split(raw, "\n") {
			s := strings.TrimSpace(line)
			if s == "" {
				continue
			}
			if len(out) >= config.MaxCustomNostrRelays {
				return nil, errors.New("enter no more than five relays")
			}
			if len(s) > 2048 || strings.ContainsAny(s, " \t#\\") {
				return nil, errors.New("invalid relay URL")
			}
			if !strings.Contains(s, "://") {
				s = "wss://" + s
			}
			u, err := url.Parse(s)
			if err != nil {
				return nil, errors.New("invalid relay URL")
			}
			scheme := strings.ToLower(u.Scheme)
			if scheme != "wss" && scheme != "ws" {
				return nil, errors.New("relay URLs must use wss:// or ws://")
			}
			if u.User != nil || u.Host == "" {
				return nil, errors.New("invalid relay host")
			}
			host := strings.ToLower(u.Hostname())
			port := u.Port()
			if port != "" {
				n, err := strconv.Atoi(port)
				if err != nil || n < 1 || n > 65535 {
					return nil, errors.New("invalid relay port")
				}
				if (scheme == "wss" && n == 443) || (scheme == "ws" && n == 80) {
					port = ""
				}
			}
			authority := host
			if strings.Contains(host, ":") {
				authority = "[" + host + "]"
			}
			if port != "" {
				authority += ":" + port
			}
			path := u.EscapedPath()
			if path == "/" {
				path = ""
			}
			norm := scheme + "://" + authority + path
			if u.RawQuery != "" {
				norm += "?" + u.RawQuery
			}
			if _, dup := seen[norm]; dup {
				return nil, errors.New("duplicate relay URL")
			}
			seen[norm] = struct{}{}
			out = append(out, norm)
		}
	}
	if len(out) == 0 {
		out = append(out, config.DefaultNostrRelays...)
	}
	return out, nil
}

// RelayTransportURL converts a "wss://..." / "ws://..." Nostr relay URL into the canonical
// "https://..." / "http://..." form used by Pascal 1.0.0 in select/selected payloads and PublicBinding!
func RelayTransportURL(wsURL string) (string, error) {
	if strings.HasPrefix(wsURL, "wss://") {
		return "https://" + wsURL[6:], nil
	}
	if strings.HasPrefix(wsURL, "ws://") {
		return "http://" + wsURL[5:], nil
	}
	if strings.HasPrefix(wsURL, "https://") || strings.HasPrefix(wsURL, "http://") {
		return wsURL, nil
	}
	return "", fmt.Errorf("invalid relay URL: %s", wsURL)
}

// RelayWebSocketURL converts a canonical "https://..." / "http://..." transport URL back into "wss://..." / "ws://...".
func RelayWebSocketURL(transportURL string) (string, error) {
	if strings.HasPrefix(transportURL, "https://") {
		return "wss://" + transportURL[8:], nil
	}
	if strings.HasPrefix(transportURL, "http://") {
		return "ws://" + transportURL[7:], nil
	}
	if strings.HasPrefix(transportURL, "wss://") || strings.HasPrefix(transportURL, "ws://") {
		return transportURL, nil
	}
	return "", fmt.Errorf("invalid transport URL: %s", transportURL)
}

func nowUnixSeconds() int64 {
	return time.Now().Unix()
}
