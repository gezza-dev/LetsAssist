package config

import (
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"

	"github.com/LetsAssistProject/letsassist/internal/crypto"
	"github.com/LetsAssistProject/letsassist/pkg/proxy"
)

const (
	IdentityFormatV1 = "LETSASSIST-IDENTITY-1"
	IdentityFormatV2 = "LETSASSIST-IDENTITY-2"
	IdentityFormatV3 = "LETSASSIST-IDENTITY-3"
)

type identitySection struct {
	Format        string `json:"format"`
	Locator       string `json:"locator"`
	KeyIdentity   string `json:"keyIdentity"`
	SigningSecret string `json:"signingSecret"`
}

// StoredDeviceIdentity combines the cryptographic Ed25519 identity with its
// 32-char lowercase hex KeyIdentity used in LAN discovery (LA-LAN1).
type StoredDeviceIdentity struct {
	crypto.DeviceKeyIdentity
	KeyIdentity string // 32 lowercase hex chars
}

// LoadOrCreateDeviceIdentity loads the persisted device identity from settings.json
// (supporting both OS-protected vault/DPAPI secrets and base64 Ed25519 seeds from
// Pascal 1.0.0) or creates and persists a new LETSASSIST-IDENTITY-3 entry.
func LoadOrCreateDeviceIdentity(store *Store, tlsCertHash [32]byte) (StoredDeviceIdentity, error) {
	var sec identitySection
	exists, err := store.ReadSection("identity", &sec)
	if err != nil {
		return StoredDeviceIdentity{}, err
	}
	if exists && strings.TrimSpace(sec.SigningSecret) != "" {
		seed, wasProtected, err := decodeSigningSecret(sec.SigningSecret)
		if err != nil {
			return StoredDeviceIdentity{}, fmt.Errorf("unseal device signing secret: %w", err)
		}
		devID := crypto.IdentityFromSecret(seed)
		keyID := strings.ToLower(strings.TrimSpace(sec.KeyIdentity))
		if !isValidKeyIdentityHex(keyID) {
			keyID = hex.EncodeToString(devID.PublicKey[:16])
		}
		// Opportunistically upgrade plaintext base64 seed to OS-protected storage if supported.
		if !wasProtected {
			if wrapped, err := proxy.ProtectPassword(base64.StdEncoding.EncodeToString(seed[:])); err == nil && wrapped != "" {
				sec.Format = IdentityFormatV3
				sec.Locator = devID.DeviceID
				sec.KeyIdentity = keyID
				sec.SigningSecret = wrapped
				_ = store.WriteSection("identity", sec, false)
			}
		}
		return StoredDeviceIdentity{
			DeviceKeyIdentity: devID,
			KeyIdentity:       keyID,
		}, nil
	}

	devID, err := crypto.GenerateDeviceKeyIdentity()
	if err != nil {
		return StoredDeviceIdentity{}, err
	}
	var keyID string
	if tlsCertHash != ([32]byte{}) {
		keyID = hex.EncodeToString(tlsCertHash[:16])
	} else {
		keyID = hex.EncodeToString(devID.PublicKey[:16])
	}

	rawB64 := base64.StdEncoding.EncodeToString(devID.Secret[:])
	secretField := rawB64
	if wrapped, err := proxy.ProtectPassword(rawB64); err == nil && wrapped != "" {
		secretField = wrapped
	}

	newSec := identitySection{
		Format:        IdentityFormatV3,
		Locator:       devID.DeviceID,
		KeyIdentity:   keyID,
		SigningSecret: secretField,
	}
	if err := store.WriteSection("identity", newSec, false); err != nil {
		devID.Clear()
		return StoredDeviceIdentity{}, err
	}
	return StoredDeviceIdentity{
		DeviceKeyIdentity: devID,
		KeyIdentity:       keyID,
	}, nil
}

func decodeSigningSecret(stored string) ([crypto.Ed25519SecretSize]byte, bool, error) {
	var seed [crypto.Ed25519SecretSize]byte
	trimmed := strings.TrimSpace(stored)

	// First try raw 32-byte base64 seed (legacy/portable representation).
	if raw, err := base64.StdEncoding.DecodeString(trimmed); err == nil && len(raw) == crypto.Ed25519SecretSize {
		copy(seed[:], raw)
		clear(raw)
		return seed, false, nil
	}

	// Otherwise unprotect via OS vault / DPAPI / libsecret.
	unwrapped, err := proxy.UnprotectPassword(trimmed)
	if err != nil {
		return seed, true, err
	}
	if raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(unwrapped)); err == nil && len(raw) == crypto.Ed25519SecretSize {
		copy(seed[:], raw)
		clear(raw)
		return seed, true, nil
	}
	if len(unwrapped) == crypto.Ed25519SecretSize {
		copy(seed[:], []byte(unwrapped))
		return seed, true, nil
	}
	return seed, true, errors.New("decoded signing secret is not 32 bytes")
}

func isValidKeyIdentityHex(s string) bool {
	if len(s) != 32 {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) {
			return false
		}
	}
	return true
}
