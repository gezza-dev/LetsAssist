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
	"strings"
	"sync"
	"time"
	"unsafe"

	"github.com/netbirdio/netbird/client/embed"
	"github.com/netbirdio/netbird/util/letsassistproxy"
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
	resultRelayFailed    = 11
	resultRelayRunning   = 12
)

type instance struct {
	client  *embed.Client
	started bool
	// One packet connection on the overlay, which is all the spike needs to
	// answer whether datagrams cross it at all.
	packets net.PacketConn
	// The loopback relay, when one is running: what lets MsQuic, which can
	// only speak to a real socket, reach a peer on an overlay that has none.
	relay *relay
}

// A relay carries datagrams between a local UDP socket, which MsQuic talks
// to as if it were the peer, and a connection on the overlay, which is the
// peer. It lives entirely in Go so that a packet crosses the Pascal boundary
// zero times on its way through; at a few hundred packets a second that is
// the difference between a relay nobody notices and one that shows up in the
// video queue.
//
// Each side has a target: where to deliver what arrived from the other side.
// A target is either configured or learned from the last packet seen from
// that side, which is what makes one relay serve both ends. The technician's
// end knows the overlay peer and learns where its own MsQuic connected from;
// the assisted end knows its own MsQuic listener and learns who reached it
// over the overlay.
type relay struct {
	local   *net.UDPConn
	overlay net.PacketConn

	targetLock    sync.Mutex
	localTarget   *net.UDPAddr
	overlayTarget net.Addr
	localFixed    bool
	overlayFixed  bool

	toOverlay   uint64
	fromOverlay uint64
	dropped     uint64
	countLock   sync.Mutex
	probe       pathProbe
	probeStop   chan struct{}

	done sync.WaitGroup
}

// Over WireGuard a datagram larger than this does not fit and is dropped, and
// a relay that accepted bigger ones from the loopback side would be the one
// dropping them. MsQuic is told the same figure on the Pascal side.
const relayDatagramLimit = 1280

func (r *relay) count(field *uint64) {
	r.countLock.Lock()
	*field++
	r.countLock.Unlock()
}

func (r *relay) localToOverlay() {
	defer r.done.Done()
	buffer := make([]byte, 65535)
	for {
		read, from, err := r.local.ReadFromUDP(buffer)
		if err != nil {
			return
		}
		r.targetLock.Lock()
		if !r.localFixed {
			r.localTarget = from
		}
		target := r.overlayTarget
		r.targetLock.Unlock()
		if target == nil || read > relayDatagramLimit {
			r.count(&r.dropped)
			continue
		}
		if _, err := r.overlay.WriteTo(buffer[:read], target); err != nil {
			r.count(&r.dropped)
			continue
		}
		r.count(&r.toOverlay)
	}
}

func (r *relay) overlayToLocal() {
	defer r.done.Done()
	buffer := make([]byte, 65535)
	for {
		read, from, err := r.overlay.ReadFrom(buffer)
		if err != nil {
			return
		}
		if r.handleProbe(buffer[:read], from) {
			continue
		}
		r.targetLock.Lock()
		if !r.overlayFixed {
			r.overlayTarget = from
		}
		target := r.localTarget
		r.targetLock.Unlock()
		if target == nil {
			r.count(&r.dropped)
			continue
		}
		if _, err := r.local.WriteToUDP(buffer[:read], target); err != nil {
			r.count(&r.dropped)
			continue
		}
		r.count(&r.fromOverlay)
	}
}

func (r *relay) stop() {
	if r.probeStop != nil {
		close(r.probeStop)
	}
	r.local.Close()
	r.overlay.Close()
	r.done.Wait()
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
	return C.CString("letsassist-netbird-bridge/0.4-proxy-types")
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
	if err := letsassistproxy.ValidateConfiguration(); err != nil {
		recordFailure(err)
		return resultInvalidArgs
	}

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
	if letsassistproxy.Configured() {
		// Readiness is checked before any application datagram is sent.
		// Ensure NetBird opens peer paths eagerly rather than waiting for traffic.
		lazy := false
		opts.LazyConnectionEnabled = &lazy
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

// la_netbird_peers reports how this machine is reaching each peer it knows
// about: directly, or through a relay.
//
// The status line above says a peer exists; it does not say what the path to
// it is, and those are different questions. A session over a relay and a
// session over a hole punched through two NATs look identical from above and
// feel nothing alike, and the loopback relay this bridge runs is present
// either way - so nothing else in the application can tell them apart.
//
// One line per peer, or an empty string when there are none. Relayed is
// NetBird's own word for it; the candidate types say how the direct path was
// found, where there is one: host on the same network, srflx through address
// translation, relay when it gave up.
//
//export la_netbird_peers
func la_netbird_peers(handle C.uint64_t) *C.char {
	found := lookup(handle)
	if found == nil || !found.started {
		return C.CString("")
	}
	status, err := found.client.Status()
	if err != nil {
		recordFailure(err)
		return C.CString("")
	}
	lines := make([]string, 0, len(status.Peers))
	for _, state := range status.Peers {
		path := "direct"
		if state.Relayed {
			path = "relayed"
		}
		candidates := fmt.Sprintf("%s/%s", state.LocalIceCandidateType,
			state.RemoteIceCandidateType)
		if state.LocalIceCandidateType == "" &&
			state.RemoteIceCandidateType == "" {
			candidates = "none"
		}
		// The relay address is reported differently depending on whether it is
		// carrying anything. NetBird keeps a relay connection alive beside a
		// direct path, as the way back if the direct one dies, so printing its
		// address next to a direct path reads as though the traffic were going
		// through it. Only Relayed says that, and it is the word this line
		// leads with.
		relay := "standby-relay=" + relayOrNone(state.RelayServerAddress)
		if state.Relayed {
			relay = "via=" + relayOrNone(state.RelayServerAddress)
		}
		lines = append(lines, fmt.Sprintf(
			"ip=%s status=%s path=%s candidates=%s latency-ms=%d %s "+
				"tx=%d rx=%d",
			state.IP, state.ConnStatus.String(), path, candidates,
			state.Latency.Milliseconds(), relay,
			state.BytesTx, state.BytesRx))
	}
	return C.CString(strings.Join(lines, "\n"))
}

func relayOrNone(address string) string {
	if address == "" {
		return "none"
	}
	return address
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

// la_netbird_relay_start opens the loopback relay, the piece that lets MsQuic
// reach a peer it cannot address.
//
// localBind is the address the relay listens on for MsQuic, normally
// "127.0.0.1:0" so the port is chosen by the system and reported back in
// boundPort. localTarget is where datagrams from the overlay are delivered:
// the assisted machine sets it to its own MsQuic listener, the technician's
// leaves it empty so that the relay learns it from the first packet MsQuic
// sends.
//
// overlayBind is the address on the overlay, ":45820" where the peer must be
// found by others and ":0" where it does the finding. overlayTarget is the
// peer on the overlay: the technician sets it, the assisted machine leaves it
// empty and learns it.
//
// One end always knows its target and the other always learns it, in both
// directions - which is why a single relay serves both roles.
//
//export la_netbird_relay_start
func la_netbird_relay_start(handle C.uint64_t, localBind, localTarget, overlayBind, overlayTarget *C.char, boundPort *C.int) C.int {
	found := lookup(handle)
	if found == nil {
		return resultUnknownHandle
	}
	if !found.started {
		return resultNotStarted
	}
	if found.relay != nil {
		return resultRelayRunning
	}
	if boundPort == nil {
		return resultInvalidArgs
	}
	*boundPort = 0

	localAddr, err := net.ResolveUDPAddr("udp", C.GoString(localBind))
	if err != nil {
		recordFailure(err)
		return resultInvalidArgs
	}
	built := &relay{}
	if text := C.GoString(localTarget); text != "" {
		target, err := net.ResolveUDPAddr("udp", text)
		if err != nil {
			recordFailure(err)
			return resultInvalidArgs
		}
		built.localTarget = target
		built.localFixed = true
	}
	if text := C.GoString(overlayTarget); text != "" {
		target, err := net.ResolveUDPAddr("udp", text)
		if err != nil {
			recordFailure(err)
			return resultInvalidArgs
		}
		built.overlayTarget = target
		built.overlayFixed = true
	}

	local, err := net.ListenUDP("udp", localAddr)
	if err != nil {
		recordFailure(err)
		return resultRelayFailed
	}
	overlay, err := found.client.ListenUDP(C.GoString(overlayBind))
	if err != nil {
		local.Close()
		recordFailure(err)
		return resultRelayFailed
	}
	built.local = local
	built.overlay = overlay

	bound, ok := local.LocalAddr().(*net.UDPAddr)
	if !ok {
		local.Close()
		overlay.Close()
		recordFailure(fmt.Errorf("the relay's local socket has no UDP address"))
		return resultRelayFailed
	}
	*boundPort = C.int(bound.Port)
	if built.overlayFixed && letsassistproxy.Configured() {
		if err := built.probe.init(); err != nil {
			local.Close()
			overlay.Close()
			recordFailure(err)
			return resultRelayFailed
		}
		built.probeStop = make(chan struct{})
	}

	built.done.Add(2)
	go built.localToOverlay()
	go built.overlayToLocal()
	if built.probeStop != nil {
		built.done.Add(1)
		go built.probePath()
	}
	found.relay = built
	recordFailure(nil)
	return resultOk
}

// la_netbird_relay_stats reports what the relay has carried, which is the only
// way to tell a silent overlay from a silent MsQuic. The caller frees it.
//
//export la_netbird_relay_stats
func la_netbird_relay_stats(handle C.uint64_t) *C.char {
	found := lookup(handle)
	if found == nil || found.relay == nil {
		return C.CString("")
	}
	r := found.relay
	r.countLock.Lock()
	toOverlay, fromOverlay, dropped := r.toOverlay, r.fromOverlay, r.dropped
	r.countLock.Unlock()
	r.targetLock.Lock()
	localTarget, overlayTarget := "none", "none"
	if r.localTarget != nil {
		localTarget = r.localTarget.String()
	}
	if r.overlayTarget != nil {
		overlayTarget = r.overlayTarget.String()
	}
	r.targetLock.Unlock()
	return C.CString(fmt.Sprintf(
		"local=%s overlay=%s to-overlay=%d from-overlay=%d dropped=%d local-peer=%s overlay-peer=%s probe-ready=%t",
		r.local.LocalAddr().String(), r.overlay.LocalAddr().String(),
		toOverlay, fromOverlay, dropped, localTarget, overlayTarget, r.probe.ready()))
}

//export la_netbird_relay_stop
func la_netbird_relay_stop(handle C.uint64_t) C.int {
	found := lookup(handle)
	if found == nil {
		return resultUnknownHandle
	}
	if found.relay == nil {
		return resultOk
	}
	found.relay.stop()
	found.relay = nil
	recordFailure(nil)
	return resultOk
}

//export la_netbird_close
func la_netbird_close(handle C.uint64_t) C.int {
	registryLock.Lock()
	defer registryLock.Unlock()
	found, ok := registry[uint64(handle)]
	if !ok {
		return resultUnknownHandle
	}
	if found.relay != nil {
		found.relay.stop()
		found.relay = nil
	}
	if found.packets != nil {
		found.packets.Close()
		found.packets = nil
	}
	delete(registry, uint64(handle))
	return resultOk
}

func main() {}
