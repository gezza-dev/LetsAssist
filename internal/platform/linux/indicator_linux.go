//go:build linux

package linux

/*
#include <stdlib.h>
#include <linux/input.h>
#include <sys/ioctl.h>
#include "linux_dl.h"

// Only inspect the Escape bit. No keyboard events are stored or consumed.
static int escape_bit(int fd, int capabilities) {
    unsigned char keys = 0;
    int rc = ioctl(fd, capabilities ? EVIOCGBIT(EV_KEY, sizeof(keys)) : EVIOCGKEY(sizeof(keys)), &keys);
    return rc < 0 ? -1 : (keys >> KEY_ESC) & 1;
}
*/
import "C"

import (
	"errors"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
	"unsafe"

	"github.com/LetsAssistProject/letsassist/internal/platform"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	"github.com/LetsAssistProject/letsassist/internal/ui/theme"
	"golang.org/x/sys/unix"
)

type linuxIndicator struct {
	provider     *Provider
	mu           sync.Mutex
	handle       unsafe.Pointer
	x11Escape    unsafe.Pointer
	keyboards    []escapeKeyboard
	onDisconnect func()
	stopPoll     chan struct{}
	bannerActive bool
}

type escapeKeyboard struct {
	fd   int
	down bool
}

func openEscapeKeyboards() []escapeKeyboard {
	devices, _ := filepath.Glob("/sys/class/input/event*")
	var keyboards []escapeKeyboard
	for _, sysPath := range devices {
		resolved, err := filepath.EvalSymlinks(sysPath)
		if err != nil || !strings.HasPrefix(resolved, "/sys/devices/") || strings.HasPrefix(resolved, "/sys/devices/virtual/") {
			continue
		}
		fd, err := unix.Open(filepath.Join("/dev/input", filepath.Base(sysPath)), unix.O_RDONLY|unix.O_NONBLOCK|unix.O_CLOEXEC|unix.O_NOFOLLOW, 0)
		if err != nil {
			continue
		}
		if C.escape_bit(C.int(fd), 1) == 1 {
			if down := C.escape_bit(C.int(fd), 0); down >= 0 {
				keyboards = append(keyboards, escapeKeyboard{fd: fd, down: down == 1})
				continue
			}
		}
		_ = unix.Close(fd)
	}
	return keyboards
}

func (ind *linuxIndicator) Show(onDisconnect func()) error {
	s, err := ind.provider.ensureSession()
	if err != nil {
		return err
	}
	ind.mu.Lock()
	defer ind.mu.Unlock()
	if ind.stopPoll == nil {
		if !s.isWayland {
			ind.x11Escape = C.la_lnx_x11_escape_open()
		}
		if ind.x11Escape == nil {
			ind.keyboards = openEscapeKeyboards()
		}
		ch := make(chan struct{})
		ind.stopPoll = ch
		go ind.pollLoop(ch)
	}
	ind.onDisconnect = onDisconnect
	var escapeErr error
	if ind.x11Escape == nil && len(ind.keyboards) == 0 {
		escapeErr = errors.New("linux: local Escape is unavailable without access to a physical keyboard")
	}
	if !s.isWayland || !desktopNamed("KDE") || desktopHelper("configure-linux-banner-rule.py") == "" {
		return escapeErr
	}
	region, err := s.captureRegion()
	if err != nil {
		return errors.Join(escapeErr, err)
	}
	return errors.Join(escapeErr, ind.positionLocked(s, region))
}

func (ind *linuxIndicator) positionLocked(s *linuxDesktopSession, region screenRegion) error {
	const margin = 8
	handle := ind.handle
	if handle == nil {
		bg, text := theme.SessionOverlayBackground, theme.SessionOverlayText
		handle = C.la_lnx_x11_indicator_open(C.uint8_t(bg.R), C.uint8_t(bg.A), C.uint8_t(text.R), C.uint8_t(text.A))
		if handle == nil {
			return errors.New("linux: could not open the local indicator windows")
		}
		defer func() {
			if ind.handle == nil {
				C.la_lnx_x11_indicator_close(handle)
			}
		}()
	}
	caption := platform.SessionIndicatorCaption()
	if len(ind.keyboards) == 0 {
		caption = i18n.T("Remote session active")
	}
	text := C.CString(caption)
	defer C.free(unsafe.Pointer(text))
	var width, height C.int
	if C.la_lnx_x11_indicator_measure(handle, C.int(region.Width-margin), text, text, &width, &height) != 0 {
		return errors.New("linux: cannot measure the local indicator")
	}
	w, h := int(width), int(height)
	if region.Height < h+2*margin {
		return errors.New("linux: captured monitor is too small for the local indicator")
	}
	x, y := (region.Width-w)/2, margin
	args := []string{"-I", desktopHelper("configure-linux-banner-rule.py"), "--place-indicators"}
	for _, coord := range []int{region.X, region.Y, region.Width, region.Height, region.X + x, region.Y + y, w, h} {
		args = append(args, strconv.Itoa(coord))
	}
	if _, err := desktopCommand("/usr/bin/python3", args...); err != nil {
		return err
	}
	s.mu.Lock()
	rc := C.int(-1)
	if s.wlHandle != nil {
		rc = C.la_lnx_wayland_banner_rect(s.wlHandle, C.int32_t(x), C.int32_t(y), C.uint32_t(w), C.uint32_t(h))
	}
	s.mu.Unlock()
	if rc != 0 {
		return errors.New("linux: could not register the local indicator geometry")
	}
	if C.la_lnx_x11_indicator_show_state(handle, 0) != 0 {
		return errors.New("linux: could not display the session banner")
	}
	ind.handle = handle
	ind.bannerActive = true
	return nil
}

func (ind *linuxIndicator) unmap() {
	ind.mu.Lock()
	defer ind.mu.Unlock()
	if ind.handle != nil {
		C.la_lnx_x11_indicator_close(ind.handle)
		ind.handle = nil
	}
}

func (ind *linuxIndicator) reposition(s *linuxDesktopSession, region screenRegion) error {
	ind.mu.Lock()
	defer ind.mu.Unlock()
	if !ind.bannerActive {
		return nil
	}
	return ind.positionLocked(s, region)
}

func (ind *linuxIndicator) pollLoop(stop <-chan struct{}) {
	ticker := time.NewTicker(15 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-stop:
			return
		case <-ticker.C:
			ind.mu.Lock()
			if ind.stopPoll != stop {
				ind.mu.Unlock()
				return
			}
			if ind.handle != nil {
				C.la_lnx_x11_indicator_pump(ind.handle)
			}
			pressed := ind.x11Escape != nil && C.la_lnx_x11_escape_poll(ind.x11Escape) != 0
			for i := range ind.keyboards {
				keyboard := &ind.keyboards[i]
				down := C.escape_bit(C.int(keyboard.fd), 0) == 1
				pressed = pressed || (down && !keyboard.down)
				keyboard.down = down
			}
			var end func()
			if pressed {
				end, ind.onDisconnect = ind.onDisconnect, nil
			}
			ind.mu.Unlock()
			if end != nil {
				end()
			}
		}
	}
}

func (ind *linuxIndicator) Hide() {
	ind.mu.Lock()
	defer ind.mu.Unlock()
	if ind.stopPoll != nil {
		close(ind.stopPoll)
		ind.stopPoll = nil
	}
	ind.onDisconnect = nil
	ind.bannerActive = false
	if ind.x11Escape != nil {
		C.la_lnx_x11_escape_close(ind.x11Escape)
		ind.x11Escape = nil
	}
	for _, keyboard := range ind.keyboards {
		_ = unix.Close(keyboard.fd)
	}
	ind.keyboards = nil
	if ind.handle != nil {
		C.la_lnx_x11_indicator_close(ind.handle)
		ind.handle = nil
	}
}

func (ind *linuxIndicator) Close() { ind.Hide() }
