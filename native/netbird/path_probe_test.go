package main

import (
	"net"
	"testing"
	"time"
)

func TestProbeChallenge(t *testing.T) {
	var p pathProbe
	if err := p.init(); err != nil {
		t.Fatal(err)
	}
	reply := append([]byte(nil), p.request...)
	p.accept(reply)
	if p.ready() {
		t.Fatal("request accepted")
	}
	reply[len(probeMagic)] = 1
	reply[100] ^= 1
	p.accept(reply)
	if p.ready() {
		t.Fatal("wrong challenge accepted")
	}
	reply[100] ^= 1
	p.accept(reply)
	if !p.ready() {
		t.Fatal("valid challenge rejected")
	}
	var fresh pathProbe
	_ = fresh.init()
	fresh.accept(reply)
	if fresh.ready() {
		t.Fatal("old relay reply accepted")
	}
}
func udpSocket(t *testing.T) *net.UDPConn {
	t.Helper()
	s, e := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if e != nil {
		t.Fatal(e)
	}
	return s
}
func TestProbeRoundTripAndIsolation(t *testing.T) {
	a := &relay{local: udpSocket(t), overlay: udpSocket(t), overlayFixed: true, probeStop: make(chan struct{})}
	b := &relay{local: udpSocket(t), overlay: udpSocket(t), localFixed: true}
	a.overlayTarget = b.overlay.LocalAddr()
	b.localTarget = b.local.LocalAddr().(*net.UDPAddr)
	_ = a.probe.init()
	// A reply from a different source must not confirm or retarget the relay.
	reply := append([]byte(nil), a.probe.request...)
	reply[len(probeMagic)] = 1
	a.handleProbe(reply, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 1})
	if a.probe.ready() {
		t.Fatal("foreign source accepted")
	}
	a.done.Add(2)
	b.done.Add(1)
	go a.overlayToLocal()
	go a.probePath()
	defer a.stop()
	// Lose the first request, as during a relay reconnect: the next probe
	// must recover without opening another socket or starting QUIC.
	_ = b.overlay.SetReadDeadline(time.Now().Add(time.Second))
	_, _, err := b.overlay.ReadFrom(make([]byte, 1500))
	_ = b.overlay.SetReadDeadline(time.Time{})
	go b.overlayToLocal()
	defer b.stop()
	if err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(2 * time.Second)
	for !a.probe.ready() && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if !a.probe.ready() {
		t.Fatal("round trip not confirmed")
	}
	b.targetLock.Lock()
	learned := b.overlayTarget
	b.targetLock.Unlock()
	if learned != nil {
		t.Fatal("probe learned traffic target")
	}
	b.countLock.Lock()
	forwarded := b.fromOverlay
	b.countLock.Unlock()
	if forwarded != 0 {
		t.Fatal("probe forwarded to QUIC")
	}
}
func TestProbeCancellation(t *testing.T) {
	r := &relay{local: udpSocket(t), overlay: udpSocket(t), overlayFixed: true, overlayTarget: &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 1}, probeStop: make(chan struct{})}
	_ = r.probe.init()
	r.done.Add(1)
	go r.probePath()
	done := make(chan struct{})
	go func() { r.stop(); close(done) }()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("probe did not cancel")
	}
	if r.probe.ready() {
		t.Fatal("unanswered probe ready")
	}
}
