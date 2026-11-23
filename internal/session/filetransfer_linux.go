//go:build linux

package session

import (
	"os"
	"strings"

	"golang.org/x/sys/unix"
)

// isLinuxLocalFSMagic matches LinuxFileTransferPaths.pas public Linux magic.h ABI.
func isLinuxLocalFSMagic(fsType uint64) bool {
	switch fsType {
	case 0xEF53, // EXT2/3/4
		0x9123683E, // BTRFS
		0x58465342, // XFS
		0x2FC12FC1, // ZFS
		0x4D44,     // MSDOS / VFAT
		0x2011BAB0, // EXFAT
		0x5346544E, // NTFS
		0x01021994, // TMPFS
		0x858458F6, // RAMFS
		0x794C7630, // OVERLAYFS
		0x9660,     // ISOFS
		0x15013346, // UDF
		0xF15F,     // ECRYPTFS
		0x73717368, // SQUASHFS
		0xF2F52010: // F2FS
		return true
	default:
		return false
	}
}

func platformLocalFilesystemPath(path string) bool {
	var st unix.Statfs_t
	if err := unix.Statfs(path, &st); err != nil {
		return false
	}
	return isLinuxLocalFSMagic(uint64(st.Type))
}

func platformLocalFilesystemFD(fd int) bool {
	var st unix.Statfs_t
	if err := unix.Fstatfs(fd, &st); err != nil {
		return false
	}
	return isLinuxLocalFSMagic(uint64(st.Type))
}

func platformIsHidden(_ string, baseName string, _ os.FileInfo) bool {
	return strings.HasPrefix(baseName, ".")
}
