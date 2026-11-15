package darwin

/*
#include <stdint.h>
#include <stdlib.h>
uint64_t la_mac_pasteboard_sequence(const char *name);
int la_mac_pasteboard_read(const char *name, uint64_t *revision, void **bytes, size_t *size, size_t limit);
uint64_t la_mac_pasteboard_write(const char *name, const void *bytes, size_t size);
int la_mac_pasteboard_clear_if(const char *name, const void *bytes, size_t size, uint64_t revision);
*/
import "C"

import (
	"sync"
	"unsafe"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

type macTextClipboard struct {
	mu       sync.Mutex
	name     *byte // nil selects the system pasteboard.
	lastRead uint64
}

func (c *macTextClipboard) nativeName() *C.char { return (*C.char)(unsafe.Pointer(c.name)) }

func (c *macTextClipboard) Sequence() uint64 {
	return uint64(C.la_mac_pasteboard_sequence(c.nativeName()))
}

func (c *macTextClipboard) ReadText() (string, uint64, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	var revision C.uint64_t
	var data unsafe.Pointer
	var size C.size_t
	result := C.la_mac_pasteboard_read(c.nativeName(), &revision, &data, &size, protocol.MaxClipboardTextSize)
	if result < 0 {
		return "", c.lastRead, false
	}
	c.lastRead = uint64(revision)
	if result == 0 {
		return "", c.lastRead, false
	}
	defer C.free(data)
	return C.GoStringN((*C.char)(data), C.int(size)), c.lastRead, true
}

func (c *macTextClipboard) WriteText(text string) uint64 {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.lastRead = uint64(C.la_mac_pasteboard_write(c.nativeName(), unsafe.Pointer(unsafe.StringData(text)), C.size_t(len(text))))
	return c.lastRead
}

func (c *macTextClipboard) ClearIfUnchanged(expected string, revision uint64) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return C.la_mac_pasteboard_clear_if(c.nativeName(), unsafe.Pointer(unsafe.StringData(expected)), C.size_t(len(expected)), C.uint64_t(revision)) != 0
}
