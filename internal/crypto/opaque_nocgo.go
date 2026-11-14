//go:build !cgo

package crypto

import (
	"encoding/json"
	"errors"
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
	errCgoDisabled          = errors.New("crypto: CGO_ENABLED=1 required for native OPAQUE staticlib")
)

func CheckABI() error { return errCgoDisabled }

type OpaqueServer struct{}

func NewOpaqueServer(string, string) (*OpaqueServer, error) { return nil, errCgoDisabled }
func (s *OpaqueServer) Close()                              {}

type OpaqueServerLogin struct{}

func (s *OpaqueServer) StartLogin([]byte, []byte) (*OpaqueServerLogin, []byte, error) {
	return nil, nil, errCgoDisabled
}
func (l *OpaqueServerLogin) Finish([]byte) ([OpaqueSessionKeyLen]byte, error) {
	return [OpaqueSessionKeyLen]byte{}, errCgoDisabled
}
func (l *OpaqueServerLogin) Close() {}

type OpaqueClientLogin struct{}

func StartOpaqueClientLogin(string, string, []byte) (*OpaqueClientLogin, []byte, error) {
	return nil, nil, errCgoDisabled
}
func (c *OpaqueClientLogin) Finish([]byte) ([]byte, [OpaqueSessionKeyLen]byte, error) {
	return nil, [OpaqueSessionKeyLen]byte{}, errCgoDisabled
}
func (c *OpaqueClientLogin) Close() {}

func RendezvousTransform([]byte) ([]byte, error) { return nil, errCgoDisabled }

func SignNostrRendezvousEvent([32]byte, string, string, uint64, uint64) (json.RawMessage, error) {
	return nil, errCgoDisabled
}

func VerifyNostrRendezvousEvent(json.RawMessage, string, uint64) (string, error) {
	return "", errCgoDisabled
}

func nativeDeriveKey([]byte, string) ([]byte, error)     { return nil, errCgoDisabled }
func nativeSeal([32]byte, []byte, []byte) ([]byte, error) { return nil, errCgoDisabled }
func nativeOpen([32]byte, []byte, []byte) ([]byte, error) { return nil, errCgoDisabled }
