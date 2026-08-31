// A C ABI around NetBird's embedded client.
//
// The Object Pascal application cannot call Go, and MsQuic cannot be handed a
// Go net.PacketConn - its public API in 2.5.8 offers no pluggable datapath, so
// the overlay has to be reachable through something MsQuic already speaks.
// That is why the interface here is deliberately narrow: open, start, stop,
// close, plus a place to report what went wrong.
//
// Every string crossing the boundary is copied with C.CString and freed by the
// side that made it. Handles are opaque integers rather than pointers, so a
// stale handle from the Pascal side is a lookup failure rather than a jump
// into freed memory.
package main

/*
#include <stdlib.h>
#include <stdint.h>
*/
import "C"

import (
	"context"
	"fmt"
	"sync"
	"time"
	"unsafe"

	"github.com/netbirdio/netbird/client/embed"
)

const (
	resultOk             = 0
	resultInvalidArgs    = 1
	resultOpenFailed     = 2
	resultUnknownHandle  = 3
	resultStartFailed    = 4
	resultStopFailed     = 5
	resultAlreadyStarted = 6
)

type instance struct {
	client  *embed.Client
	started bool
}

var (
	registryLock sync.Mutex
	registry     = map[uint64]*instance{}
	nextHandle   uint64

	failureLock sync.Mutex
	lastFailure string
)

func recordFailure(err error) {
	failureLock.Lock()
	defer failureLock.Unlock()
	if err == nil {
		lastFailure = ""
		return
	}
	lastFailure = err.Error()
}

// la_netbird_last_error returns the most recent failure text, or an empty
// string. The caller frees it with la_netbird_string_free.
//
//export la_netbird_last_error
func la_netbird_last_error() *C.char {
	failureLock.Lock()
	defer failureLock.Unlock()
	return C.CString(lastFailure)
}

//export la_netbird_string_free
func la_netbird_string_free(value *C.char) {
	if value != nil {
		C.free(unsafe.Pointer(value))
	}
}

// la_netbird_version reports the bridge's own build identity, which is enough
// for the Pascal side to prove it loaded the library it expected.
//
//export la_netbird_version
func la_netbird_version() *C.char {
	return C.CString("letsassist-netbird-bridge/0.1")
}

// la_netbird_open builds an embedded client without starting it. Userspace
// networking is NetBird's default, so this needs no TUN device and no
// administrator rights; NoUserspace is deliberately left alone.
//
//export la_netbird_open
func la_netbird_open(deviceName, setupKey, managementURL, statePath *C.char, handle *C.uint64_t) C.int {
	if handle == nil {
		return resultInvalidArgs
	}
	*handle = 0

	opts := embed.Options{
		DeviceName:    C.GoString(deviceName),
		SetupKey:      C.GoString(setupKey),
		ManagementURL: C.GoString(managementURL),
		StatePath:     C.GoString(statePath),
	}
	if opts.DeviceName == "" {
		recordFailure(fmt.Errorf("device name is required"))
		return resultInvalidArgs
	}

	client, err := embed.New(opts)
	if err != nil {
		recordFailure(err)
		return resultOpenFailed
	}

	registryLock.Lock()
	defer registryLock.Unlock()
	nextHandle++
	registry[nextHandle] = &instance{client: client}
	*handle = C.uint64_t(nextHandle)
	recordFailure(nil)
	return resultOk
}

func lookup(handle C.uint64_t) *instance {
	registryLock.Lock()
	defer registryLock.Unlock()
	return registry[uint64(handle)]
}

// la_netbird_start joins the overlay. This is the first call that needs a real
// setup key and therefore a real account.
//
//export la_netbird_start
func la_netbird_start(handle C.uint64_t, timeoutSeconds C.int) C.int {
	found := lookup(handle)
	if found == nil {
		return resultUnknownHandle
	}
	if found.started {
		return resultAlreadyStarted
	}
	seconds := int(timeoutSeconds)
	if seconds <= 0 {
		seconds = 30
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(seconds)*time.Second)
	defer cancel()
	if err := found.client.Start(ctx); err != nil {
		recordFailure(err)
		return resultStartFailed
	}
	found.started = true
	recordFailure(nil)
	return resultOk
}

//export la_netbird_stop
func la_netbird_stop(handle C.uint64_t, timeoutSeconds C.int) C.int {
	found := lookup(handle)
	if found == nil {
		return resultUnknownHandle
	}
	if !found.started {
		return resultOk
	}
	seconds := int(timeoutSeconds)
	if seconds <= 0 {
		seconds = 10
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(seconds)*time.Second)
	defer cancel()
	if err := found.client.Stop(ctx); err != nil {
		recordFailure(err)
		return resultStopFailed
	}
	found.started = false
	recordFailure(nil)
	return resultOk
}

//export la_netbird_close
func la_netbird_close(handle C.uint64_t) C.int {
	registryLock.Lock()
	defer registryLock.Unlock()
	if _, ok := registry[uint64(handle)]; !ok {
		return resultUnknownHandle
	}
	delete(registry, uint64(handle))
	return resultOk
}

func main() {}
