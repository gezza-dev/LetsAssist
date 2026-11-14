//go:build !windows && !darwin && !linux

package proxy

import "fmt"

func ProtectPassword(password string) (string, error) {
	if password == "" {
		return "", nil
	}
	return "", fmt.Errorf("protected proxy passwords are not supported on this platform yet")
}

func loadPassword(encoded string) (string, error) {
	if encoded == "" {
		return "", nil
	}
	return "", fmt.Errorf("protected proxy passwords are not supported on this platform yet")
}

func UnprotectPassword(encoded string) (string, error) {
	return loadPassword(encoded)
}

func AuthorizeForURL(string) error {
	return nil
}
