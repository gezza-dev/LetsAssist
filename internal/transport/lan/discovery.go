// Package lan implements LetsAssist's local-network presence discovery (LA-LAN1)
// and Ed25519-signed 12-digit Device ID resolution (LA-ID1) on UDP port 45829,
// with 100% wire compatibility with LetsAssist 1.0.0.
package lan

import (
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"net"
	"runtime"
	"strings"
	"sync"
	"time"
)

const (
	DiscoveryPort     = 45829
	DiscoveryInterval = 5 * time.Second
	DiscoveryExpiry   = 12 * time.Second
	MaxDiscoveryBytes = 112
	maxPendingPeers   = 64
	maxRoundRequests  = 64
)

// Subnet describes an IPv4 interface address and mask in host/uint32 order.
type Subnet struct {
	Address uint32
	Mask    uint32
}

// BroadcastAddr returns the directed subnet broadcast IPv4 address.
func (s Subnet) BroadcastAddr() net.IP {
	bcast := s.Address | ^s.Mask
	var ip [4]byte
	binary.BigEndian.PutUint32(ip[:], bcast)
	return net.IPv4(ip[0], ip[1], ip[2], ip[3])
}

// IPv4ToUint32 converts an IPv4 net.IP to big-endian uint32.
func IPv4ToUint32(ip net.IP) (uint32, bool) {
	v4 := ip.To4()
	if v4 == nil {
		return 0, false
	}
	return binary.BigEndian.Uint32(v4), true
}

// Uint32ToIPv4 converts a big-endian uint32 back to net.IP.
func Uint32ToIPv4(addr uint32) net.IP {
	var b [4]byte
	binary.BigEndian.PutUint32(b[:], addr)
	return net.IPv4(b[0], b[1], b[2], b[3])
}

// IsLocalLanPeer returns true when peerAddr belongs to one of subnets without
// matching any local interface IP, subnet network address, or broadcast address.
func IsLocalLanPeer(subnets []Subnet, peerAddr uint32) bool {
	for _, s := range subnets {
		if peerAddr == s.Address {
			return false
		}
	}
	for _, s := range subnets {
		if s.Mask != 0 &&
			(peerAddr&s.Mask) == (s.Address&s.Mask) &&
			(peerAddr & ^s.Mask) != 0 &&
			(peerAddr|s.Mask) != 0xFFFFFFFF {
			return true
		}
	}
	return false
}

// ActivePhysicalSubnets enumerates active, non-loopback, non-VPN/virtual IPv4 subnets.
// IsPhysicalLANInterface reports whether iface is an active physical LAN interface.
func IsPhysicalLANInterface(iface net.Interface) bool {
	if iface.Flags&net.FlagUp == 0 ||
		iface.Flags&net.FlagBroadcast == 0 ||
		iface.Flags&net.FlagLoopback != 0 ||
		iface.Flags&net.FlagPointToPoint != 0 ||
		isVirtualOrTunnelInterface(iface.Name) {
		return false
	}
	if runtime.GOOS == "darwin" {
		lower := strings.ToLower(iface.Name)
		return strings.HasPrefix(lower, "en") || strings.HasPrefix(lower, "bridge")
	}
	return true
}

func ActivePhysicalSubnets() []Subnet {
	ifaces, err := net.Interfaces()
	if err != nil {
		return nil
	}
	var out []Subnet
	for _, iface := range ifaces {
		if !IsPhysicalLANInterface(iface) {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			ipNet, ok := a.(*net.IPNet)
			if !ok || ipNet.IP == nil {
				continue
			}
			addrU32, ok := IPv4ToUint32(ipNet.IP)
			if !ok || len(ipNet.Mask) != 4 {
				continue
			}
			if ipNet.IP.IsLoopback() || ipNet.IP.IsLinkLocalUnicast() {
				continue
			}
			maskU32 := binary.BigEndian.Uint32(ipNet.Mask)
			if maskU32 == 0 || maskU32 == 0xFFFFFFFF {
				continue
			}
			out = append(out, Subnet{Address: addrU32, Mask: maskU32})
		}
	}
	return out
}

func isVirtualOrTunnelInterface(name string) bool {
	lower := strings.ToLower(name)
	for _, prefix := range []string{
		"utun", "tun", "tap", "wg", "tailscale", "netbird", "wt",
		"docker", "veth", "br-", "virbr", "vmnet", "vboxnet", "zt",
	} {
		if strings.HasPrefix(lower, prefix) {
			return true
		}
	}
	return false
}

func newUpperToken32() (string, error) {
	var raw [16]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", err
	}
	return strings.ToUpper(hex.EncodeToString(raw[:])), nil
}

func isValidUpperToken32(s string) bool {
	if len(s) != 32 {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !((c >= '0' && c <= '9') || (c >= 'A' && c <= 'F')) {
			return false
		}
	}
	return true
}

type pendingPeer struct {
	addr     uint32
	identity string
}

// Discovery implements the LA-LAN1 3-step challenge-response presence state machine.
type Discovery struct {
	mu             sync.Mutex
	identity       string
	challenge      string
	subnets        []Subnet
	confirmedUntil time.Time
	requests       int
	pending        []pendingPeer
}

// NewDiscovery creates a new LA-LAN1 presence detector with a random 32-char uppercase token.
func NewDiscovery() (*Discovery, error) {
	tok, err := newUpperToken32()
	if err != nil {
		return nil, err
	}
	return &Discovery{identity: tok}, nil
}

// BeginRound updates local subnets, rotates the challenge, and returns the LA-LAN1|H packet.
func (d *Discovery) BeginRound(subnets []Subnet) (string, error) {
	chal, err := newUpperToken32()
	if err != nil {
		return "", err
	}
	d.mu.Lock()
	defer d.mu.Unlock()

	changed := len(subnets) != len(d.subnets)
	if !changed {
		for i := range subnets {
			if subnets[i] != d.subnets[i] {
				changed = true
				break
			}
		}
	}
	if changed {
		d.confirmedUntil = time.Time{}
	}
	d.subnets = append(d.subnets[:0], subnets...)
	d.challenge = chal
	d.pending = d.pending[:0]
	d.requests = 0
	return "LA-LAN1|H|" + d.identity, nil
}

// Receive processes an incoming UDP packet from peerAddr and returns an optional unicast reply.
func (d *Discovery) Receive(peerAddr uint32, packet string, now time.Time) string {
	if len(packet) == 0 || len(packet) > MaxDiscoveryBytes {
		return ""
	}
	d.mu.Lock()
	defer d.mu.Unlock()

	if !IsLocalLanPeer(d.subnets, peerAddr) {
		return ""
	}
	parts := strings.Split(packet, "|")
	if len(parts) < 3 || parts[0] != "LA-LAN1" || !isValidUpperToken32(parts[2]) || parts[2] == d.identity {
		return ""
	}
	if len(parts) == 3 && parts[1] == "H" {
		for _, p := range d.pending {
			if p.addr == peerAddr && p.identity == parts[2] {
				return ""
			}
		}
		if len(d.pending) >= maxPendingPeers || d.challenge == "" {
			return ""
		}
		d.pending = append(d.pending, pendingPeer{addr: peerAddr, identity: parts[2]})
		return "LA-LAN1|Q|" + d.identity + "|" + parts[2] + "|" + d.challenge
	}
	if len(parts) == 5 && parts[3] == d.identity && isValidUpperToken32(parts[4]) {
		switch parts[1] {
		case "Q":
			if d.requests >= maxRoundRequests {
				return ""
			}
			d.requests++
			return "LA-LAN1|A|" + d.identity + "|" + parts[2] + "|" + parts[4]
		case "A":
			if parts[4] != d.challenge {
				return ""
			}
			for i := range d.pending {
				if d.pending[i].addr == peerAddr && d.pending[i].identity == parts[2] {
					d.confirmedUntil = now.Add(DiscoveryExpiry)
					d.pending[i].identity = ""
					break
				}
			}
		}
	}
	return ""
}

// Available reports whether at least one verified LAN peer has answered recently.
func (d *Discovery) Available(now time.Time) bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return !d.confirmedUntil.IsZero() && now.Before(d.confirmedUntil)
}
