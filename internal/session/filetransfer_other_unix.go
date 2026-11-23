//go:build !windows && !darwin && !linux

package session

import (
	"os"
	"strings"
)

func platformLocalFilesystemPath(string) bool { return true }
func platformLocalFilesystemFD(int) bool      { return true }
func platformIsHidden(_ string, baseName string, _ os.FileInfo) bool {
	return strings.HasPrefix(baseName, ".")
}
