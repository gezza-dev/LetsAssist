package windows

import (
	"context"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

var (
	procRedrawWindow       = user32.NewProc("RedrawWindow")
	procGetUpdateRect      = user32.NewProc("GetUpdateRect")
	procGetDesktopWindow   = user32.NewProc("GetDesktopWindow")
	procGetShellWindow     = user32.NewProc("GetShellWindow")
	procIsWindowVisible    = user32.NewProc("IsWindowVisible")
	procIsIconic           = user32.NewProc("IsIconic")
	procGetAncestor        = user32.NewProc("GetAncestor")
	procGetParent          = user32.NewProc("GetParent")
	procSendMessageTimeout = user32.NewProc("SendMessageTimeoutW")

	collectFontChild = syscall.NewCallback(func(hwnd windows.HWND, redraw *desktopFontRedraw) uintptr {
		redraw.collect(hwnd)
		return 1
	})
	redrawFontWindow = syscall.NewCallback(func(hwnd windows.HWND, redraw *desktopFontRedraw) uintptr {
		if redraw.collect(hwnd) {
			windows.EnumChildWindows(hwnd, collectFontChild, unsafe.Pointer(redraw))
			const invalidate, erase, allChildren, frame = 0x01, 0x04, 0x80, 0x400
			procRedrawWindow.Call(uintptr(hwnd), 0, 0, invalidate|erase|allChildren|frame)
		}
		return 1
	})
)

type desktopFontRedraw struct {
	windows      []windows.HWND
	shellPID     uint32
	iconDeadline time.Time
}

func (winFontBackend) redraw() func(context.Context) {
	redraw := desktopFontRedraw{iconDeadline: time.Now().Add(300 * time.Millisecond)}
	if shell, _, _ := procGetShellWindow.Call(); shell != 0 {
		_, _ = windows.GetWindowThreadProcessId(windows.HWND(shell), &redraw.shellPID)
	}
	const invalidate, erase = 0x01, 0x04
	if desktop, _, _ := procGetDesktopWindow.Call(); desktop != 0 {
		procRedrawWindow.Call(desktop, 0, 0, invalidate|erase)
	}
	_ = windows.EnumWindows(redrawFontWindow, unsafe.Pointer(&redraw))
	return redraw.wait
}

func visibleFontWindow(hwnd windows.HWND) bool {
	visible, _, _ := procIsWindowVisible.Call(uintptr(hwnd))
	minimized, _, _ := procIsIconic.Call(uintptr(hwnd))
	return visible != 0 && minimized == 0
}

func (d *desktopFontRedraw) collect(hwnd windows.HWND) bool {
	if !visibleFontWindow(hwnd) {
		return false
	}
	d.windows = append(d.windows, hwnd)
	if d.shellPID == 0 || windowClass(hwnd) != "SysListView32" {
		return true
	}
	parent, _, _ := procGetParent.Call(uintptr(hwnd))
	root, _, _ := procGetAncestor.Call(parent, 2) // GA_ROOT
	if class := windowClass(windows.HWND(root)); class != "Progman" && class != "WorkerW" {
		return true
	}
	var pid uint32
	_, _ = windows.GetWindowThreadProcessId(hwnd, &pid)
	if pid == d.shellPID && windowClass(windows.HWND(parent)) == "SHELLDLL_DefView" {
		// Explorer can cache desktop icon text after a window invalidation.
		// Both list-view messages use integer arguments and a shared deadline.
		const getItemCount, redrawItems = 0x1004, 0x1015
		if count, ok := d.sendIconMessage(hwnd, getItemCount, 0); ok && count > 0 && count <= 100000 {
			d.sendIconMessage(hwnd, redrawItems, count-1)
		}
	}
	return true
}

func windowClass(hwnd windows.HWND) string {
	var name [128]uint16
	if n, err := windows.GetClassName(hwnd, &name[0], int32(len(name))); err == nil {
		return windows.UTF16ToString(name[:n])
	}
	return ""
}

func (d *desktopFontRedraw) sendIconMessage(hwnd windows.HWND, message, lparam uintptr) (uintptr, bool) {
	remaining := min(d.iconDeadline.Sub(time.Now()), 100*time.Millisecond)
	if remaining <= 0 {
		return 0, false
	}
	var reply uintptr
	const block, abortIfHung = 0x01, 0x02
	ok, _, _ := procSendMessageTimeout.Call(uintptr(hwnd), message, 0, lparam, block|abortIfHung,
		uintptr(max(1, remaining.Milliseconds())), uintptr(unsafe.Pointer(&reply)))
	return reply, ok != 0
}

func (d *desktopFontRedraw) wait(ctx context.Context) {
	start := time.Now()
	deadline := time.NewTimer(time.Second)
	defer deadline.Stop()
	ticker := time.NewTicker(25 * time.Millisecond)
	defer ticker.Stop()
	var quietSince time.Time
	for {
		select {
		case <-ctx.Done():
			return
		case <-deadline.C:
			return
		case now := <-ticker.C:
			if now.Sub(start) < 100*time.Millisecond {
				continue
			}
			if d.paintPending() {
				quietSince = time.Time{}
			} else if quietSince.IsZero() {
				quietSince = now
			} else if now.Sub(quietSince) >= 50*time.Millisecond {
				return
			}
		}
	}
}

func (d *desktopFontRedraw) paintPending() bool {
	for _, hwnd := range d.windows {
		if visibleFontWindow(hwnd) {
			if pending, _, _ := procGetUpdateRect.Call(uintptr(hwnd), 0, 0); pending != 0 {
				return true
			}
		}
	}
	return false
}
