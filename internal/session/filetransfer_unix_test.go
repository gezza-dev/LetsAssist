//go:build !windows

package session

import (
	"os"
	"path/filepath"
	"runtime"
	"testing"

	"golang.org/x/sys/unix"
)

func TestPOSIXFileTransferRejectsFIFOAndInvalidNames(t *testing.T) {
	if platformValidEntryName(`bad\name`) {
		t.Fatal("expected backslash filename to be rejected on POSIX")
	}
	if platformValidEntryName("bad:name") {
		t.Fatal("expected colon filename to be rejected on POSIX")
	}
	if !platformValidEntryName("good-file.txt") {
		t.Fatal("expected valid filename to pass")
	}

	dir := t.TempDir()
	// Resolve symlinks on macOS (/var -> /private/var) so platformFilePathAllowed accepts dir.
	realDir, err := filepath.EvalSymlinks(dir)
	if err != nil {
		t.Fatal(err)
	}
	fifoPath := filepath.Join(realDir, "pipe.fifo")
	if err := unix.Mkfifo(fifoPath, 0o600); err != nil {
		t.Skipf("mkfifo unavailable: %v", err)
	}
	if FilePathAllowed(fifoPath) {
		t.Fatal("FIFO path must not be allowed for transfer")
	}
	if _, _, err := platformOpenRegularNoFollow(fifoPath); err == nil {
		t.Fatal("platformOpenRegularNoFollow must reject FIFO without blocking")
	}
	items, _, err := ListLocalDirectory(realDir, 0, true)
	if err != nil {
		t.Fatalf("ListLocalDirectory: %v", err)
	}
	for _, it := range items {
		if it.Name == "pipe.fifo" {
			t.Fatal("FIFO must not be listed in ListLocalDirectory")
		}
	}

	if runtime.GOOS == "darwin" {
		if home, err := os.UserHomeDir(); err == nil {
			lib := filepath.Join(home, "Library")
			if fi, err := os.Lstat(lib); err == nil {
				if !platformIsHidden(lib, "Library", fi) {
					t.Log("note: ~/Library does not have UF_HIDDEN set in this environment")
				}
			}
		}
	}
}
