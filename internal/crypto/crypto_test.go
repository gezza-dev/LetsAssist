package crypto

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"errors"
	"strings"
	"testing"
)

func TestOPAQUEHandshakeAndRejections(t *testing.T) {
	if err := CheckABI(); err != nil {
		t.Fatalf("CheckABI: %v", err)
	}

	pw, err := GenerateTemporaryPassword()
	if err != nil {
		t.Fatalf("GenerateTemporaryPassword: %v", err)
	}
	if !CheckTemporaryPassword(pw) || strings.ContainsRune(pw, 'l') {
		t.Fatalf("invalid generated temporary password: %q", pw)
	}

	server, err := NewOpaqueServer(pw, "")
	if err != nil {
		t.Fatalf("NewOpaqueServer: %v", err)
	}
	defer server.Close()

	authCtx := []byte("LetsAssist OPAQUE transcript v4\x00test-context")

	clientLogin, ke1, err := StartOpaqueClientLogin(pw, "", authCtx)
	if err != nil {
		t.Fatalf("StartOpaqueClientLogin: %v", err)
	}
	defer clientLogin.Close()

	serverLogin, ke2, err := server.StartLogin(ke1, authCtx)
	if err != nil {
		t.Fatalf("server.StartLogin: %v", err)
	}
	defer serverLogin.Close()

	ke3, clientKey, err := clientLogin.Finish(ke2)
	if err != nil {
		t.Fatalf("clientLogin.Finish: %v", err)
	}
	serverKey, err := serverLogin.Finish(ke3)
	if err != nil {
		t.Fatalf("serverLogin.Finish: %v", err)
	}
	if clientKey != serverKey {
		t.Fatal("OPAQUE session key mismatch between client and server")
	}

	// Single-use login handles must reject reuse.
	if _, err := serverLogin.Finish(ke3); !errors.Is(err, ErrCryptoInvalidState) {
		t.Fatalf("expected ErrCryptoInvalidState on reused server login, got %v", err)
	}

	// Wrong password must fail authentication.
	wrongPw, err := GenerateReplacementTemporaryPassword(pw)
	if err != nil {
		t.Fatal(err)
	}
	badClient, badKE1, err := StartOpaqueClientLogin(wrongPw, "", authCtx)
	if err != nil {
		t.Fatal(err)
	}
	defer badClient.Close()
	srvLogin2, badKE2, err := server.StartLogin(badKE1, authCtx)
	if err != nil {
		t.Fatal(err)
	}
	defer srvLogin2.Close()
	if _, _, err := badClient.Finish(badKE2); !errors.Is(err, ErrCryptoAuthFailed) {
		t.Fatalf("expected ErrCryptoAuthFailed for wrong password, got %v", err)
	}

	// Mismatched transcript context must fail authentication.
	mismatchClient, mKE1, err := StartOpaqueClientLogin(pw, "", []byte("context-A"))
	if err != nil {
		t.Fatal(err)
	}
	defer mismatchClient.Close()
	srvLogin3, mKE2, err := server.StartLogin(mKE1, []byte("context-B"))
	if err != nil {
		t.Fatal(err)
	}
	defer srvLogin3.Close()
	if mKE3, _, err := mismatchClient.Finish(mKE2); err == nil {
		if _, err2 := srvLogin3.Finish(mKE3); err2 == nil {
			t.Fatal("mismatched OPAQUE transcript context succeeded")
		}
	}
}

func TestSubkeyAndSealRustCrossCompatibility(t *testing.T) {
	material := bytes.Repeat([]byte{0x42}, 64)
	label := "letsassist-admission-credential-v1"

	goKey, err := DeriveKey(material, label)
	if err != nil {
		t.Fatalf("DeriveKey: %v", err)
	}
	rustKey, err := nativeDeriveKey(material, label)
	if err != nil {
		t.Fatalf("nativeDeriveKey: %v", err)
	}
	if !bytes.Equal(goKey[:], rustKey) {
		t.Fatalf("DeriveKey mismatch: go=%x rust=%x", goKey, rustKey)
	}

	aad := []byte("associated-session-metadata")
	plaintext := []byte("transport tailcat-derp-v1\ntailcat tc_secret_token")

	// Seal in Go -> Open in Rust!
	sealedByGo, err := Seal(goKey, aad, plaintext)
	if err != nil {
		t.Fatalf("Seal: %v", err)
	}
	openedByRust, err := nativeOpen(goKey, aad, sealedByGo)
	if err != nil {
		t.Fatalf("nativeOpen of Go envelope failed: %v", err)
	}
	if !bytes.Equal(openedByRust, plaintext) {
		t.Fatalf("openedByRust=%q want=%q", openedByRust, plaintext)
	}

	// Seal in Rust -> Open in Go!
	sealedByRust, err := nativeSeal(goKey, aad, plaintext)
	if err != nil {
		t.Fatalf("nativeSeal: %v", err)
	}
	openedByGo, err := Open(goKey, aad, sealedByRust)
	if err != nil {
		t.Fatalf("Open of Rust envelope failed: %v", err)
	}
	if !bytes.Equal(openedByGo, plaintext) {
		t.Fatalf("openedByGo=%q want=%q", openedByGo, plaintext)
	}

	// Tampered byte or wrong AAD must fail with ErrCryptoAuthFailed.
	sealedByRust[len(sealedByRust)-1] ^= 0x01
	if _, err := Open(goKey, aad, sealedByRust); !errors.Is(err, ErrCryptoAuthFailed) {
		t.Fatalf("expected ErrCryptoAuthFailed on tampered tag, got %v", err)
	}
}

func TestDeviceIDMatchesRustRendezvousIdentity(t *testing.T) {
	for i := 0; i < 5; i++ {
		id, err := GenerateDeviceKeyIdentity()
		if err != nil {
			t.Fatal(err)
		}
		req, _ := json.Marshal(struct {
			Op     string `json:"op"`
			Public string `json:"public"`
		}{
			Op:     "identity",
			Public: hex.EncodeToString(id.PublicKey[:]),
		})
		out, err := RendezvousTransform(req)
		if err != nil {
			t.Fatalf("RendezvousTransform(identity): %v", err)
		}
		var resp struct {
			ID string `json:"id"`
		}
		if err := json.Unmarshal(out, &resp); err != nil {
			t.Fatal(err)
		}
		if id.RawDigits != resp.ID {
			t.Fatalf("Go DeriveDeviceIDDigits=%q != Rust=%q", id.RawDigits, resp.ID)
		}
		norm, ok := NormalizeDeviceID(id.DeviceID)
		if !ok || norm != id.DeviceID || len(id.DeviceID) != 15 {
			t.Fatalf("unexpected formatted DeviceID: %q", id.DeviceID)
		}
		id.Clear()
	}
}

func TestNostrRendezvousSignAndVerify(t *testing.T) {
	var sec [32]byte
	for i := range sec {
		sec[i] = byte(i + 1)
	}
	topic := strings.Repeat("ab", 32)
	eventJSON, err := SignNostrRendezvousEvent(sec, topic, "hello-nostr-envelope", 1_700_000_000, 1_700_000_090)
	if err != nil {
		t.Fatalf("SignNostrRendezvousEvent: %v", err)
	}
	content, err := VerifyNostrRendezvousEvent(eventJSON, topic, 1_700_000_005)
	if err != nil {
		t.Fatalf("VerifyNostrRendezvousEvent: %v", err)
	}
	if content != "hello-nostr-envelope" {
		t.Fatalf("content=%q", content)
	}
	// Expired event must be rejected.
	if _, err := VerifyNostrRendezvousEvent(eventJSON, topic, 1_700_000_200); err == nil {
		t.Fatal("expired Nostr event accepted")
	}
}

func TestEd25519AndTLSCertificatePersistence(t *testing.T) {
	sec, pub, err := GenerateSigningKey()
	if err != nil {
		t.Fatal(err)
	}
	sig, err := Sign(sec, []byte("LA-ID1 discovery payload"))
	if err != nil {
		t.Fatal(err)
	}
	if !VerifySignature(pub, []byte("LA-ID1 discovery payload"), sig) {
		t.Fatal("Ed25519 signature verification failed")
	}
	if VerifySignature(pub, []byte("LA-ID1 tampered"), sig) {
		t.Fatal("tampered Ed25519 message verified")
	}

	dir := t.TempDir()
	_, hash1, err := EnsureTLSCertificate(dir)
	if err != nil {
		t.Fatalf("EnsureTLSCertificate create: %v", err)
	}
	cert2, hash2, err := EnsureTLSCertificate(dir)
	if err != nil {
		t.Fatalf("EnsureTLSCertificate reload: %v", err)
	}
	if hash1 != hash2 {
		t.Fatal("reloaded TLS certificate hash changed unexpectedly")
	}
	cb, err := CertificateChannelBinding(cert2)
	if err != nil || cb != hash1 {
		t.Fatal("CertificateChannelBinding mismatch")
	}
}
