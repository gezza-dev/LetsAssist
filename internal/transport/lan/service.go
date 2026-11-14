package lan

import (
	"context"
	"errors"
	"net"
	"strings"
	"sync"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/crypto"
)

// Service runs background UDP port 45829 LA-LAN1 presence rounds and LA-ID1
// 12-digit Device ID broadcasts/responses.
type Service struct {
	disc *Discovery
	id   *IdentityResponder

	mu       sync.Mutex
	conn     *net.UDPConn
	cancel   context.CancelFunc
	wg       sync.WaitGroup
	onStatus func(available bool)
}

// NewService creates a combined LAN presence and identity lookup service.
func NewService(identity crypto.DeviceKeyIdentity, tlsCertHash [32]byte, quicPort uint16, onStatus func(bool)) (*Service, error) {
	disc, err := NewDiscovery()
	if err != nil {
		return nil, err
	}
	return &Service{
		disc:     disc,
		id:       NewIdentityResponder(identity, tlsCertHash, quicPort),
		onStatus: onStatus,
	}, nil
}

// Start binds UDP :45829 and begins periodic 5-second LA-LAN1 rounds.
func (s *Service) Start(parent context.Context) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.conn != nil {
		return nil
	}
	conn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4zero, Port: DiscoveryPort})
	if err != nil {
		return err
	}
	ctx, cancel := context.WithCancel(parent)
	s.conn = conn
	s.cancel = cancel
	s.wg.Add(2)
	go s.readLoop(ctx, conn)
	go s.roundLoop(ctx, conn)
	return nil
}

func (s *Service) Available() bool {
	return s.disc.Available(time.Now())
}

func (s *Service) SetQUICPort(port uint16) {
	s.id.SetListenPort(port)
}

// LookupDeviceID broadcasts LA-ID1|Q|<12digits>|<nonce> across active physical subnets
// and waits up to 1.8s for a cryptographically verified peer reply.
func (s *Service) LookupDeviceID(ctx context.Context, deviceID string) (LookupResult, error) {
	s.mu.Lock()
	conn := s.conn
	s.mu.Unlock()
	if conn == nil {
		return LookupResult{}, errors.New("LAN service not running")
	}

	now := time.Now()
	query, err := s.id.BeginLookup(deviceID, now)
	if err != nil {
		return LookupResult{}, err
	}
	defer s.id.CancelLookup()

	subnets := ActivePhysicalSubnets()
	if len(subnets) == 0 {
		return LookupResult{}, errors.New("no active physical LAN subnets")
	}

	sendBroadcast := func() {
		payload := []byte(query)
		for _, sub := range subnets {
			_, _ = conn.WriteToUDP(payload, &net.UDPAddr{IP: sub.BroadcastAddr(), Port: DiscoveryPort})
		}
		_, _ = conn.WriteToUDP(payload, &net.UDPAddr{IP: net.IPv4bcast, Port: DiscoveryPort})
	}
	sendBroadcast()

	retryTicker := time.NewTicker(450 * time.Millisecond)
	defer retryTicker.Stop()
	pollTicker := time.NewTicker(20 * time.Millisecond)
	defer pollTicker.Stop()

	for {
		if res, ok := s.id.Found(); ok {
			return res, nil
		}
		if !s.id.Pending(time.Now()) {
			return LookupResult{}, errors.New("device ID not found on local network")
		}
		select {
		case <-ctx.Done():
			return LookupResult{}, ctx.Err()
		case <-retryTicker.C:
			sendBroadcast()
		case <-pollTicker.C:
		}
	}
}

func (s *Service) Close() error {
	s.mu.Lock()
	cancel := s.cancel
	conn := s.conn
	s.cancel = nil
	s.conn = nil
	s.mu.Unlock()

	if cancel != nil {
		cancel()
	}
	if conn != nil {
		_ = conn.Close()
	}
	s.wg.Wait()
	return nil
}

func (s *Service) roundLoop(ctx context.Context, conn *net.UDPConn) {
	defer s.wg.Done()
	lastAvail := false

	broadcastHello := func() {
		subnets := ActivePhysicalSubnets()
		pkt, err := s.disc.BeginRound(subnets)
		if err == nil && len(subnets) > 0 {
			raw := []byte(pkt)
			for _, sub := range subnets {
				_, _ = conn.WriteToUDP(raw, &net.UDPAddr{IP: sub.BroadcastAddr(), Port: DiscoveryPort})
			}
		}
		avail := s.disc.Available(time.Now())
		if avail != lastAvail {
			lastAvail = avail
			if s.onStatus != nil {
				s.onStatus(avail)
			}
		}
	}

	broadcastHello()
	ticker := time.NewTicker(DiscoveryInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			broadcastHello()
		}
	}
}

func (s *Service) readLoop(ctx context.Context, conn *net.UDPConn) {
	defer s.wg.Done()
	buf := make([]byte, 1024)
	for {
		n, from, err := conn.ReadFromUDP(buf)
		if err != nil {
			if ctx.Err() != nil || errors.Is(err, net.ErrClosed) {
				return
			}
			continue
		}
		if from == nil || from.Port != DiscoveryPort {
			continue
		}
		peerU32, ok := IPv4ToUint32(from.IP)
		if !ok {
			continue
		}
		packet := strings.TrimRight(string(buf[:n]), "\r\n")
		now := time.Now()
		var reply string
		if strings.HasPrefix(packet, LanIDPrefix) {
			if !IsLocalLanPeer(ActivePhysicalSubnets(), peerU32) {
				continue
			}
			reply = s.id.Receive(peerU32, packet, now)
		} else {
			wasAvail := s.disc.Available(now)
			reply = s.disc.Receive(peerU32, packet, now)
			nowAvail := s.disc.Available(now)
			if !wasAvail && nowAvail && s.onStatus != nil {
				s.onStatus(true)
			}
		}
		if reply != "" {
			_, _ = conn.WriteToUDP([]byte(reply), &net.UDPAddr{IP: from.IP, Port: DiscoveryPort})
		}
	}
}
