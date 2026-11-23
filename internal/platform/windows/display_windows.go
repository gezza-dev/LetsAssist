package windows

import (
	"errors"
	"fmt"
	"sync"
	"sync/atomic"
	"syscall"
	"unsafe"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

type displayRegion struct{ x, y, w, h int32 }

type selectedDisplay struct {
	device string
	region displayRegion
}

// DEVMODEW. The display members occupy the first 16-byte union.
type devModeW struct {
	name                                          [32]uint16
	specVersion, driverVersion, size, driverExtra uint16
	fields                                        uint32
	x, y                                          int32
	orientation, fixedOutput                      uint32
	printerFields                                 [5]int16
	formName                                      [32]uint16
	logPixels                                     uint16
	bits, width, height, flags, refresh           uint32
	reserved                                      [8]uint32
}

const (
	currentDisplayMode = ^uintptr(0)
	displayModeTest    = 2
	interlacedMode     = 2
)

type winDisplayModes struct {
	mu                    sync.Mutex
	target                atomic.Pointer[selectedDisplay]
	catalogID, seq        uint32
	modes                 []devModeW
	original, lastApplied devModeW
	changed               bool
}

func readDisplayMode(device *uint16, index uintptr) (devModeW, bool) {
	mode := devModeW{size: uint16(unsafe.Sizeof(devModeW{}))}
	ok, _, _ := procEnumDisplaySettingsExW.Call(uintptr(unsafe.Pointer(device)), index, uintptr(unsafe.Pointer(&mode)), 0)
	return mode, ok != 0
}

func changeDisplayMode(device *uint16, mode *devModeW, flags uintptr) error {
	code, _, _ := procChangeDisplaySettingsExW.Call(uintptr(unsafe.Pointer(device)), uintptr(unsafe.Pointer(mode)), 0, flags, 0)
	if int32(code) != 0 {
		return fmt.Errorf("windows: display mode change failed (%d)", int32(code))
	}
	return nil
}

func (dm *winDisplayModes) selectDevice(name string) error {
	if name == "" {
		return errors.New("windows: capture monitor has no device name")
	}
	device, err := syscall.UTF16PtrFromString(name)
	if err != nil {
		return err
	}
	dm.mu.Lock()
	defer dm.mu.Unlock()
	mode, ok := readDisplayMode(device, currentDisplayMode)
	if !ok {
		return fmt.Errorf("windows: cannot read capture monitor %s", name)
	}
	dm.modes = nil
	dm.setTarget(name, mode)
	return nil
}

func (dm *winDisplayModes) setTarget(name string, mode devModeW) {
	dm.target.Store(&selectedDisplay{device: name, region: displayRegion{mode.x, mode.y, int32(mode.width), int32(mode.height)}})
}

func (dm *winDisplayModes) Supported() bool { return true }

func (dm *winDisplayModes) CatalogWire() (string, error) {
	dm.mu.Lock()
	defer dm.mu.Unlock()
	return dm.catalog(dm.seq + 1)
}

func (dm *winDisplayModes) catalog(seq uint32) (string, error) {
	target := dm.target.Load()
	if target == nil {
		return "", errors.New("windows: no capture display selected")
	}
	device, err := syscall.UTF16PtrFromString(target.device)
	if err != nil {
		return "", err
	}
	current, ok := readDisplayMode(device, currentDisplayMode)
	if !ok {
		return "", errors.New("windows: cannot read current display mode")
	}

	modes := []devModeW{current}
	// Keep the original timing and orientation selectable throughout the session.
	if dm.changed && !sameMode(dm.original, current) && (dm.original.width != current.width || dm.original.height != current.height) {
		modes = append(modes, dm.original)
	}
	for index := uintptr(0); index < 4096; index++ {
		mode, ok := readDisplayMode(device, index)
		if !ok {
			break
		}
		if mode.bits != current.bits || mode.bits < 32 || mode.orientation != current.orientation || mode.flags&interlacedMode != 0 {
			continue
		}
		found := false
		for i, other := range modes {
			if mode.width == other.width && mode.height == other.height {
				// Preserve the exact current and original modes. For other entries,
				// prefer the same refresh rate the desktop already uses.
				if i != 0 && !(dm.changed && sameMode(other, dm.original)) && mode.refresh == current.refresh {
					modes[i] = mode
				}
				found = true
				break
			}
		}
		if !found && len(modes) < protocol.MaxResolutionModes {
			modes = append(modes, mode)
		}
	}
	wireModes := make([]protocol.ResolutionMode, len(modes))
	for i, mode := range modes {
		wireModes[i] = protocol.ResolutionMode{Width: mode.width, Height: mode.height}
	}
	if seq == 0 {
		seq = 1
	}
	dm.seq = seq
	dm.catalogID++
	if dm.catalogID == 0 {
		dm.catalogID = 1
	}
	dm.modes = modes
	dm.setTarget(target.device, current)
	return protocol.EncodeResolutionMessage(protocol.ResolutionMessage{Kind: protocol.ResMsgCatalog, Sequence: seq, CatalogID: dm.catalogID, Selected: 1, Modes: wireModes})
}

func sameMode(a, b devModeW) bool {
	return a.width == b.width && a.height == b.height && a.bits == b.bits && a.refresh == b.refresh && a.orientation == b.orientation && a.flags == b.flags
}

func (dm *winDisplayModes) ApplyWire(payload string) (string, error) {
	msg, err := protocol.DecodeResolutionMessage(payload)
	if err != nil {
		return "", err
	}
	dm.mu.Lock()
	defer dm.mu.Unlock()
	if msg.Kind == protocol.ResMsgList {
		return dm.catalog(msg.Sequence)
	}
	if msg.Kind != protocol.ResMsgSet || msg.CatalogID != dm.catalogID || msg.Selected == 0 || int(msg.Selected) > len(dm.modes) {
		return "", errors.New("windows: invalid or stale display mode selection")
	}
	target := dm.target.Load()
	if target == nil {
		return "", errors.New("windows: no capture display selected")
	}
	device, err := syscall.UTF16PtrFromString(target.device)
	if err != nil {
		return "", err
	}
	current, ok := readDisplayMode(device, currentDisplayMode)
	if !ok {
		return "", errors.New("windows: cannot read current display mode")
	}
	next := dm.modes[msg.Selected-1]
	if next.bits != current.bits || next.orientation != current.orientation {
		return "", errors.New("windows: incompatible display mode")
	}
	if !sameMode(next, current) {
		// Save the local user's new mode if they changed it since the last remote operation.
		if !dm.changed || !sameMode(current, dm.lastApplied) {
			dm.original = current
		}
		if err := changeDisplayMode(device, &next, displayModeTest); err != nil {
			return "", err
		}
		if err := changeDisplayMode(device, &next, 0); err != nil {
			return "", err
		}
		dm.changed = true
		dm.lastApplied = next
		if actual, ok := readDisplayMode(device, currentDisplayMode); ok {
			dm.lastApplied = actual
			dm.setTarget(target.device, actual)
		}
	}
	return dm.catalog(msg.Sequence)
}

func (dm *winDisplayModes) Restore() {
	dm.mu.Lock()
	defer dm.mu.Unlock()
	target := dm.target.Swap(nil)
	dm.modes = nil
	if target == nil || !dm.changed {
		return
	}
	defer func() { dm.changed = false }()
	device, err := syscall.UTF16PtrFromString(target.device)
	if err != nil {
		return
	}
	if current, ok := readDisplayMode(device, currentDisplayMode); ok && sameMode(current, dm.lastApplied) {
		_ = changeDisplayMode(device, &dm.original, 0)
	}
}

type winMonitorInfoRect struct {
	Left, Top, Right, Bottom int32
}

type winMonitorInfo struct {
	Size    uint32
	Monitor winMonitorInfoRect
	Work    winMonitorInfoRect
	Flags   uint32
}

var (
	procMonitorFromPoint = user32.NewProc("MonitorFromPoint")
	procGetMonitorInfoW  = user32.NewProc("GetMonitorInfoW")
)

func (dm *winDisplayModes) DesktopLayout() (uint32, uint32) {
	target := dm.target.Load()
	if target == nil || target.region.h <= 0 {
		return 0, 0
	}
	pt := uint64(uint32(target.region.x+target.region.w/2)) | (uint64(uint32(target.region.y+target.region.h/2)) << 32)
	const monitorDefaultToNearest = 2
	hmon, _, _ := procMonitorFromPoint.Call(uintptr(pt), monitorDefaultToNearest)
	if hmon != 0 {
		info := winMonitorInfo{Size: uint32(unsafe.Sizeof(winMonitorInfo{}))}
		if ok, _, _ := procGetMonitorInfoW.Call(hmon, uintptr(unsafe.Pointer(&info))); ok != 0 {
			h := info.Monitor.Bottom - info.Monitor.Top
			if h > 0 {
				inset := info.Work.Top - info.Monitor.Top
				if inset < 0 {
					inset = 0
				}
				if inset > h/4 {
					inset = h / 4
				}
				return uint32(h), uint32(inset)
			}
		}
	}
	return uint32(target.region.h), 0
}
