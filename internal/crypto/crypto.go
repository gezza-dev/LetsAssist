package crypto

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"fmt"
	"strings"

	"golang.org/x/crypto/chacha20poly1305"
)

const (
	Ed25519SecretSize    = 32
	Ed25519PublicSize    = 32
	Ed25519SignatureSize = 64

	SealKeySize   = 32
	SealNonceSize = 24
	SealTagSize   = 16
	MaxLabelLen   = 255
	MaxSealLen    = 65535
	MaxMessageLen = 65535

	TemporaryPasswordLen      = 8
	TemporaryPasswordAlphabet = "abcdefghijkmnopqrstuvwxyz0123456789" // 35 chars, excludes 'l'

	subkeyDomain   = "LetsAssist subkey v1"
	deviceIDDomain = "LetsAssist/public-rendezvous/device-id/v1\x00"
)

// DeviceKeyIdentity represents a device's persistent Ed25519 signing identity
// and its deterministically derived 12-digit formatted Device ID.
type DeviceKeyIdentity struct {
	DeviceID  string                     // Formatted "XXX XXX XXX XXX"
	RawDigits string                     // 12 digits "XXXXXXXXXXXX"
	Secret    [Ed25519SecretSize]byte    // 32-byte Ed25519 seed
	PublicKey [Ed25519PublicSize]byte    // 32-byte Ed25519 public key
}

// Clear zeroes the private signing seed in memory.
func (d *DeviceKeyIdentity) Clear() {
	if d != nil {
		clear(d.Secret[:])
	}
}

// GenerateSigningKey generates a fresh 32-byte Ed25519 seed and 32-byte public key.
func GenerateSigningKey() (secret [Ed25519SecretSize]byte, public [Ed25519PublicSize]byte, err error) {
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return secret, public, err
	}
	copy(secret[:], priv.Seed())
	copy(public[:], pub)
	clear(priv)
	return secret, public, nil
}

// SigningPublicKey derives the 32-byte Ed25519 public key from a 32-byte seed.
func SigningPublicKey(secret [Ed25519SecretSize]byte) [Ed25519PublicSize]byte {
	var pub [Ed25519PublicSize]byte
	priv := ed25519.NewKeyFromSeed(secret[:])
	defer clear(priv)
	copy(pub[:], priv.Public().(ed25519.PublicKey))
	return pub
}

// Sign signs message (0..65535 bytes) with a 32-byte Ed25519 seed.
func Sign(secret [Ed25519SecretSize]byte, message []byte) ([Ed25519SignatureSize]byte, error) {
	var sig [Ed25519SignatureSize]byte
	if len(message) > MaxMessageLen {
		return sig, ErrCryptoInvalidArg
	}
	priv := ed25519.NewKeyFromSeed(secret[:])
	defer clear(priv)
	raw := ed25519.Sign(priv, message)
	copy(sig[:], raw)
	return sig, nil
}

// VerifySignature verifies an Ed25519 signature over message (0..65535 bytes).
func VerifySignature(public [Ed25519PublicSize]byte, message []byte, sig [Ed25519SignatureSize]byte) bool {
	if len(message) > MaxMessageLen {
		return false
	}
	return ed25519.Verify(public[:], message, sig[:])
}

// DeriveDeviceIDDigits computes the deterministic 12-digit Device ID from an Ed25519
// 32-byte public key using the exact LetsAssist 1.0.0 big-endian mod 10^12 fold.
func DeriveDeviceIDDigits(public [Ed25519PublicSize]byte) string {
	h := sha256.New()
	h.Write([]byte(deviceIDDomain))
	h.Write(public[:])
	digest := h.Sum(nil)

	var n uint64
	for _, b := range digest {
		n = (n*256 + uint64(b)) % 1_000_000_000_000
	}
	return fmt.Sprintf("%012d", n)
}

// FormatDeviceID formats a 12-digit (or legacy 9-digit) string with spaces every 3 digits.
func FormatDeviceID(digits string) (string, bool) {
	return NormalizeDeviceID(digits)
}

// NormalizeDeviceID strips spaces/hyphens, validates 9 or 12 ASCII digits, and
// returns the canonical spaced form ("XXX XXX XXX XXX" or "XXX XXX XXX").
func NormalizeDeviceID(input string) (string, bool) {
	var b strings.Builder
	b.Grow(12)
	for i := 0; i < len(input); i++ {
		ch := input[i]
		if ch == ' ' || ch == '-' || ch == '\t' {
			continue
		}
		if ch < '0' || ch > '9' {
			return "", false
		}
		b.WriteByte(ch)
		if b.Len() > 12 {
			return "", false
		}
	}
	digits := b.String()
	switch len(digits) {
	case 9:
		return digits[0:3] + " " + digits[3:6] + " " + digits[6:9], true
	case 12:
		return digits[0:3] + " " + digits[3:6] + " " + digits[6:9] + " " + digits[9:12], true
	default:
		return "", false
	}
}

// CompactDeviceID strips spaces from a normalized device ID, returning raw digits.
func CompactDeviceID(input string) (string, bool) {
	norm, ok := NormalizeDeviceID(input)
	if !ok {
		return "", false
	}
	return strings.ReplaceAll(norm, " ", ""), true
}

// IdentityFromSecret reconstructs a DeviceKeyIdentity from a stored 32-byte Ed25519 seed.
func IdentityFromSecret(secret [Ed25519SecretSize]byte) DeviceKeyIdentity {
	pub := SigningPublicKey(secret)
	digits := DeriveDeviceIDDigits(pub)
	formatted, _ := NormalizeDeviceID(digits)
	return DeviceKeyIdentity{
		DeviceID:  formatted,
		RawDigits: digits,
		Secret:    secret,
		PublicKey: pub,
	}
}

// GenerateDeviceKeyIdentity creates a brand-new Ed25519 device identity.
func GenerateDeviceKeyIdentity() (DeviceKeyIdentity, error) {
	secret, _, err := GenerateSigningKey()
	if err != nil {
		return DeviceKeyIdentity{}, err
	}
	return IdentityFromSecret(secret), nil
}

// DeriveKey derives a 32-byte subkey from shared material (1..65535 bytes) and
// a non-empty domain-separation label (1..255 bytes), matching Rust la_derive_key.
func DeriveKey(material []byte, label string) ([SealKeySize]byte, error) {
	var key [SealKeySize]byte
	if len(material) == 0 || len(material) > MaxMessageLen || len(label) == 0 || len(label) > MaxLabelLen {
		return key, ErrCryptoInvalidArg
	}
	h := sha256.New()
	h.Write([]byte(subkeyDomain))
	h.Write([]byte{byte(len(label))})
	h.Write([]byte(label))
	h.Write(material)
	copy(key[:], h.Sum(nil))
	return key, nil
}

// Seal encrypts plaintext (1..65535 bytes) with XChaCha20-Poly1305 and associated
// data (0..65535 bytes), prepending the random 24-byte nonce (matching Rust la_seal).
func Seal(key [SealKeySize]byte, associated, plaintext []byte) ([]byte, error) {
	if len(plaintext) == 0 || len(plaintext) > MaxSealLen || len(associated) > MaxMessageLen {
		return nil, ErrCryptoInvalidArg
	}
	aead, err := chacha20poly1305.NewX(key[:])
	if err != nil {
		return nil, ErrCryptoInternal
	}
	out := make([]byte, SealNonceSize, SealNonceSize+len(plaintext)+SealTagSize)
	if _, err := rand.Read(out[:SealNonceSize]); err != nil {
		return nil, ErrCryptoInternal
	}
	out = aead.Seal(out, out[:SealNonceSize], plaintext, associated)
	return out, nil
}

// Open verifies and decrypts an XChaCha20-Poly1305 envelope produced by Seal or Rust la_seal.
func Open(key [SealKeySize]byte, associated, sealed []byte) ([]byte, error) {
	const minSealed = SealNonceSize + SealTagSize + 1
	const maxSealed = SealNonceSize + MaxSealLen + SealTagSize
	if len(sealed) < minSealed || len(sealed) > maxSealed || len(associated) > MaxMessageLen {
		return nil, ErrCryptoInvalidMessage
	}
	aead, err := chacha20poly1305.NewX(key[:])
	if err != nil {
		return nil, ErrCryptoInternal
	}
	pt, err := aead.Open(nil, sealed[:SealNonceSize], sealed[SealNonceSize:], associated)
	if err != nil {
		return nil, ErrCryptoAuthFailed
	}
	return pt, nil
}

// GenerateTemporaryPassword generates an unbiased 8-character password from the
// 35-character LetsAssist alphabet (lowercase letters minus 'l', plus digits 0..9).
func GenerateTemporaryPassword() (string, error) {
	const alphabetLen = len(TemporaryPasswordAlphabet) // 35
	const rejectThreshold = 245                        // 35 * 7 = 245

	var out [TemporaryPasswordLen]byte
	var buf [32]byte
	pos := 0
	for pos < TemporaryPasswordLen {
		if _, err := rand.Read(buf[:]); err != nil {
			return "", err
		}
		for _, candidate := range buf {
			if int(candidate) < rejectThreshold {
				out[pos] = TemporaryPasswordAlphabet[int(candidate)%alphabetLen]
				pos++
				if pos == TemporaryPasswordLen {
					break
				}
			}
		}
	}
	clear(buf[:])
	s := string(out[:])
	clear(out[:])
	return s, nil
}

// GenerateReplacementTemporaryPassword generates a new temporary password guaranteed
// to differ from previousPassword.
func GenerateReplacementTemporaryPassword(previousPassword string) (string, error) {
	prev := NormalizeTemporaryPassword(previousPassword)
	for i := 0; i < 16; i++ {
		next, err := GenerateTemporaryPassword()
		if err != nil {
			return "", err
		}
		if subtle.ConstantTimeCompare([]byte(next), []byte(prev)) == 0 {
			return next, nil
		}
	}
	return "", ErrCryptoInternal
}

// NormalizeTemporaryPassword trims spaces and lowercases ASCII characters.
func NormalizeTemporaryPassword(input string) string {
	return strings.ToLower(strings.TrimSpace(input))
}

// CheckTemporaryPassword verifies whether candidate is a syntactically valid 8-char
// LetsAssist temporary password.
func CheckTemporaryPassword(candidate string) bool {
	norm := NormalizeTemporaryPassword(candidate)
	if len(norm) != TemporaryPasswordLen {
		return false
	}
	for i := 0; i < len(norm); i++ {
		if strings.IndexByte(TemporaryPasswordAlphabet, norm[i]) < 0 {
			return false
		}
	}
	return true
}

// RandomBytes returns n cryptographically secure random bytes.
func RandomBytes(n int) ([]byte, error) {
	if n <= 0 {
		return nil, ErrCryptoInvalidArg
	}
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		return nil, err
	}
	return b, nil
}
