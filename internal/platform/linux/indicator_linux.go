//go:build linux

package linux

/*
#include <stdlib.h>
#include "linux_dl.h"
*/
import "C"

import (
	"errors"
	"strconv"
	"sync"
	"time"
	"unsafe"

	"github.com/LetsAssistProject/letsassist/internal/platform"
)

type linuxIndicator struct {
	provider *Provider
	mu       sync.Mutex
	handle   unsafe.Pointer
	paused   bool
	onPause  func()
	stopPoll chan struct{}
}

func (ind *linuxIndicator) Show(onPauseToggle func()) error {
	if !isWaylandPreferred() || !desktopNamed("KDE") || desktopHelper("configure-linux-banner-rule.py") == "" {
		return errors.New("linux: capture-excluded session indicators are unavailable")
	}
	s, err := ind.provider.ensureSession()
	if err != nil {
		return err
	}
	if !s.isWayland {
		return errors.New("linux: session indicators require KWin screen capture")
	}
	region, err := s.captureRegion()
	if err != nil {
		return err
	}
	ind.mu.Lock()
	defer ind.mu.Unlock()
	ind.paused, ind.onPause = false, onPauseToggle
	if err := ind.positionLocked(s, region); err != nil {
		return err
	}
	if ind.stopPoll == nil {
		ch := make(chan struct{})
		ind.stopPoll = ch
		go ind.pollLoop(ch)
	}
	return nil
}

func (ind *linuxIndicator) positionLocked(s *linuxDesktopSession, region screenRegion) error {
	const margin = 8
	handle := ind.handle
	if handle == nil {
		handle = C.la_lnx_x11_indicator_open()
		if handle == nil {
			return errors.New("linux: could not open the local indicator windows")
		}
		defer func() {
			if ind.handle == nil {
				C.la_lnx_x11_indicator_close(handle)
			}
		}()
	}
	active := C.CString(platform.SessionIndicatorCaption(false))
	defer C.free(unsafe.Pointer(active))
	paused := C.CString(platform.SessionIndicatorCaption(true))
	defer C.free(unsafe.Pointer(paused))
	var width, height C.int
	if C.la_lnx_x11_indicator_measure(handle, C.int(region.Width-margin), active, paused, &width, &height) != 0 {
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
		return errors.New("linux: cannot protect the local indicator from remote input")
	}
	ind.handle = handle
	ind.refreshLocked()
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
	if ind.stopPoll == nil {
		return nil
	}
	return ind.positionLocked(s, region)
}

func (ind *linuxIndicator) refreshLocked() {
	if ind.handle == nil {
		return
	}
	paused := C.int(0)
	if ind.paused {
		paused = 1
	}
	C.la_lnx_x11_indicator_show_state(ind.handle, paused)
}

func (ind *linuxIndicator) pollLoop(stop <-chan struct{}) {
	ticker := time.NewTicker(80 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-stop:
			return
		case <-ticker.C:
			ind.mu.Lock()
			toggle := ind.onPause
			clicked := ind.stopPoll == stop && ind.handle != nil && C.la_lnx_x11_indicator_poll_click(ind.handle) != 0
			ind.mu.Unlock()
			if clicked && toggle != nil {
				toggle()
			}
		}
	}
}

func (ind *linuxIndicator) SetPaused(paused bool) {
	ind.mu.Lock()
	defer ind.mu.Unlock()
	ind.paused = paused
	ind.refreshLocked()
}

// Linux suspends the session through the banner. X11 still gives a moving
// local pointer temporary priority without changing the session state.
func (*linuxIndicator) SetOnLocalMouseOverride(func()) {}

func (ind *linuxIndicator) Hide() {
	ind.mu.Lock()
	defer ind.mu.Unlock()
	if ind.stopPoll != nil {
		close(ind.stopPoll)
		ind.stopPoll = nil
	}
	ind.onPause = nil
	if ind.handle != nil {
		C.la_lnx_x11_indicator_close(ind.handle)
		ind.handle = nil
	}
}

func (ind *linuxIndicator) Close() { ind.Hide() }
