package linux

/*
#include "linux_dl.h"
*/
import "C"

import (
	"unsafe"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/session"
)

// ReceiverClipboard shares the compositor clipboard through the same portal
// grant that the assisted desktop uses for capture and input.
func (p *Provider) ReceiverClipboard() session.ClipboardSync {
	if !isWaylandPreferred() {
		return nil
	}
	return &waylandClipboard{provider: p}
}

type waylandClipboard struct {
	provider *Provider
}

// Holding Provider.mu keeps the portal session alive without taking the frame
// capture lock while the clipboard portal answers a D-Bus call.
func (c *waylandClipboard) handleLocked() unsafe.Pointer {
	if s := c.provider.sharedCap; s != nil {
		return s.wlHandle
	}
	return nil
}

func (c *waylandClipboard) Sequence() uint64 {
	c.provider.mu.Lock()
	defer c.provider.mu.Unlock()
	if handle := c.handleLocked(); handle != nil {
		return uint64(C.la_lnx_wayland_clipboard_sequence(handle))
	}
	return 0
}

func (c *waylandClipboard) ReadText() (string, uint64, bool) {
	c.provider.mu.Lock()
	defer c.provider.mu.Unlock()
	handle := c.handleLocked()
	if handle == nil {
		return "", 0, false
	}
	var buf [protocol.MaxClipboardTextSize]C.char
	var size C.uint32_t
	var seq C.uint64_t
	if C.la_lnx_wayland_clipboard_read(handle, &buf[0], C.uint32_t(len(buf)), &size, &seq) != 1 {
		return "", uint64(seq), false
	}
	return C.GoStringN(&buf[0], C.int(size)), uint64(seq), true
}

func (c *waylandClipboard) WriteText(text string) uint64 {
	c.provider.mu.Lock()
	defer c.provider.mu.Unlock()
	handle := c.handleLocked()
	if handle == nil {
		return 0
	}
	var seq C.uint64_t
	if C.la_lnx_wayland_clipboard_write(handle, (*C.char)(unsafe.Pointer(unsafe.StringData(text))), C.uint32_t(len(text)), &seq) != 0 {
		return 0
	}
	return uint64(seq)
}
