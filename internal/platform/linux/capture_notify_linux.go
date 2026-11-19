//go:build linux && cgo

package linux

/*
#include "linux_dl.h"
*/
import "C"

import "runtime/cgo"

type linuxCaptureEvents struct {
	ready  chan struct{}
	handle cgo.Handle
}

func (c *linuxCapturer) CaptureEvents() <-chan struct{} {
	s := c.sess
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.wlHandle == nil {
		return nil
	}
	if s.events.handle != 0 {
		return s.events.ready
	}
	ready := make(chan struct{}, 1)
	handle := cgo.NewHandle(ready)
	if C.la_lnx_wayland_notify_events(s.wlHandle, C.uintptr_t(handle)) != 0 {
		handle.Delete()
		return nil
	}
	s.events = linuxCaptureEvents{ready: ready, handle: handle}
	return ready
}

// stopCaptureEvents removes the callback under the native session lock before
// deleting the handle. The channel remains open for any sender shutting down.
func (s *linuxDesktopSession) stopCaptureEvents() {
	if s.events.handle == 0 {
		return
	}
	C.la_lnx_wayland_notify_events(s.wlHandle, 0)
	s.events.handle.Delete()
	s.events = linuxCaptureEvents{}
}

//export letsAssistLinuxCaptureEvent
func letsAssistLinuxCaptureEvent(handle C.uintptr_t) {
	ready := cgo.Handle(handle).Value().(chan struct{})
	select {
	case ready <- struct{}{}:
	default:
	}
}
