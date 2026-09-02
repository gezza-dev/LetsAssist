package main

// The relay is the one piece of the bridge that can be proved without a
// NetBird account: nothing in it knows that the far socket is on an overlay.
// Standing an ordinary UDP socket in for the overlay exercises the whole of
// it - both directions, the learned targets, and the size limit - for free.

import (
	"bytes"
	"net"
	"testing"
	"time"
)

func mustListen(t *testing.T) *net.UDPConn {
	t.Helper()
	conn, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatalf("could not open a socket: %v", err)
	}
	return conn
}

func mustRead(t *testing.T, conn *net.UDPConn) ([]byte, *net.UDPAddr) {
	t.Helper()
	if err := conn.SetReadDeadline(time.Now().Add(3 * time.Second)); err != nil {
		t.Fatalf("could not set a deadline: %v", err)
	}
	buffer := make([]byte, 4096)
	read, from, err := conn.ReadFromUDP(buffer)
	if err != nil {
		t.Fatalf("nothing arrived: %v", err)
	}
	return buffer[:read], from
}

// The technician's arrangement: the overlay peer is known, and where MsQuic
// calls from is learned.
func TestRelayCarriesBothWays(t *testing.T) {
	peer := mustListen(t)
	defer peer.Close()
	quic := mustListen(t)
	defer quic.Close()

	built := &relay{
		local:         mustListen(t),
		overlay:       mustListen(t),
		overlayTarget: peer.LocalAddr(),
		overlayFixed:  true,
	}
	built.done.Add(2)
	go built.localToOverlay()
	go built.overlayToLocal()
	defer built.stop()

	if _, err := quic.WriteToUDP([]byte("handshake"), built.local.LocalAddr().(*net.UDPAddr)); err != nil {
		t.Fatalf("could not send: %v", err)
	}
	carried, from := mustRead(t, peer)
	if string(carried) != "handshake" {
		t.Fatalf("the peer received %q", carried)
	}
	if from.String() != built.overlay.LocalAddr().String() {
		t.Fatalf("the peer heard from %s, not from the relay's overlay socket", from)
	}

	// Only now, having seen a packet from MsQuic, can the relay answer it.
	if _, err := peer.WriteToUDP([]byte("answer"), built.overlay.LocalAddr().(*net.UDPAddr)); err != nil {
		t.Fatalf("the peer could not answer: %v", err)
	}
	carried, from = mustRead(t, quic)
	if string(carried) != "answer" {
		t.Fatalf("MsQuic received %q", carried)
	}
	if from.String() != built.local.LocalAddr().String() {
		t.Fatalf("MsQuic heard from %s, not from the relay", from)
	}
}

// The assisted machine's arrangement, the mirror image: its own MsQuic
// listener is known, and who reached it over the overlay is learned.
func TestRelayLearnsTheOverlayPeer(t *testing.T) {
	quic := mustListen(t)
	defer quic.Close()
	peer := mustListen(t)
	defer peer.Close()

	built := &relay{
		local:       mustListen(t),
		overlay:     mustListen(t),
		localTarget: quic.LocalAddr().(*net.UDPAddr),
		localFixed:  true,
	}
	built.done.Add(2)
	go built.localToOverlay()
	go built.overlayToLocal()
	defer built.stop()

	if _, err := peer.WriteToUDP([]byte("hello"), built.overlay.LocalAddr().(*net.UDPAddr)); err != nil {
		t.Fatalf("the peer could not send: %v", err)
	}
	carried, _ := mustRead(t, quic)
	if string(carried) != "hello" {
		t.Fatalf("MsQuic received %q", carried)
	}

	if _, err := quic.WriteToUDP([]byte("hello back"), built.local.LocalAddr().(*net.UDPAddr)); err != nil {
		t.Fatalf("MsQuic could not answer: %v", err)
	}
	carried, _ = mustRead(t, peer)
	if string(carried) != "hello back" {
		t.Fatalf("the peer received %q", carried)
	}
}

// A datagram too large for WireGuard is dropped here, where it can be counted,
// rather than out on the overlay where it cannot.
func TestRelayDropsOversizedDatagrams(t *testing.T) {
	peer := mustListen(t)
	defer peer.Close()
	quic := mustListen(t)
	defer quic.Close()

	built := &relay{
		local:         mustListen(t),
		overlay:       mustListen(t),
		overlayTarget: peer.LocalAddr(),
		overlayFixed:  true,
	}
	built.done.Add(2)
	go built.localToOverlay()
	go built.overlayToLocal()
	defer built.stop()

	oversized := bytes.Repeat([]byte{0x5A}, relayDatagramLimit+1)
	if _, err := quic.WriteToUDP(oversized, built.local.LocalAddr().(*net.UDPAddr)); err != nil {
		t.Fatalf("could not send: %v", err)
	}
	// Followed by one that fits, so the test does not have to wait out a
	// timeout to conclude the first was dropped.
	if _, err := quic.WriteToUDP([]byte("small"), built.local.LocalAddr().(*net.UDPAddr)); err != nil {
		t.Fatalf("could not send: %v", err)
	}
	carried, _ := mustRead(t, peer)
	if string(carried) != "small" {
		t.Fatalf("the oversized datagram crossed: %d bytes arrived", len(carried))
	}

	built.countLock.Lock()
	dropped, toOverlay := built.dropped, built.toOverlay
	built.countLock.Unlock()
	if dropped != 1 || toOverlay != 1 {
		t.Fatalf("counted %d dropped and %d carried, expected 1 and 1", dropped, toOverlay)
	}
}
