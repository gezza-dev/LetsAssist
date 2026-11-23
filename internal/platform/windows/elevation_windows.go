//go:build windows

package windows

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"

	"github.com/LetsAssistProject/letsassist/internal/platform"
)

const (
	elevationStartupFailedCode = 77
	elevationOtherUserCode     = 78
	elevationWaitTimeoutCode   = 79

	seeMaskNoCloseProcess = 0x00000040
	seeMaskFlagNoUI       = 0x00000400
	eventModifyState      = 0x0002
)

var (
	shell32DLL          = windows.NewLazySystemDLL("shell32.dll")
	procShellExecuteExW = shell32DLL.NewProc("ShellExecuteExW")
)

type shellExecuteInfoW struct {
	cbSize       uint32
	fMask        uint32
	hwnd         uintptr
	lpVerb       *uint16
	lpFile       *uint16
	lpParameters *uint16
	lpDirectory  *uint16
	nShow        int32
	hInstApp     uintptr
	lpIDList     uintptr
	lpClass      *uint16
	hkeyClass    uintptr
	dwHotKey     uint32
	hIconOrMon   uintptr
	hProcess     windows.Handle
}

type winPrivileges struct{}

func (p *winPrivileges) NeedsElevationBanner() bool {
	tok := windows.GetCurrentProcessToken()
	return !tok.IsElevated()
}

func elevationEventName(nonce, kind string) string {
	return `Local\LetsAssist.Elevation.` + nonce + `.` + kind
}

func validElevationNonce(s string) bool {
	if len(s) != 32 {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !((c >= '0' && c <= '9') || (c >= 'A' && c <= 'F')) {
			return false
		}
	}
	return true
}

func generateElevationNonce() (string, error) {
	var raw [16]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", err
	}
	return strings.ToUpper(hex.EncodeToString(raw[:])), nil
}

func processImagePath(proc windows.Handle) (string, error) {
	buf := make([]uint16, 32768)
	n := uint32(len(buf))
	if err := windows.QueryFullProcessImageName(proc, 0, &buf[0], &n); err != nil {
		return "", err
	}
	return windows.UTF16ToString(buf[:n]), nil
}

func sameProcessUser(a, b windows.Handle) bool {
	var tokA, tokB windows.Token
	if err := windows.OpenProcessToken(a, windows.TOKEN_QUERY, &tokA); err != nil {
		return false
	}
	defer tokA.Close()
	if err := windows.OpenProcessToken(b, windows.TOKEN_QUERY, &tokB); err != nil {
		return false
	}
	defer tokB.Close()
	userA, err := tokA.GetTokenUser()
	if err != nil || userA == nil || userA.User.Sid == nil {
		return false
	}
	userB, err := tokB.GetTokenUser()
	if err != nil || userB == nil || userB.User.Sid == nil {
		return false
	}
	return userA.User.Sid.Equals(userB.User.Sid)
}

func (p *winPrivileges) RestartElevated(args []string) error {
	exe, err := processImagePath(windows.CurrentProcess())
	if err != nil || exe == "" {
		exe, err = os.Executable()
		if err != nil {
			return err
		}
	}
	nonce, err := generateElevationNonce()
	if err != nil {
		return err
	}

	readyName, err := windows.UTF16PtrFromString(elevationEventName(nonce, "ready"))
	if err != nil {
		return err
	}
	cancelName, err := windows.UTF16PtrFromString(elevationEventName(nonce, "cancel"))
	if err != nil {
		return err
	}
	readyEv, err := windows.CreateEvent(nil, 1, 0, readyName)
	if err != nil {
		return err
	}
	defer windows.CloseHandle(readyEv)
	cancelEv, err := windows.CreateEvent(nil, 1, 0, cancelName)
	if err != nil {
		return err
	}
	defer windows.CloseHandle(cancelEv)

	allArgs := append([]string{platform.ElevationRestartFlag, strconv.Itoa(os.Getpid()), nonce}, args...)
	verb, _ := syscall.UTF16PtrFromString("runas")
	file, err := syscall.UTF16PtrFromString(exe)
	if err != nil {
		return err
	}
	params, err := syscall.UTF16PtrFromString(windows.ComposeCommandLine(allArgs))
	if err != nil {
		return err
	}
	dir, err := syscall.UTF16PtrFromString(filepath.Dir(exe))
	if err != nil {
		return err
	}

	info := shellExecuteInfoW{
		cbSize:       uint32(unsafe.Sizeof(shellExecuteInfoW{})),
		fMask:        seeMaskNoCloseProcess | seeMaskFlagNoUI,
		lpVerb:       verb,
		lpFile:       file,
		lpParameters: params,
		lpDirectory:  dir,
		nShow:        windows.SW_SHOWNORMAL,
	}
	ok, _, callErr := procShellExecuteExW.Call(uintptr(unsafe.Pointer(&info)))
	if ok == 0 {
		_ = windows.SetEvent(cancelEv)
		if errno, isErrno := callErr.(syscall.Errno); isErrno && errno != 0 {
			return errno
		}
		return errors.New("windows: could not request administrator privileges")
	}
	if info.hProcess == 0 {
		_ = windows.SetEvent(cancelEv)
		return errors.New("windows: did not return elevated process handle")
	}
	defer windows.CloseHandle(info.hProcess)

	handles := []windows.Handle{info.hProcess, readyEv}
	status, err := windows.WaitForMultipleObjects(handles, false, 10000)
	if err == nil && status == windows.WAIT_OBJECT_0+1 {
		return nil
	}
	_ = windows.SetEvent(cancelEv)
	var exitCode uint32
	if windows.GetExitCodeProcess(info.hProcess, &exitCode) == nil && exitCode == elevationOtherUserCode {
		return errors.New("Restart using the same Windows account. Another account cannot use this account's protected LetsAssist identity and credentials.")
	}
	return errors.New("The administrator instance could not prepare the restart.")
}

func (p *winPrivileges) WaitForElevationRestart(args []string) {
	if len(args) < 2 || args[0] != platform.ElevationRestartFlag {
		return
	}
	pid, err := strconv.ParseUint(args[1], 10, 32)
	if err != nil || pid == 0 || pid == uint64(os.Getpid()) {
		if len(args) >= 3 {
			os.Exit(elevationStartupFailedCode)
		}
		return
	}

	// Nonce-authenticated same-user & same-image handoff (Pascal WindowsElevation parity).
	if len(args) >= 3 && validElevationNonce(args[2]) {
		nonce := args[2]
		if !windows.GetCurrentProcessToken().IsElevated() {
			os.Exit(elevationStartupFailedCode)
		}
		parent, err := windows.OpenProcess(windows.SYNCHRONIZE|windows.PROCESS_QUERY_LIMITED_INFORMATION, false, uint32(pid))
		if err != nil {
			os.Exit(elevationStartupFailedCode)
		}
		defer windows.CloseHandle(parent)

		if !sameProcessUser(parent, windows.CurrentProcess()) {
			os.Exit(elevationOtherUserCode)
		}
		parentImg, err1 := processImagePath(parent)
		selfImg, err2 := processImagePath(windows.CurrentProcess())
		if err1 != nil || err2 != nil || !strings.EqualFold(parentImg, selfImg) {
			os.Exit(elevationStartupFailedCode)
		}

		readyName, _ := windows.UTF16PtrFromString(elevationEventName(nonce, "ready"))
		cancelName, _ := windows.UTF16PtrFromString(elevationEventName(nonce, "cancel"))
		readyEv, err := windows.OpenEvent(eventModifyState, false, readyName)
		if err != nil {
			os.Exit(elevationStartupFailedCode)
		}
		defer windows.CloseHandle(readyEv)
		cancelEv, err := windows.OpenEvent(windows.SYNCHRONIZE, false, cancelName)
		if err != nil {
			os.Exit(elevationStartupFailedCode)
		}
		defer windows.CloseHandle(cancelEv)

		if err := windows.SetEvent(readyEv); err != nil {
			os.Exit(elevationStartupFailedCode)
		}
		// Wait until the previous process actually exits (or cancels).
		handles := []windows.Handle{cancelEv, parent}
		status, err := windows.WaitForMultipleObjects(handles, false, 120000)
		if err == nil && status == windows.WAIT_OBJECT_0+1 {
			return
		}
		if status == uint32(windows.WAIT_TIMEOUT) {
			os.Exit(elevationWaitTimeoutCode)
		}
		os.Exit(elevationStartupFailedCode)
	}

	parent, err := windows.OpenProcess(windows.SYNCHRONIZE, false, uint32(pid))
	if err != nil {
		return
	}
	defer windows.CloseHandle(parent)
	_, _ = windows.WaitForSingleObject(parent, 5000)
}
