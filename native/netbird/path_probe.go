package main

import (
	"bytes"
	"crypto/rand"
	"net"
	"sync"
	"time"
)

// A full-sized QUIC Initial-like payload verifies both directions and MTU.
// It grants no session access; QUIC/TLS and OPAQUE still authenticate the peer.
const probeSize = 1200

var probeMagic = []byte("LetsAssistPathV1!")

type pathProbe struct {
	mu        sync.Mutex
	request   []byte
	confirmed bool
}

func (p *pathProbe) init() error {
	p.request = make([]byte, probeSize)
	if _, err := rand.Read(p.request); err != nil {
		return err
	}
	copy(p.request, probeMagic)
	p.request[len(probeMagic)] = 0
	return nil
}
func (p *pathProbe) ready() bool { p.mu.Lock(); defer p.mu.Unlock(); return p.confirmed }
func (p *pathProbe) accept(packet []byte) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if len(p.request) == probeSize && len(packet) == probeSize && packet[len(probeMagic)] == 1 && bytes.Equal(packet[:len(probeMagic)], probeMagic) && bytes.Equal(packet[len(probeMagic)+1:], p.request[len(probeMagic)+1:]) {
		p.confirmed = true
	}
}
func (r *relay) handleProbe(packet []byte, from net.Addr) bool {
	if len(packet) != probeSize || !bytes.Equal(packet[:len(probeMagic)], probeMagic) {
		return false
	}
	// Never learn/replace a traffic destination from a probe.
	r.targetLock.Lock()
	target := r.overlayTarget
	r.targetLock.Unlock()
	if r.overlayFixed {
		if target != nil && from.String() == target.String() {
			r.probe.accept(packet)
		}
	} else if r.localFixed && packet[len(probeMagic)] == 0 && (target == nil || target.String() == from.String()) {
		packet[len(probeMagic)] = 1
		_, _ = r.overlay.WriteTo(packet, from)
	}
	return true
}
func (r *relay) probePath() {
	defer r.done.Done()
	ticker := time.NewTicker(500 * time.Millisecond)
	defer ticker.Stop()
	for attempt := 0; attempt < 60; attempt++ {
		if r.probe.ready() {
			return
		}
		select {
		case <-r.probeStop:
			return
		default:
		}
		// Target is fixed for this relay; stop closes the socket to unblock writes.
		_, _ = r.overlay.WriteTo(r.probe.request, r.overlayTarget)
		select {
		case <-r.probeStop:
			return
		case <-ticker.C:
		}
	}
}
