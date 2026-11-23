//go:build windows

package windows

import (
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"

	"github.com/LetsAssistProject/letsassist/internal/config"
)

var (
	ole32                = windows.NewLazySystemDLL("ole32.dll")
	procCoInitializeEx   = ole32.NewProc("CoInitializeEx")
	procCoUninitialize   = ole32.NewProc("CoUninitialize")
	procCoCreateInstance = ole32.NewProc("CoCreateInstance")
	procCreateMutexW     = kernel32.NewProc("CreateMutexW")
	procReleaseMutex     = kernel32.NewProc("ReleaseMutex")
)

const (
	coinitMultithreaded     = 0x0
	coinitApartmentThreaded = 0x2
	clsctxAll               = 0x17
	rpcEChangedMode         = 0x80010106
)

var (
	clsidDesktopWallpaper = windows.GUID{
		Data1: 0xC2CF3110, Data2: 0x460E, Data3: 0x4FC1,
		Data4: [8]byte{0xB9, 0xD0, 0x8A, 0x1C, 0x0C, 0x9C, 0xC4, 0xBD},
	}
	iidIDesktopWallpaper = windows.GUID{
		Data1: 0xB92B56A9, Data2: 0x8B55, Data3: 0x4E14,
		Data4: [8]byte{0x9A, 0x89, 0x01, 0x99, 0xBB, 0xB6, 0xF9, 0x3B},
	}
)

type comVTable struct {
	slots [19]uintptr
}

type comObject struct {
	vtbl *comVTable
}

func withDesktopWallpaper(fn func(obj *comObject) error) error {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()

	hr, _, _ := procCoInitializeEx.Call(0, coinitApartmentThreaded)
	uninit := int32(hr) >= 0
	if int32(hr) < 0 && uint32(hr) != rpcEChangedMode {
		return syscall.Errno(hr)
	}
	if uninit {
		defer procCoUninitialize.Call()
	}

	var obj *comObject
	hr, _, _ = procCoCreateInstance.Call(
		uintptr(unsafe.Pointer(&clsidDesktopWallpaper)),
		0,
		clsctxAll,
		uintptr(unsafe.Pointer(&iidIDesktopWallpaper)),
		uintptr(unsafe.Pointer(&obj)),
	)
	if int32(hr) < 0 || obj == nil {
		return errors.New("windows: IDesktopWallpaper unavailable")
	}
	defer syscall.SyscallN(obj.vtbl.slots[2], uintptr(unsafe.Pointer(obj))) // Release
	return fn(obj)
}

func desktopWallpaperEnabled() (bool, error) {
	var enabled bool
	err := withDesktopWallpaper(func(obj *comObject) error {
		var status uint32
		hr, _, _ := syscall.SyscallN(obj.vtbl.slots[17], uintptr(unsafe.Pointer(obj)), uintptr(unsafe.Pointer(&status)))
		if int32(hr) < 0 {
			return errors.New("windows: IDesktopWallpaper::GetStatus failed")
		}
		enabled = (status & 1) != 0
		return nil
	})
	return enabled, err
}

func setDesktopWallpaperEnabled(enable bool) error {
	return withDesktopWallpaper(func(obj *comObject) error {
		var flag uintptr
		if enable {
			flag = 1
		}
		hr, _, _ := syscall.SyscallN(obj.vtbl.slots[18], uintptr(unsafe.Pointer(obj)), flag)
		if int32(hr) < 0 {
			return errors.New("windows: IDesktopWallpaper::Enable failed")
		}
		var status uint32
		hr, _, _ = syscall.SyscallN(obj.vtbl.slots[17], uintptr(unsafe.Pointer(obj)), uintptr(unsafe.Pointer(&status)))
		if int32(hr) < 0 {
			return errors.New("windows: IDesktopWallpaper::GetStatus failed")
		}
		if ((status & 1) != 0) != enable {
			return errors.New("windows: desktop wallpaper state did not apply")
		}
		return nil
	})
}

// winWallpaper uses COM IDesktopWallpaper::Enable with a named mutex and
// durable wallpaper-recovery.txt journal matching WindowsDesktopWallpaper.pas.
type winWallpaper struct {
	mu          sync.Mutex
	hidden      bool
	mustRestore bool
	mutexHandle windows.Handle
	journalPath string
}

func (w *winWallpaper) Supported() bool { return true }

func (w *winWallpaper) ensureInitLocked() {
	if w.journalPath == "" {
		if store, err := config.NewStore(""); err == nil {
			w.journalPath = filepath.Join(store.Dir(), "wallpaper-recovery.txt")
		}
	}
	if w.mutexHandle == 0 {
		name, _ := syscall.UTF16PtrFromString(`Local\LetsAssist.DesktopWallpaper`)
		h, _, _ := procCreateMutexW.Call(0, 0, uintptr(unsafe.Pointer(name)))
		if h != 0 {
			r, _ := windows.WaitForSingleObject(windows.Handle(h), 0)
			if r == windows.WAIT_OBJECT_0 || r == uint32(windows.WAIT_ABANDONED) {
				w.mutexHandle = windows.Handle(h)
			} else {
				_ = windows.CloseHandle(windows.Handle(h))
			}
		}
	}
}

func (w *winWallpaper) writeJournalLocked(needRestore bool) {
	if w.journalPath == "" {
		return
	}
	if !needRestore {
		_ = os.Remove(w.journalPath)
		return
	}
	_ = os.MkdirAll(filepath.Dir(w.journalPath), 0o700)
	_ = os.WriteFile(w.journalPath, []byte("True\n"), 0o600)
}

func (w *winWallpaper) hasRecoveryJournalLocked() bool {
	if w.journalPath == "" {
		return false
	}
	raw, err := os.ReadFile(w.journalPath)
	if err != nil {
		return false
	}
	return strings.EqualFold(strings.TrimSpace(string(raw)), "true")
}

func (w *winWallpaper) Hide() error {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.hidden {
		return nil
	}
	w.ensureInitLocked()
	if w.mustRestore || w.hasRecoveryJournalLocked() {
		_ = setDesktopWallpaperEnabled(true)
		w.writeJournalLocked(false)
		w.mustRestore = false
	}
	enabled, err := desktopWallpaperEnabled()
	if err != nil {
		return err
	}
	if enabled {
		w.writeJournalLocked(true)
		w.mustRestore = true
		if err := setDesktopWallpaperEnabled(false); err != nil {
			w.writeJournalLocked(false)
			w.mustRestore = false
			return err
		}
	}
	w.hidden = true
	return nil
}

func (w *winWallpaper) Restore() error {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.ensureInitLocked()
	if w.mustRestore || w.hasRecoveryJournalLocked() {
		if err := setDesktopWallpaperEnabled(true); err != nil {
			return err
		}
		w.writeJournalLocked(false)
		w.mustRestore = false
	}
	w.hidden = false
	return nil
}

func (w *winWallpaper) Close() {
	_ = w.Restore()
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.mutexHandle != 0 {
		procReleaseMutex.Call(uintptr(w.mutexHandle))
		_ = windows.CloseHandle(w.mutexHandle)
		w.mutexHandle = 0
	}
}
