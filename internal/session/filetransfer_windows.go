//go:build windows

package session

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"golang.org/x/sys/windows"
)

func platformLocalFilesystemPath(string) bool { return true }

func isReservedDOSName(name string) bool {
	trimmed := strings.TrimRight(name, " .")
	if trimmed == "" {
		return true
	}
	base := trimmed
	if dot := strings.IndexByte(base, '.'); dot >= 0 {
		base = base[:dot]
	}
	up := strings.ToUpper(strings.TrimSpace(base))
	switch up {
	case "CON", "PRN", "AUX", "NUL",
		"COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
		"LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9":
		return true
	}
	return false
}

func platformValidEntryName(name string) bool {
	if name == "" || name == "." || name == ".." || len(name) > 255 {
		return false
	}
	if strings.HasSuffix(name, " ") || strings.HasSuffix(name, ".") {
		return false
	}
	for i := 0; i < len(name); i++ {
		ch := name[i]
		if ch < 32 {
			return false
		}
		switch ch {
		case '<', '>', ':', '"', '/', '\\', '|', '?', '*':
			return false
		}
	}
	return !isReservedDOSName(name)
}

func isAllowedLocalDrive(driveRoot string) bool {
	ptr, err := windows.UTF16PtrFromString(driveRoot)
	if err != nil {
		return false
	}
	dt := windows.GetDriveType(ptr)
	return dt == windows.DRIVE_FIXED || dt == windows.DRIVE_REMOVABLE || dt == windows.DRIVE_RAMDISK
}

func hasReparseAttribute(path string) (exists bool, isDir bool, reparse bool, err error) {
	ptr, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return false, false, false, err
	}
	attrs, err := windows.GetFileAttributes(ptr)
	if err != nil {
		if errors.Is(err, windows.ERROR_FILE_NOT_FOUND) || errors.Is(err, windows.ERROR_PATH_NOT_FOUND) {
			return false, false, false, nil
		}
		return false, false, false, err
	}
	if attrs == windows.INVALID_FILE_ATTRIBUTES {
		return false, false, false, errors.New("invalid file attributes")
	}
	return true, (attrs & windows.FILE_ATTRIBUTE_DIRECTORY) != 0, (attrs & windows.FILE_ATTRIBUTE_REPARSE_POINT) != 0, nil
}

func platformFilePathAllowed(p string) bool {
	if len(p) < 3 || len(p) > maxFilePathBytes {
		return false
	}
	if strings.HasPrefix(p, `\\`) || strings.HasPrefix(p, `//`) {
		return false
	}
	d := p[0]
	if !((d >= 'A' && d <= 'Z') || (d >= 'a' && d <= 'z')) || p[1] != ':' || (p[2] != '\\' && p[2] != '/') {
		return false
	}
	for i := 0; i < len(p); i++ {
		if p[i] < 32 {
			return false
		}
	}
	driveRoot := strings.ToUpper(string(d)) + `:\`
	if !isAllowedLocalDrive(driveRoot) {
		return false
	}
	rest := strings.ReplaceAll(p[3:], "/", `\`)
	if rest != "" {
		for _, seg := range strings.Split(rest, `\`) {
			if seg == "" {
				continue
			}
			if !platformValidEntryName(seg) {
				return false
			}
		}
	}
	clean := filepath.Clean(driveRoot + rest)
	cur := driveRoot
	if exists, _, reparse, err := hasReparseAttribute(cur); err != nil || !exists || reparse {
		return false
	}
	if clean == driveRoot {
		return true
	}
	tail := strings.TrimPrefix(clean, driveRoot)
	for _, seg := range strings.Split(tail, `\`) {
		if seg == "" {
			continue
		}
		cur = filepath.Join(cur, seg)
		exists, _, reparse, err := hasReparseAttribute(cur)
		if err != nil || reparse {
			return false
		}
		if !exists {
			return true
		}
	}
	return true
}

func platformIsHidden(fullPath string, baseName string, _ os.FileInfo) bool {
	if strings.HasPrefix(baseName, ".") {
		return true
	}
	ptr, err := windows.UTF16PtrFromString(fullPath)
	if err != nil {
		return false
	}
	attrs, err := windows.GetFileAttributes(ptr)
	if err != nil || attrs == windows.INVALID_FILE_ATTRIBUTES {
		return false
	}
	return (attrs & (windows.FILE_ATTRIBUTE_HIDDEN | windows.FILE_ATTRIBUTE_SYSTEM)) != 0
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
	mask, err := windows.GetLogicalDrives()
	if err == nil {
		for bit := 0; bit < 26; bit++ {
			if (mask & (1 << bit)) == 0 {
				continue
			}
			root := string(rune('A'+bit)) + `:\`
			if isAllowedLocalDrive(root) {
				items = append(items, FileListItem{
					Name:    root,
					Display: root,
					Dir:     true,
					Drive:   true,
				})
			}
		}
	}
	return items
}

func platformOpenRegularNoFollow(path string) (*os.File, int64, error) {
	if !platformFilePathAllowed(path) {
		return nil, 0, errors.New("file path is not allowed")
	}
	ptr, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return nil, 0, err
	}
	h, err := windows.CreateFile(
		ptr,
		windows.GENERIC_READ,
		windows.FILE_SHARE_READ,
		nil,
		windows.OPEN_EXISTING,
		windows.FILE_ATTRIBUTE_NORMAL|windows.FILE_FLAG_OPEN_REPARSE_POINT,
		0,
	)
	if err != nil {
		return nil, 0, err
	}
	var info windows.ByHandleFileInformation
	if err := windows.GetFileInformationByHandle(h, &info); err != nil {
		_ = windows.CloseHandle(h)
		return nil, 0, err
	}
	if (info.FileAttributes & (windows.FILE_ATTRIBUTE_DIRECTORY | windows.FILE_ATTRIBUTE_REPARSE_POINT)) != 0 {
		_ = windows.CloseHandle(h)
		return nil, 0, errors.New("path is not a regular file")
	}
	size := int64(uint64(info.FileSizeHigh)<<32 | uint64(info.FileSizeLow))
	if size < 0 || size > MaxTransferFileSize {
		_ = windows.CloseHandle(h)
		return nil, 0, errors.New("file size exceeds maximum limit")
	}
	return os.NewFile(uintptr(h), path), size, nil
}

func verifyRealDirWin(dir string) error {
	if !platformFilePathAllowed(dir) {
		return errors.New("directory path is not allowed")
	}
	exists, isDir, reparse, err := hasReparseAttribute(dir)
	if err != nil {
		return err
	}
	if !exists || !isDir || reparse {
		return errors.New("target is not a real directory")
	}
	return nil
}

func platformCreateExclusiveTemp(destDir string) (*os.File, string, error) {
	if err := verifyRealDirWin(destDir); err != nil {
		return nil, "", err
	}
	for attempt := 0; attempt < 32; attempt++ {
		var rnd [12]byte
		if _, err := rand.Read(rnd[:]); err != nil {
			return nil, "", err
		}
		tmpName := ".letsassist-" + hex.EncodeToString(rnd[:]) + tempPartSuffix
		tmpPath := filepath.Join(destDir, tmpName)
		f, err := os.OpenFile(tmpPath, os.O_RDWR|os.O_CREATE|os.O_EXCL, 0o600)
		if err != nil {
			if errors.Is(err, os.ErrExist) {
				continue
			}
			return nil, "", err
		}
		return f, tmpPath, nil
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
	if err := verifyRealDirWin(destDir); err != nil {
		return "", err
	}
	fromPtr, err := windows.UTF16PtrFromString(tempPath)
	if err != nil {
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
		toPtr, err := windows.UTF16PtrFromString(candidatePath)
		if err != nil {
			return "", err
		}
		// Flags == 0 guarantees MoveFileEx fails if candidatePath already exists!
		err = windows.MoveFileEx(fromPtr, toPtr, 0)
		if err == nil {
			return candidateName, nil
		}
		if errors.Is(err, windows.ERROR_ALREADY_EXISTS) || errors.Is(err, windows.ERROR_FILE_EXISTS) {
			continue
		}
		return "", err
	}
	return "", errors.New("too many colliding file names in destination directory")
}

func deleteRecursiveWin(path string) error {
	exists, isDir, reparse, err := hasReparseAttribute(path)
	if err != nil {
		return err
	}
	if !exists {
		return os.ErrNotExist
	}
	if reparse {
		return errors.New("refusing to delete reparse point or symlink")
	}
	if !isDir {
		return os.Remove(path)
	}
	entries, err := os.ReadDir(path)
	if err != nil {
		return err
	}
	for _, ent := range entries {
		if err := deleteRecursiveWin(filepath.Join(path, ent.Name())); err != nil {
			return err
		}
	}
	return os.Remove(path)
}

func platformSafeDeleteEntry(parentDir, baseName string) error {
	if !platformValidEntryName(baseName) {
		return errors.New("invalid entry name")
	}
	if err := verifyRealDirWin(parentDir); err != nil {
		return err
	}
	target := filepath.Clean(filepath.Join(parentDir, baseName))
	if len(target) <= 3 {
		return errors.New("refusing to delete drive root")
	}
	if home, err := os.UserHomeDir(); err == nil && home != "" && strings.EqualFold(filepath.Clean(home), target) {
		return errors.New("refusing to delete user home directory")
	}
	return deleteRecursiveWin(target)
}

func platformSafeMkdir(parentDir, folderName string) error {
	if !platformValidEntryName(folderName) || strings.HasSuffix(folderName, tempPartSuffix) {
		return errors.New("invalid folder name")
	}
	if err := verifyRealDirWin(parentDir); err != nil {
		return err
	}
	return os.Mkdir(filepath.Join(parentDir, folderName), 0o755)
}
