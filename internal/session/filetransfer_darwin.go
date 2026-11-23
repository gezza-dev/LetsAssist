//go:build darwin

package session

import (
	"os"
	"strings"
	"syscall"

	"golang.org/x/sys/unix"
)

const darwinUFHidden uint32 = 0x8000 // UF_HIDDEN from <sys/stat.h>

func platformLocalFilesystemPath(path string) bool {
	var st unix.Statfs_t
	if err := unix.Statfs(path, &st); err != nil {
		return false
	}
	return st.Flags&unix.MNT_LOCAL != 0
}

func platformLocalFilesystemFD(fd int) bool {
	var st unix.Statfs_t
	if err := unix.Fstatfs(fd, &st); err != nil {
		return false
	}
	return st.Flags&unix.MNT_LOCAL != 0
}

func platformIsHidden(_ string, baseName string, info os.FileInfo) bool {
	if strings.HasPrefix(baseName, ".") {
		return true
	}
	if info != nil {
		if st, ok := info.Sys().(*syscall.Stat_t); ok && st.Flags&darwinUFHidden != 0 {
			return true
		}
	}
	return false
}
