//go:build !windows && !darwin && !linux

package letsassistproxy

import (
	"context"
	"fmt"
)

func resolvePAC(context.Context, string, string) (string, error) {
	return "", fmt.Errorf("system PAC resolution is not available on this platform yet")
}
