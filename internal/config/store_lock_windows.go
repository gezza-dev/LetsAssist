//go:build !darwin && !linux

package config

import (
	"fmt"
	"os"
)

type fileLock struct{}

func acquireStoreLock(dir string) (*fileLock, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, fmt.Errorf("create settings dir: %w", err)
	}
	return &fileLock{}, nil
}

func (l *fileLock) release() {}
