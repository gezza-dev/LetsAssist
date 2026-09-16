package letsassistproxy

import (
	"encoding/base64"
	"fmt"
	"golang.org/x/sys/windows"
	"runtime"
	"unsafe"
)

// The environment contains a DPAPI blob, never the plaintext password.
// Format/entropy match WindowsProtectedSecret used by the Pascal settings store.
func loadPassword(encoded string) (string, error) {
	if encoded == "" {
		return "", nil
	}
	failure := fmt.Errorf("the saved proxy password could not be read; enter it again and save")
	b, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil || len(b) <= 4 || string(b[:4]) != "LAP\x01" {
		return "", failure
	}
	entropy := []byte("letsassist-device-signing-key-v1")
	in := windows.DataBlob{Size: uint32(len(b) - 4), Data: &b[4]}
	ent := windows.DataBlob{Size: uint32(len(entropy)), Data: &entropy[0]}
	var out windows.DataBlob
	err = windows.CryptUnprotectData(&in, nil, &ent, 0, nil, 1, &out)
	runtime.KeepAlive(b)
	runtime.KeepAlive(entropy)
	if err != nil {
		return "", failure
	}
	defer windows.LocalFree(windows.Handle(uintptr(unsafe.Pointer(out.Data))))
	data := unsafe.Slice(out.Data, int(out.Size))
	password := string(data)
	for i := range data {
		data[i] = 0
	}
	return password, nil
}
