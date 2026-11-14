package lan

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/crypto"
)

const (
	LanIDPrefix     = "LA-ID1|"
	LanIDTimeout    = 1800 * time.Millisecond
	MaxLanIDBytes   = 512
	maxIDReplies5s  = 16
	maxIDChecks     = 32
)

// LookupResult holds a verified LAN peer's IP, QUIC port, and TLS SHA-256 certificate pin.
type LookupResult struct {
	IP          net.IP
	Port        uint16
	CertPinHash [32]byte
	CertPinHex  string
}

// LanCertificateMatches verifies that binding32 matches a 64-char hex TLS fingerprint pin.
func LanCertificateMatches(pinHex string, binding [32]byte) bool {
	if len(pinHex) != 64 || !isHexLen(pinHex, 64) {
		return false
	}
	return strings.EqualFold(pinHex, hex.EncodeToString(binding[:]))
}

// IdentityResponder answers LA-ID1|Q|<12digits>|<nonce> queries for this device
// and verifies Ed25519-signed LA-ID1|R|... responses when looking up a peer on LAN.
type IdentityResponder struct {
	mu          sync.Mutex
	identity    crypto.DeviceKeyIdentity
	pubKeyB64   string
	tlsPinHex   string
	listenPort  uint16

	rateResetAt time.Time
	repliesSent int

	targetDigits string
	lookupNonce  string
	deadline     time.Time
	checksUsed   int
	found        *LookupResult
}

// NewIdentityResponder creates a LAN identity responder/resolver bound to identity and TLS cert hash.
func NewIdentityResponder(identity crypto.DeviceKeyIdentity, tlsCertHash [32]byte, listenPort uint16) *IdentityResponder {
	return &IdentityResponder{
		identity:   identity,
		pubKeyB64:  base64.StdEncoding.EncodeToString(identity.PublicKey[:]),
		tlsPinHex:  strings.ToLower(hex.EncodeToString(tlsCertHash[:])),
		listenPort: listenPort,
	}
}

func (r *IdentityResponder) SetListenPort(port uint16) {
	r.mu.Lock()
	r.listenPort = port
	r.mu.Unlock()
}

// BeginLookup starts an LA-ID1 lookup for a 12-digit Device ID and returns the broadcast query packet.
func (r *IdentityResponder) BeginLookup(deviceID string, now time.Time) (string, error) {
	digits, ok := crypto.CompactDeviceID(deviceID)
	if !ok || len(digits) != 12 {
		return "", errors.New("expected a 12-digit LetsAssist ID")
	}
	var rawNonce [16]byte
	if _, err := rand.Read(rawNonce[:]); err != nil {
		return "", err
	}
	nonceHex := strings.ToUpper(hex.EncodeToString(rawNonce[:]))

	r.mu.Lock()
	defer r.mu.Unlock()
	r.targetDigits = digits
	r.lookupNonce = nonceHex
	r.deadline = now.Add(LanIDTimeout)
	r.checksUsed = 0
	r.found = nil
	return LanIDPrefix + "Q|" + digits + "|" + nonceHex, nil
}

func (r *IdentityResponder) CancelLookup() {
	r.mu.Lock()
	r.deadline = time.Time{}
	r.lookupNonce = ""
	r.targetDigits = ""
	r.found = nil
	r.mu.Unlock()
}

func (r *IdentityResponder) Pending(now time.Time) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.found == nil && r.lookupNonce != "" && now.Before(r.deadline)
}

func (r *IdentityResponder) Found() (LookupResult, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.found == nil {
		return LookupResult{}, false
	}
	return *r.found, true
}

// Receive handles an incoming LA-ID1 UDP datagram from peerAddr, returning an
// optional signed unicast reply when queried for our own 12-digit ID.
func (r *IdentityResponder) Receive(peerAddr uint32, packet string, now time.Time) string {
	if len(packet) > MaxLanIDBytes || !strings.HasPrefix(packet, LanIDPrefix) {
		return ""
	}
	parts := strings.Split(packet, "|")

	r.mu.Lock()
	defer r.mu.Unlock()

	// Incoming query for our own 12-digit ID: LA-ID1|Q|<id12>|<nonce32hex>
	if len(parts) == 4 && parts[1] == "Q" && parts[2] == r.identity.RawDigits &&
		isHexLen(parts[3], 32) && r.listenPort > 0 && isHexLen(r.tlsPinHex, 64) {
		if now.After(r.rateResetAt) {
			r.rateResetAt = now.Add(5 * time.Second)
			r.repliesSent = 0
		}
		if r.repliesSent >= maxIDReplies5s {
			return ""
		}
		r.repliesSent++
		statement := fmt.Sprintf("%sR|%s|%s|%s|%d|%s",
			LanIDPrefix, r.identity.RawDigits, parts[3], r.pubKeyB64, r.listenPort, r.tlsPinHex)
		sig, err := crypto.Sign(r.identity.Secret, []byte(statement))
		if err != nil {
			return ""
		}
		return statement + "|" + base64.StdEncoding.EncodeToString(sig[:])
	}

	// Incoming signed response for our active lookup:
	// LA-ID1|R|<id12>|<nonce32hex>|<pubB64>|<port>|<tlsPin64hex>|<sigB64>
	if len(parts) == 8 && parts[1] == "R" &&
		r.found == nil && r.lookupNonce != "" && now.Before(r.deadline) &&
		parts[2] == r.targetDigits && parts[3] == r.lookupNonce && isHexLen(parts[6], 64) {
		if r.checksUsed >= maxIDChecks {
			return ""
		}
		portNum, err := strconv.Atoi(parts[5])
		if err != nil || portNum < 1 || portNum > 65535 {
			return ""
		}
		r.checksUsed++

		pubBytes, err1 := base64.StdEncoding.DecodeString(parts[4])
		sigBytes, err2 := base64.StdEncoding.DecodeString(parts[7])
		if err1 != nil || err2 != nil || len(pubBytes) != crypto.Ed25519PublicSize || len(sigBytes) != crypto.Ed25519SignatureSize {
			return ""
		}
		var pub [crypto.Ed25519PublicSize]byte
		var sig [crypto.Ed25519SignatureSize]byte
		copy(pub[:], pubBytes)
		copy(sig[:], sigBytes)

		if crypto.DeriveDeviceIDDigits(pub) != r.targetDigits {
			return ""
		}
		statement := packet[:len(packet)-len(parts[7])-1]
		if !crypto.VerifySignature(pub, []byte(statement), sig) {
			return ""
		}
		pinBytes, err := hex.DecodeString(parts[6])
		if err != nil || len(pinBytes) != 32 {
			return ""
		}
		var pinHash [32]byte
		copy(pinHash[:], pinBytes)
		r.found = &LookupResult{
			IP:          Uint32ToIPv4(peerAddr),
			Port:        uint16(portNum),
			CertPinHash: pinHash,
			CertPinHex:  strings.ToLower(parts[6]),
		}
		r.deadline = time.Time{}
	}
	return ""
}

func isHexLen(s string, want int) bool {
	if len(s) != want {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
			return false
		}
	}
	return true
}
