//go:build windows

package windows

import (
	"runtime"
	"time"
	"unicode/utf16"
	"unsafe"

	"golang.org/x/sys/windows"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

const cfUnicodeText = 13

var (
	clipboardSequence = user32.NewProc("GetClipboardSequenceNumber")
	openClipboard     = user32.NewProc("OpenClipboard")
	closeClipboard    = user32.NewProc("CloseClipboard")
	emptyClipboard    = user32.NewProc("EmptyClipboard")
	getClipboardData  = user32.NewProc("GetClipboardData")
	setClipboardData  = user32.NewProc("SetClipboardData")
	globalAlloc       = kernel32.NewProc("GlobalAlloc")
	globalFree        = kernel32.NewProc("GlobalFree")
	globalLock        = kernel32.NewProc("GlobalLock")
	globalUnlock      = kernel32.NewProc("GlobalUnlock")
	globalSize        = kernel32.NewProc("GlobalSize")
	clipboardClass    = [...]uint16{'S', 'T', 'A', 'T', 'I', 'C', 0}
)

type winTextClipboard struct{}

func (winTextClipboard) Sequence() uint64 {
	n, _, _ := clipboardSequence.Call()
	return uint64(uint32(n))
}

func readOpenClipboard() (string, bool) {
	handle, _, _ := getClipboardData.Call(cfUnicodeText)
	if handle == 0 {
		return "", false
	}
	size, _, _ := globalSize.Call(handle)
	address, _, _ := globalLock.Call(handle)
	if address == 0 {
		return "", false
	}
	defer globalUnlock.Call(handle)
	n := min(size/2, protocol.MaxClipboardTextSize+1)
	units := unsafe.Slice((*uint16)(unsafe.Pointer(address)), int(n))
	for i, unit := range units {
		if unit == 0 {
			text := string(utf16.Decode(units[:i]))
			return text, len(text) <= protocol.MaxClipboardTextSize
		}
	}
	return "", false
}

func openClipboardWithRetry(owner uintptr) bool {
	const (
		openAttempts = 10
		openRetryMs  = 20 * time.Millisecond
	)
	for attempt := 0; attempt < openAttempts; attempt++ {
		if r, _, _ := openClipboard.Call(owner); r != 0 {
			return true
		}
		if attempt+1 < openAttempts {
			time.Sleep(openRetryMs)
		}
	}
	return false
}

func (c winTextClipboard) ReadText() (string, uint64, bool) {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	if !openClipboardWithRetry(0) {
		return "", 0, false
	}
	defer closeClipboard.Call()
	text, ok := readOpenClipboard()
	return text, c.Sequence(), ok
}

func (c winTextClipboard) WriteText(text string) uint64 {
	if protocol.ValidateUTF8Text(text, protocol.MaxClipboardTextSize) != nil {
		return 0
	}
	units, err := windows.UTF16FromString(text)
	if err != nil {
		return 0
	}
	defer clear(units)

	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	// EmptyClipboard needs a real owner before SetClipboardData can succeed.
	owner, _, _ := procCreateWindowExW.Call(0, uintptr(unsafe.Pointer(&clipboardClass[0])),
		0, 0, 0, 0, 0, 0, ^uintptr(2), 0, 0, 0) // HWND_MESSAGE
	if owner == 0 {
		return 0
	}
	defer procDestroyWindow.Call(owner)

	handle, _, _ := globalAlloc.Call(2, uintptr(len(units))*2) // GMEM_MOVEABLE
	if handle == 0 {
		return 0
	}
	defer func() {
		if handle != 0 {
			globalFree.Call(handle)
		}
	}()
	address, _, _ := globalLock.Call(handle)
	if address == 0 {
		return 0
	}
	copy(unsafe.Slice((*uint16)(unsafe.Pointer(address)), len(units)), units)
	globalUnlock.Call(handle)

	if !openClipboardWithRetry(owner) {
		return 0
	}
	defer closeClipboard.Call()
	if r, _, _ := emptyClipboard.Call(); r == 0 {
		return 0
	}
	if r, _, _ := setClipboardData.Call(cfUnicodeText, handle); r == 0 {
		return 0
	}
	handle = 0 // The system now owns the buffer.
	return c.Sequence()
}

func (c winTextClipboard) ClearIfUnchanged(expected string, sequence uint64) bool {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	if sequence == 0 || c.Sequence() != sequence {
		return false
	}
	if !openClipboardWithRetry(0) {
		return false
	}
	defer closeClipboard.Call()
	if c.Sequence() != sequence {
		return false
	}
	text, ok := readOpenClipboard()
	if !ok || text != expected || c.Sequence() != sequence {
		return false
	}
	r, _, _ := emptyClipboard.Call()
	return r != 0
}
