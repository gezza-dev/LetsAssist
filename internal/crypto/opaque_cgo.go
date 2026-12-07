// Package crypto implements LetsAssist's cryptographic primitives with 100% wire
// compatibility with LetsAssist 1.0.0: RFC 9807 OPAQUE (Ristretto255 + Argon2) and
// Nostr NIP-01 secp256k1 Schnorr rendezvous transforms via static libletsassist_crypto,
// plus pure-Go Ed25519, SHA-256 subkey derivation, XChaCha20-Poly1305 envelopes,
// 12-digit Device IDs, temporary passwords, and self-signed TLS identities.
package crypto

/*
#cgo darwin LDFLAGS: ${SRCDIR}/../../native/crypto/target/release/libletsassist_crypto.a
#cgo linux LDFLAGS: ${SRCDIR}/../../native/crypto/target/release/libletsassist_crypto.a -ldl -lm -lpthread
#cgo windows LDFLAGS: ${SRCDIR}/../../native/crypto/target/release/libletsassist_crypto.a -lws2_32 -luserenv -lbcrypt -lntdll -lsynchronization

#include <stddef.h>
#include <stdint.h>

#define LA_CRYPTO_ABI_VERSION 4u
#define LA_CRYPTO_SESSION_KEY_SIZE 64u

enum la_crypto_status {
    LA_CRYPTO_OK = 0,
    LA_CRYPTO_INVALID_ARGUMENT = 1,
    LA_CRYPTO_INVALID_MESSAGE = 2,
    LA_CRYPTO_AUTH_FAILED = 3,
    LA_CRYPTO_INVALID_STATE = 4,
    LA_CRYPTO_ERROR = 5,
    LA_CRYPTO_PANIC = 6
};

struct la_crypto_buffer {
    uint8_t *data;
    size_t length;
};

extern uint32_t la_crypto_abi_version(void);
extern int32_t la_opaque_server_create(
    const uint8_t *password, size_t password_length,
    const uint8_t *server_identity, size_t server_identity_length,
    void **server_context);
extern void la_opaque_server_free(void *server_context);

extern int32_t la_opaque_client_login_start(
    const uint8_t *password, size_t password_length,
    const uint8_t *server_identity, size_t server_identity_length,
    const uint8_t *session_context, size_t session_context_length,
    void **client_login_context,
    struct la_crypto_buffer *credential_request);
extern void la_opaque_client_login_free(void *client_login_context);

extern int32_t la_opaque_server_login_start(
    void *server_context,
    const uint8_t *credential_request, size_t credential_request_length,
    const uint8_t *session_context, size_t session_context_length,
    void **server_login_context,
    struct la_crypto_buffer *credential_response);
extern void la_opaque_server_login_free(void *server_login_context);

extern int32_t la_opaque_client_login_finish(
    void *client_login_context,
    const uint8_t *credential_response, size_t credential_response_length,
    struct la_crypto_buffer *credential_finalization,
    struct la_crypto_buffer *session_key);

extern int32_t la_opaque_server_login_finish(
    void *server_login_context,
    const uint8_t *credential_finalization, size_t credential_finalization_length,
    struct la_crypto_buffer *session_key);

extern int32_t la_derive_key(
    const uint8_t *material, size_t material_length,
    const uint8_t *label, size_t label_length,
    struct la_crypto_buffer *output);

extern int32_t la_seal(
    const uint8_t *key, size_t key_length,
    const uint8_t *associated, size_t associated_length,
    const uint8_t *plaintext, size_t plaintext_length,
    struct la_crypto_buffer *output);

extern int32_t la_open(
    const uint8_t *key, size_t key_length,
    const uint8_t *associated, size_t associated_length,
    const uint8_t *sealed, size_t sealed_length,
    struct la_crypto_buffer *output);

extern int32_t la_rendezvous_transform(
    const uint8_t *input, size_t length,
    struct la_crypto_buffer *output);

extern void la_crypto_buffer_free(struct la_crypto_buffer *buffer);
*/
import "C"

import (
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"runtime"
	"sync"
	"unsafe"
)

const (
	ExpectedABIVersion  = 4
	OpaqueSessionKeyLen = 64
	OpaqueServerID      = "LetsAssist OPAQUE receiver v1"
)

var (
	ErrCryptoInvalidArg     = errors.New("crypto: invalid argument")
	ErrCryptoInvalidMessage = errors.New("crypto: invalid wire message")
	ErrCryptoAuthFailed     = errors.New("crypto: authentication failed")
	ErrCryptoInvalidState   = errors.New("crypto: invalid handle state")
	ErrCryptoInternal       = errors.New("crypto: internal error")
	ErrCryptoABIMismatch    = errors.New("crypto: native ABI version mismatch")
)

var abiOnce sync.Once
var abiErr error

// CheckABI verifies that the linked Rust static library exports ABI version 4.
func CheckABI() error {
	abiOnce.Do(func() {
		got := uint32(C.la_crypto_abi_version())
		if got != ExpectedABIVersion {
			abiErr = fmt.Errorf("%w: got %d, want %d", ErrCryptoABIMismatch, got, ExpectedABIVersion)
		}
	})
	return abiErr
}

func mapStatus(code C.int32_t) error {
	switch code {
	case C.LA_CRYPTO_OK:
		return nil
	case C.LA_CRYPTO_INVALID_ARGUMENT:
		return ErrCryptoInvalidArg
	case C.LA_CRYPTO_INVALID_MESSAGE:
		return ErrCryptoInvalidMessage
	case C.LA_CRYPTO_AUTH_FAILED:
		return ErrCryptoAuthFailed
	case C.LA_CRYPTO_INVALID_STATE:
		return ErrCryptoInvalidState
	default:
		return ErrCryptoInternal
	}
}

func cBytesPtr(b []byte) (*C.uint8_t, C.size_t) {
	if len(b) == 0 {
		return nil, 0
	}
	return (*C.uint8_t)(unsafe.Pointer(&b[0])), C.size_t(len(b))
}

func takeBuffer(buf *C.struct_la_crypto_buffer) []byte {
	defer C.la_crypto_buffer_free(buf)
	if buf.data == nil || buf.length == 0 {
		return nil
	}
	out := C.GoBytes(unsafe.Pointer(buf.data), C.int(buf.length))
	return out
}

func takeSecretSessionKey(buf *C.struct_la_crypto_buffer) ([OpaqueSessionKeyLen]byte, error) {
	var key [OpaqueSessionKeyLen]byte
	raw := takeBuffer(buf)
	defer clear(raw)
	if len(raw) != OpaqueSessionKeyLen {
		return key, ErrCryptoInternal
	}
	copy(key[:], raw)
	return key, nil
}

// OpaqueServer holds a registered OPAQUE server state for a temporary password.
type OpaqueServer struct {
	mu  sync.Mutex
	ptr unsafe.Pointer
}

// NewOpaqueServer creates an OPAQUE server state bound to password and serverIdentity.
// If serverIdentity is empty, OpaqueServerID ("LetsAssist OPAQUE receiver v1") is used.
func NewOpaqueServer(password string, serverIdentity string) (*OpaqueServer, error) {
	if err := CheckABI(); err != nil {
		return nil, err
	}
	if serverIdentity == "" {
		serverIdentity = OpaqueServerID
	}
	pwBytes := []byte(password)
	defer clear(pwBytes)
	idBytes := []byte(serverIdentity)

	pwPtr, pwLen := cBytesPtr(pwBytes)
	idPtr, idLen := cBytesPtr(idBytes)

	var raw unsafe.Pointer
	status := C.la_opaque_server_create(pwPtr, pwLen, idPtr, idLen, &raw)
	runtime.KeepAlive(pwBytes)
	runtime.KeepAlive(idBytes)
	if err := mapStatus(status); err != nil {
		return nil, err
	}
	s := &OpaqueServer{ptr: raw}
	runtime.SetFinalizer(s, (*OpaqueServer).Close)
	return s, nil
}

// Close zeroes and releases the native OPAQUE server context.
func (s *OpaqueServer) Close() {
	if s == nil {
		return
	}
	s.mu.Lock()
	ptr := s.ptr
	s.ptr = nil
	s.mu.Unlock()
	if ptr != nil {
		C.la_opaque_server_free(ptr)
		runtime.SetFinalizer(s, nil)
	}
}

// OpaqueServerLogin holds a single-use in-flight OPAQUE server login state.
type OpaqueServerLogin struct {
	mu  sync.Mutex
	ptr unsafe.Pointer
}

// StartLogin processes a client CredentialRequest (KE1) bound to sessionContext
// and returns a single-use OpaqueServerLogin plus CredentialResponse (KE2).
func (s *OpaqueServer) StartLogin(credentialRequest []byte, sessionContext []byte) (*OpaqueServerLogin, []byte, error) {
	if s == nil {
		return nil, nil, ErrCryptoInvalidState
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.ptr == nil {
		return nil, nil, ErrCryptoInvalidState
	}

	reqPtr, reqLen := cBytesPtr(credentialRequest)
	ctxPtr, ctxLen := cBytesPtr(sessionContext)
	var loginPtr unsafe.Pointer
	var respBuf C.struct_la_crypto_buffer

	status := C.la_opaque_server_login_start(s.ptr, reqPtr, reqLen, ctxPtr, ctxLen, &loginPtr, &respBuf)
	runtime.KeepAlive(credentialRequest)
	runtime.KeepAlive(sessionContext)
	if err := mapStatus(status); err != nil {
		C.la_crypto_buffer_free(&respBuf)
		return nil, nil, err
	}

	resp := takeBuffer(&respBuf)
	login := &OpaqueServerLogin{ptr: loginPtr}
	runtime.SetFinalizer(login, (*OpaqueServerLogin).Close)
	return login, resp, nil
}

// Finish verifies the client's CredentialFinalization (KE3), derives the 64-byte
// OPAQUE session key, and releases the single-use login handle.
func (l *OpaqueServerLogin) Finish(credentialFinalization []byte) ([OpaqueSessionKeyLen]byte, error) {
	var zero [OpaqueSessionKeyLen]byte
	if l == nil {
		return zero, ErrCryptoInvalidState
	}
	l.mu.Lock()
	ptr := l.ptr
	l.ptr = nil
	l.mu.Unlock()
	if ptr == nil {
		return zero, ErrCryptoInvalidState
	}
	defer func() {
		C.la_opaque_server_login_free(ptr)
		runtime.SetFinalizer(l, nil)
	}()

	finPtr, finLen := cBytesPtr(credentialFinalization)
	var keyBuf C.struct_la_crypto_buffer
	status := C.la_opaque_server_login_finish(ptr, finPtr, finLen, &keyBuf)
	runtime.KeepAlive(credentialFinalization)
	if err := mapStatus(status); err != nil {
		C.la_crypto_buffer_free(&keyBuf)
		return zero, err
	}
	return takeSecretSessionKey(&keyBuf)
}

// Close releases an unfinished server login handle.
func (l *OpaqueServerLogin) Close() {
	if l == nil {
		return
	}
	l.mu.Lock()
	ptr := l.ptr
	l.ptr = nil
	l.mu.Unlock()
	if ptr != nil {
		C.la_opaque_server_login_free(ptr)
		runtime.SetFinalizer(l, nil)
	}
}

// OpaqueClientLogin holds a single-use in-flight OPAQUE client login state.
type OpaqueClientLogin struct {
	mu  sync.Mutex
	ptr unsafe.Pointer
}

// StartOpaqueClientLogin begins an OPAQUE client login bound to password,
// serverIdentity (defaults to OpaqueServerID), and sessionContext, returning
// the single-use client state and CredentialRequest (KE1).
func StartOpaqueClientLogin(password string, serverIdentity string, sessionContext []byte) (*OpaqueClientLogin, []byte, error) {
	if err := CheckABI(); err != nil {
		return nil, nil, err
	}
	if serverIdentity == "" {
		serverIdentity = OpaqueServerID
	}
	pwBytes := []byte(password)
	defer clear(pwBytes)
	idBytes := []byte(serverIdentity)

	pwPtr, pwLen := cBytesPtr(pwBytes)
	idPtr, idLen := cBytesPtr(idBytes)
	ctxPtr, ctxLen := cBytesPtr(sessionContext)

	var loginPtr unsafe.Pointer
	var reqBuf C.struct_la_crypto_buffer
	status := C.la_opaque_client_login_start(pwPtr, pwLen, idPtr, idLen, ctxPtr, ctxLen, &loginPtr, &reqBuf)
	runtime.KeepAlive(pwBytes)
	runtime.KeepAlive(idBytes)
	runtime.KeepAlive(sessionContext)
	if err := mapStatus(status); err != nil {
		C.la_crypto_buffer_free(&reqBuf)
		return nil, nil, err
	}

	req := takeBuffer(&reqBuf)
	login := &OpaqueClientLogin{ptr: loginPtr}
	runtime.SetFinalizer(login, (*OpaqueClientLogin).Close)
	return login, req, nil
}

// Finish processes CredentialResponse (KE2), produces CredentialFinalization (KE3)
// and the 64-byte OPAQUE session key, and releases the single-use client handle.
func (c *OpaqueClientLogin) Finish(credentialResponse []byte) ([]byte, [OpaqueSessionKeyLen]byte, error) {
	var zero [OpaqueSessionKeyLen]byte
	if c == nil {
		return nil, zero, ErrCryptoInvalidState
	}
	c.mu.Lock()
	ptr := c.ptr
	c.ptr = nil
	c.mu.Unlock()
	if ptr == nil {
		return nil, zero, ErrCryptoInvalidState
	}
	defer func() {
		C.la_opaque_client_login_free(ptr)
		runtime.SetFinalizer(c, nil)
	}()

	respPtr, respLen := cBytesPtr(credentialResponse)
	var finBuf C.struct_la_crypto_buffer
	var keyBuf C.struct_la_crypto_buffer
	status := C.la_opaque_client_login_finish(ptr, respPtr, respLen, &finBuf, &keyBuf)
	runtime.KeepAlive(credentialResponse)
	if err := mapStatus(status); err != nil {
		C.la_crypto_buffer_free(&finBuf)
		C.la_crypto_buffer_free(&keyBuf)
		return nil, zero, err
	}

	fin := takeBuffer(&finBuf)
	key, err := takeSecretSessionKey(&keyBuf)
	if err != nil {
		clear(fin)
		return nil, zero, err
	}
	return fin, key, nil
}

// Close releases an unfinished client login handle.
func (c *OpaqueClientLogin) Close() {
	if c == nil {
		return
	}
	c.mu.Lock()
	ptr := c.ptr
	c.ptr = nil
	c.mu.Unlock()
	if ptr != nil {
		C.la_opaque_client_login_free(ptr)
		runtime.SetFinalizer(c, nil)
	}
}

// RendezvousTransform invokes Rust's bounded JSON rendezvous engine (Nostr NIP-01
// secp256k1 Schnorr kind 29382 signing/verification, identity derivation, and hash).
func RendezvousTransform(jsonInput []byte) ([]byte, error) {
	if err := CheckABI(); err != nil {
		return nil, err
	}
	inPtr, inLen := cBytesPtr(jsonInput)
	var outBuf C.struct_la_crypto_buffer
	status := C.la_rendezvous_transform(inPtr, inLen, &outBuf)
	runtime.KeepAlive(jsonInput)
	if err := mapStatus(status); err != nil {
		C.la_crypto_buffer_free(&outBuf)
		return nil, err
	}
	return takeBuffer(&outBuf), nil
}

// SignNostrRendezvousEvent signs a kind-29382 ephemeral Nostr rendezvous event
// using a 32-byte secp256k1 secret key, returning the serialized Nostr event JSON.
func SignNostrRendezvousEvent(secret [32]byte, topicHex string, content string, nowUnix uint64, expiresUnix uint64) (json.RawMessage, error) {
	secHex := hex.EncodeToString(secret[:])
	req, err := json.Marshal(struct {
		Op      string `json:"op"`
		Secret  string `json:"secret"`
		Topic   string `json:"topic"`
		Content string `json:"content"`
		Now     uint64 `json:"now"`
		Expires uint64 `json:"expires"`
	}{
		Op:      "sign",
		Secret:  secHex,
		Topic:   topicHex,
		Content: content,
		Now:     nowUnix,
		Expires: expiresUnix,
	})
	if err != nil {
		return nil, err
	}
	defer clear(req)
	out, err := RendezvousTransform(req)
	if err != nil {
		return nil, err
	}
	return json.RawMessage(out), nil
}

// VerifyNostrRendezvousEvent verifies a kind-29382 Nostr event's Schnorr signature,
// topic tag, and expiration window against nowUnix, returning its verified content.
func VerifyNostrRendezvousEvent(eventJSON json.RawMessage, expectedTopicHex string, nowUnix uint64) (string, error) {
	req, err := json.Marshal(struct {
		Op    string          `json:"op"`
		Topic string          `json:"topic"`
		Now   uint64          `json:"now"`
		Event json.RawMessage `json:"event"`
	}{
		Op:    "verify",
		Topic: expectedTopicHex,
		Now:   nowUnix,
		Event: eventJSON,
	})
	if err != nil {
		return "", err
	}
	out, err := RendezvousTransform(req)
	if err != nil {
		return "", err
	}
	var parsed struct {
		Content string `json:"content"`
	}
	if err := json.Unmarshal(out, &parsed); err != nil {
		return "", err
	}
	return parsed.Content, nil
}

// nativeSeal, nativeOpen, and nativeDeriveKey expose the Rust implementations
// for cross-checking byte-level compatibility in unit tests.
func nativeDeriveKey(material []byte, label string) ([]byte, error) {
	mPtr, mLen := cBytesPtr(material)
	lBytes := []byte(label)
	lPtr, lLen := cBytesPtr(lBytes)
	var outBuf C.struct_la_crypto_buffer
	status := C.la_derive_key(mPtr, mLen, lPtr, lLen, &outBuf)
	runtime.KeepAlive(material)
	runtime.KeepAlive(lBytes)
	if err := mapStatus(status); err != nil {
		C.la_crypto_buffer_free(&outBuf)
		return nil, err
	}
	return takeBuffer(&outBuf), nil
}

func nativeSeal(key [32]byte, aad, plaintext []byte) ([]byte, error) {
	kPtr, kLen := cBytesPtr(key[:])
	aPtr, aLen := cBytesPtr(aad)
	pPtr, pLen := cBytesPtr(plaintext)
	var outBuf C.struct_la_crypto_buffer
	status := C.la_seal(kPtr, kLen, aPtr, aLen, pPtr, pLen, &outBuf)
	runtime.KeepAlive(key)
	runtime.KeepAlive(aad)
	runtime.KeepAlive(plaintext)
	if err := mapStatus(status); err != nil {
		C.la_crypto_buffer_free(&outBuf)
		return nil, err
	}
	return takeBuffer(&outBuf), nil
}

func nativeOpen(key [32]byte, aad, sealed []byte) ([]byte, error) {
	kPtr, kLen := cBytesPtr(key[:])
	aPtr, aLen := cBytesPtr(aad)
	sPtr, sLen := cBytesPtr(sealed)
	var outBuf C.struct_la_crypto_buffer
	status := C.la_open(kPtr, kLen, aPtr, aLen, sPtr, sLen, &outBuf)
	runtime.KeepAlive(key)
	runtime.KeepAlive(aad)
	runtime.KeepAlive(sealed)
	if err := mapStatus(status); err != nil {
		C.la_crypto_buffer_free(&outBuf)
		return nil, err
	}
	return takeBuffer(&outBuf), nil
}
