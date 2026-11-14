package proxy

import (
	"context"
	"encoding/base64"
	"fmt"
	"runtime"
	"strings"
	"unsafe"

	"golang.org/x/sys/windows"
)

const dpapiMarker = "LAP\x01"

var dpapiEntropy = []byte("letsassist-device-signing-key-v1")

// ProtectPassword wraps the proxy password using Windows DPAPI with the exact
// marker ("LAP\x01") and entropy ("letsassist-device-signing-key-v1") used by
// WindowsProtectedSecret.pas for 100% backward compatibility.
func ProtectPassword(password string) (string, error) {
	if password == "" {
		return "", nil
	}
	if len(password) > 4096 {
		return "", fmt.Errorf("proxy password exceeds size limit")
	}
	plain := []byte(password)
	defer clear(plain)
	entropy := append([]byte(nil), dpapiEntropy...)
	in := windows.DataBlob{Size: uint32(len(plain)), Data: &plain[0]}
	ent := windows.DataBlob{Size: uint32(len(entropy)), Data: &entropy[0]}
	desc, _ := windows.UTF16PtrFromString("LetsAssist device signing key")
	var out windows.DataBlob
	err := windows.CryptProtectData(&in, desc, &ent, 0, nil, windows.CRYPTPROTECT_UI_FORBIDDEN, &out)
	runtime.KeepAlive(plain)
	runtime.KeepAlive(entropy)
	if err != nil {
		return "", fmt.Errorf("could not protect the proxy password")
	}
	defer func() {
		if out.Data != nil {
			data := unsafe.Slice(out.Data, int(out.Size))
			clear(data)
			_, _ = windows.LocalFree(windows.Handle(uintptr(unsafe.Pointer(out.Data))))
		}
	}()
	wrapped := unsafe.Slice(out.Data, int(out.Size))
	envelope := make([]byte, len(dpapiMarker)+len(wrapped))
	copy(envelope, dpapiMarker)
	copy(envelope[len(dpapiMarker):], wrapped)
	return base64.StdEncoding.EncodeToString(envelope), nil
}

// Format/entropy match WindowsProtectedSecret used by the Pascal settings store.
func loadPassword(encoded string) (string, error) {
	if encoded == "" {
		return "", nil
	}
	failure := fmt.Errorf("the saved proxy password could not be read; enter it again and save")
	b, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil || len(b) <= len(dpapiMarker) || string(b[:len(dpapiMarker)]) != dpapiMarker {
		return "", failure
	}
	entropy := append([]byte(nil), dpapiEntropy...)
	in := windows.DataBlob{Size: uint32(len(b) - len(dpapiMarker)), Data: &b[len(dpapiMarker)]}
	ent := windows.DataBlob{Size: uint32(len(entropy)), Data: &entropy[0]}
	var out windows.DataBlob
	err = windows.CryptUnprotectData(&in, nil, &ent, 0, nil, windows.CRYPTPROTECT_UI_FORBIDDEN, &out)
	runtime.KeepAlive(b)
	runtime.KeepAlive(entropy)
	if err != nil {
		return "", failure
	}
	defer func() {
		if out.Data != nil {
			_, _ = windows.LocalFree(windows.Handle(uintptr(unsafe.Pointer(out.Data))))
		}
	}()
	data := unsafe.Slice(out.Data, int(out.Size))
	password := string(data)
	clear(data)
	return password, nil
}

func UnprotectPassword(encoded string) (string, error) {
	return loadPassword(encoded)
}

func AuthorizeForURL(target string) error {
	cfg := currentConfig()
	p, err := cfg.resolve(context.Background(), target)
	if err != nil {
		return err
	}
	if p == nil || cfg.User == "" || cfg.PasswordProtected == "" || (cfg.CredentialScope != "" && !strings.EqualFold(p.String(), cfg.CredentialScope)) {
		return nil
	}
	_, err = loadPassword(cfg.PasswordProtected)
	return err
}
