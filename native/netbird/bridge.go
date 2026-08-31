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
	"net"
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
	resultNotStarted     = 7
	resultListenFailed   = 8
	resultSendFailed     = 9
	resultReceiveFailed  = 10
)

type instance struct {
	client  *embed.Client
	started bool
	// One packet connection on the overlay, which is all the spike needs to
	// answer whether datagrams cross it at all.
	packets net.PacketConn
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
func la_netbird_open(deviceName, setupKey, managementURL, configPath, statePath *C.char, handle *C.uint64_t) C.int {
	if handle == nil {
		return resultInvalidArgs
	}
	*handle = 0

	// ConfigPath is what makes an enrolment persistent: NetBird's own comment
	// says the config is held in memory and not persisted when it is empty,
	// and the config is where the WireGuard identity lives. Without it every
	// run generates a new key, registers as a new peer, and spends another use
	// of the setup key - which is also why a technician's persistent
	// enrolment, the thing that avoids paying for a join at the start of every
	// session, is impossible unless this is set.
	opts := embed.Options{
		DeviceName:    C.GoString(deviceName),
		SetupKey:      C.GoString(setupKey),
		ManagementURL: C.GoString(managementURL),
		ConfigPath:    C.GoString(configPath),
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

// la_netbird_status reports the address this peer was given on the overlay and
// how many other peers it can see, which together are what proves an
// enrolment actually happened. The caller frees the string.
//
//export la_netbird_status
func la_netbird_status(handle C.uint64_t) *C.char {
	found := lookup(handle)
	if found == nil || !found.started {
		return C.CString("")
	}
	status, err := found.client.Status()
	if err != nil {
		recordFailure(err)
		return C.CString("")
	}
	return C.CString(fmt.Sprintf("ip=%s fqdn=%s peers=%d management=%t signal=%t",
		status.LocalPeerState.IP, status.LocalPeerState.FQDN,
		len(status.Peers), status.ManagementState.Connected,
		status.SignalState.Connected))
}

// la_netbird_listen opens a UDP socket on the overlay. This is the call the
// whole embedded design rests on: MsQuic cannot be handed the net.PacketConn
// it returns - the public MsQuic API in 2.5.8 has no pluggable datapath - so
// what matters here is only that datagrams cross the overlay at all. How they
// then reach MsQuic is the loopback relay, and a later phase.
//
//export la_netbird_listen
func la_netbird_listen(handle C.uint64_t, address *C.char) C.int {
	found := lookup(handle)
	if found == nil {
		return resultUnknownHandle
	}
	if !found.started {
		return resultNotStarted
	}
	packets, err := found.client.ListenUDP(C.GoString(address))
	if err != nil {
		recordFailure(err)
		return resultListenFailed
	}
	found.packets = packets
	recordFailure(nil)
	return resultOk
}

//export la_netbird_send
func la_netbird_send(handle C.uint64_t, target *C.char, payload *C.char) C.int {
	found := lookup(handle)
	if found == nil {
		return resultUnknownHandle
	}
	if found.packets == nil {
		return resultNotStarted
	}
	addr, err := net.ResolveUDPAddr("udp", C.GoString(target))
	if err != nil {
		recordFailure(err)
		return resultSendFailed
	}
	if _, err := found.packets.WriteTo([]byte(C.GoString(payload)), addr); err != nil {
		recordFailure(err)
		return resultSendFailed
	}
	recordFailure(nil)
	return resultOk
}

// la_netbird_receive waits for one datagram and returns "sender|payload", or
// an empty string on timeout. The caller frees it.
//
//export la_netbird_receive
func la_netbird_receive(handle C.uint64_t, timeoutSeconds C.int) *C.char {
	found := lookup(handle)
	if found == nil || found.packets == nil {
		return C.CString("")
	}
	seconds := int(timeoutSeconds)
	if seconds <= 0 {
		seconds = 10
	}
	if err := found.packets.SetReadDeadline(time.Now().Add(time.Duration(seconds) * time.Second)); err != nil {
		recordFailure(err)
		return C.CString("")
	}
	buffer := make([]byte, 2048)
	read, sender, err := found.packets.ReadFrom(buffer)
	if err != nil {
		recordFailure(err)
		return C.CString("")
	}
	recordFailure(nil)
	return C.CString(fmt.Sprintf("%s|%s", sender.String(), string(buffer[:read])))
}

//export la_netbird_close
func la_netbird_close(handle C.uint64_t) C.int {
	registryLock.Lock()
	defer registryLock.Unlock()
	found, ok := registry[uint64(handle)]
	if !ok {
		return resultUnknownHandle
	}
	if found.packets != nil {
		found.packets.Close()
		found.packets = nil
	}
	delete(registry, uint64(handle))
	return resultOk
}

func main() {}
