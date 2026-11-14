//go:build !windows && !darwin && !linux

package proxy

import (
	"context"
	"fmt"
)

func SystemProxyURL() (string, error) {
	return "", fmt.Errorf("system proxy discovery is not available on this platform yet")
}

func resolvePAC(context.Context, string, string) (string, error) {
	return "", fmt.Errorf("system PAC resolution is not available on this platform yet")
}

func ResolveSystemProxy(string) (string, error) {
	return "", fmt.Errorf("system proxy discovery is not available on this platform yet")
}

func NewURLAdapter(string) (*LocalAdapter, error) {
	return nil, fmt.Errorf("URL proxy adapter is not available on this platform yet")
}
