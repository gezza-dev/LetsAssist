//go:build !windows

package session

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"

	"golang.org/x/sys/unix"
)

var forbiddenUnixPrefixes = []string{
	"/proc",
	"/sys",
	"/dev",
}

func hasForbiddenUnixPrefix(cleanPath string) bool {
	for _, pfx := range forbiddenUnixPrefixes {
		if cleanPath == pfx || strings.HasPrefix(cleanPath, pfx+"/") {
			return true
		}
	}
	return false
}

func platformValidEntryName(name string) bool {
	if name == "" || name == "." || name == ".." || len(name) > 255 {
		return false
	}
	for i := 0; i < len(name); i++ {
		ch := name[i]
		if ch < 32 || ch == '/' || ch == '\\' || ch == ':' || ch == 0 {
			return false
		}
	}
	return true
}

func platformFilePathAllowed(p string) bool {
	if p == "" || len(p) > maxFilePathBytes || !strings.HasPrefix(p, "/") {
		return false
	}
	for i := 0; i < len(p); i++ {
		if p[i] < 32 {
			return false
		}
	}
	// Reject raw "." or ".." path segments before cleaning.
	parts := strings.Split(p, "/")
	for _, seg := range parts[1:] {
		if seg == "." || seg == ".." {
			return false
		}
	}
	clean := filepath.Clean(p)
	if hasForbiddenUnixPrefix(clean) {
		return false
	}
	// Walk every existing component from "/" downward: reject symlinks, FIFOs,
	// sockets, devices, and non-local/network/FUSE filesystems.
	cur := "/"
	if fi, err := os.Lstat(cur); err != nil || !fi.IsDir() || !platformLocalFilesystemPath(cur) {
		return false
	}
	if clean == "/" {
		return true
	}
	segs := strings.Split(strings.TrimPrefix(clean, "/"), "/")
	for i, seg := range segs {
		if seg == "" {
			continue
		}
		isLast := i == len(segs)-1
		cur = filepath.Join(cur, seg)
		fi, err := os.Lstat(cur)
		if err != nil {
			if errors.Is(err, os.ErrNotExist) && isLast {
				// Missing final leaf is allowed for save targets when ancestors are valid local dirs.
				return true
			}
			return false
		}
		mode := fi.Mode()
		if !mode.IsDir() && !mode.IsRegular() {
			return false
		}
		if !isLast && !mode.IsDir() {
			return false
		}
		if !platformLocalFilesystemPath(cur) {
			return false
		}
	}
	return true
}

func platformListRootItems() []FileListItem {
	var items []FileListItem
	if home, err := os.UserHomeDir(); err == nil && home != "" && platformFilePathAllowed(home) {
		items = append(items, FileListItem{
			Name:    home,
			Display: "Home",
			Dir:     true,
			Home:    true,
		})
	}
	items = append(items, FileListItem{
		Name:    "/",
		Display: "/",
		Dir:     true,
		Drive:   true,
	})
	if runtime.GOOS == "darwin" {
		if entries, err := os.ReadDir("/Volumes"); err == nil {
			for _, ent := range entries {
				if (ent.Type() & os.ModeSymlink) != 0 {
					continue
				}
				full := filepath.Join("/Volumes", ent.Name())
				if ent.IsDir() && platformFilePathAllowed(full) {
					items = append(items, FileListItem{
						Name:    full,
						Display: ent.Name(),
						Dir:     true,
						Drive:   true,
					})
				}
			}
		}
	}
	return items
}

func platformOpenRegularNoFollow(path string) (*os.File, int64, error) {
	if !platformFilePathAllowed(path) {
		return nil, 0, errors.New("file path is not allowed")
	}
	fd, err := unix.Open(path, unix.O_RDONLY|unix.O_NOFOLLOW|unix.O_CLOEXEC|unix.O_NONBLOCK, 0)
	if err != nil {
		return nil, 0, err
	}
	var st unix.Stat_t
	if err := unix.Fstat(fd, &st); err != nil {
		_ = unix.Close(fd)
		return nil, 0, err
	}
	if (st.Mode & unix.S_IFMT) != unix.S_IFREG {
		_ = unix.Close(fd)
		return nil, 0, errors.New("path is not a regular file")
	}
	if !platformLocalFilesystemFD(fd) {
		_ = unix.Close(fd)
		return nil, 0, errors.New("file is not on a local filesystem")
	}
	if st.Size < 0 || st.Size > MaxTransferFileSize {
		_ = unix.Close(fd)
		return nil, 0, errors.New("file size exceeds maximum limit")
	}
	return os.NewFile(uintptr(fd), path), st.Size, nil
}

func verifyRealDir(dir string) (unix.Stat_t, error) {
	var st unix.Stat_t
	if !platformFilePathAllowed(dir) {
		return st, errors.New("directory path is not allowed")
	}
	if err := unix.Lstat(dir, &st); err != nil {
		return st, err
	}
	if (st.Mode & unix.S_IFMT) != unix.S_IFDIR {
		return st, errors.New("target is not a real directory")
	}
	return st, nil
}

func platformCreateExclusiveTemp(destDir string) (*os.File, string, error) {
	if _, err := verifyRealDir(destDir); err != nil {
		return nil, "", err
	}
	for attempt := 0; attempt < 32; attempt++ {
		var rnd [12]byte
		if _, err := rand.Read(rnd[:]); err != nil {
			return nil, "", err
		}
		tmpName := ".letsassist-" + hex.EncodeToString(rnd[:]) + tempPartSuffix
		tmpPath := filepath.Join(destDir, tmpName)
		fd, err := unix.Open(tmpPath, unix.O_RDWR|unix.O_CREAT|unix.O_EXCL|unix.O_NOFOLLOW|unix.O_CLOEXEC, 0o600)
		if err != nil {
			if errors.Is(err, syscall.EEXIST) {
				continue
			}
			return nil, "", err
		}
		return os.NewFile(uintptr(fd), tmpPath), tmpPath, nil
	}
	return nil, "", errors.New("unable to allocate temporary transfer file")
}

func splitNameCollision(desiredName string) (stem, ext string) {
	ext = filepath.Ext(desiredName)
	if ext != "" && ext != desiredName {
		return strings.TrimSuffix(desiredName, ext), ext
	}
	return desiredName, ""
}

func platformAtomicClaimFinalPath(tempPath, destDir, desiredName string) (string, error) {
	if !platformValidEntryName(desiredName) || strings.HasSuffix(desiredName, tempPartSuffix) {
		return "", errors.New("invalid destination file name")
	}
	if _, err := verifyRealDir(destDir); err != nil {
		return "", err
	}
	stem, ext := splitNameCollision(desiredName)
	for idx := 0; idx < 10000; idx++ {
		candidateName := desiredName
		if idx > 0 {
			candidateName = fmt.Sprintf("%s (%d)%s", stem, idx, ext)
		}
		if !platformValidEntryName(candidateName) {
			return "", errors.New("collision-resolved name exceeds limits")
		}
		candidatePath := filepath.Join(destDir, candidateName)
		err := os.Link(tempPath, candidatePath)
		if err == nil {
			_ = os.Remove(tempPath)
			return candidateName, nil
		}
		if errors.Is(err, os.ErrExist) || errors.Is(err, syscall.EEXIST) {
			continue
		}
		// FAT32/exFAT removable volumes (e.g., /Volumes/*) do not support hard links.
		if errors.Is(err, syscall.ENOTSUP) || errors.Is(err, syscall.EOPNOTSUPP) || errors.Is(err, syscall.EPERM) || errors.Is(err, syscall.EXDEV) {
			if _, statErr := os.Lstat(candidatePath); statErr == nil {
				continue
			} else if !os.IsNotExist(statErr) {
				return "", statErr
			}
			if rerr := os.Rename(tempPath, candidatePath); rerr == nil {
				return candidateName, nil
			} else {
				return "", rerr
			}
		}
		return "", err
	}
	return "", errors.New("too many colliding file names in destination directory")
}

func isProtectedRootOrHome(cleanPath string) bool {
	eq := func(a, b string) bool {
		if runtime.GOOS == "darwin" {
			return strings.EqualFold(a, b)
		}
		return a == b
	}
	if eq(cleanPath, "/") || eq(cleanPath, "/Volumes") || eq(cleanPath, "/Users") || eq(cleanPath, "/home") {
		return true
	}
	if home, err := os.UserHomeDir(); err == nil && home != "" && eq(filepath.Clean(home), cleanPath) {
		return true
	}
	return false
}

func deleteRecursiveSameDevice(path string, expectedDev uint64) error {
	var st unix.Stat_t
	if err := unix.Lstat(path, &st); err != nil {
		return err
	}
	if uint64(st.Dev) != expectedDev {
		return errors.New("refusing cross-device mount deletion")
	}
	modeType := st.Mode & unix.S_IFMT
	if modeType == unix.S_IFLNK {
		return errors.New("refusing to delete symbolic link")
	}
	if modeType != unix.S_IFDIR {
		return unix.Unlink(path)
	}
	fd, err := unix.Open(path, unix.O_RDONLY|unix.O_DIRECTORY|unix.O_NOFOLLOW|unix.O_CLOEXEC, 0)
	if err != nil {
		return err
	}
	dirFile := os.NewFile(uintptr(fd), path)
	names, readErr := dirFile.Readdirnames(-1)
	_ = dirFile.Close()
	if readErr != nil {
		return readErr
	}
	for _, child := range names {
		if child == "." || child == ".." {
			continue
		}
		if err := deleteRecursiveSameDevice(filepath.Join(path, child), expectedDev); err != nil {
			return err
		}
	}
	return unix.Rmdir(path)
}

func platformSafeDeleteEntry(parentDir, baseName string) error {
	if !platformValidEntryName(baseName) {
		return errors.New("invalid entry name")
	}
	parentSt, err := verifyRealDir(parentDir)
	if err != nil {
		return err
	}
	target := filepath.Clean(filepath.Join(parentDir, baseName))
	if isProtectedRootOrHome(target) || hasForbiddenUnixPrefix(target) {
		return errors.New("refusing to delete protected directory")
	}
	return deleteRecursiveSameDevice(target, uint64(parentSt.Dev))
}

func platformSafeMkdir(parentDir, folderName string) error {
	if !platformValidEntryName(folderName) || strings.HasSuffix(folderName, tempPartSuffix) {
		return errors.New("invalid folder name")
	}
	if _, err := verifyRealDir(parentDir); err != nil {
		return err
	}
	target := filepath.Join(parentDir, folderName)
	return os.Mkdir(target, 0o755)
}
