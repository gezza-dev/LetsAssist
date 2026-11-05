//go:build !windows && !darwin && !linux

package letsassistproxy

import "fmt"

func loadPassword(encoded string) (string, error) {
	if encoded == "" {
		return "", nil
	}
	return "", fmt.Errorf("protected proxy passwords are not supported on this platform yet")
}
