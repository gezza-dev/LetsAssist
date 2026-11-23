package tailcat

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"net"
	"sync"
	"sync/atomic"
	"time"

	"github.com/LetsAssistProject/letsassist/pkg/proxy"
	tc "github.com/tailscale/tailcat"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tailcfg"
	"tailscale.com/types/key"
	"tailscale.com/types/logger"
)

const (
	TunnelPort  = 45820
	MaxPayload  = tc.MaxUDPPayload // 1232 bytes
	ProbeSize   = 1200
	ProbePrefix = "LetsAssist Tailcat UDP probe v1\x00"
)

var (
	syntheticLocalAddr    = &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: TunnelPort}
	syntheticRemoteAddr   = &net.UDPAddr{IP: net.IPv4(127, 0, 0, 2), Port: TunnelPort}
	errDatagramExceedsMTU = errors.New("QUIC datagram exceeds Tailcat 1232-byte MTU")
)

// flowPacketConn adapts a datagram-framed Tailcat net.Conn flow directly into a net.PacketConn
// consumable by internal/transport/quic without spawning an external bridge process or extra UDP hop!
type flowPacketConn struct {
	flow       net.Conn
	localAddr  net.Addr
	remoteAddr net.Addr
	onClose    func()

	hasFirst  atomic.Bool
	mu        sync.Mutex
	firstPkt  []byte
	closeOnce sync.Once
}

func newFlowPacketConn(flow net.Conn, initialPacket []byte, onClose func()) *flowPacketConn {
	c := &flowPacketConn{
		flow:       flow,
		localAddr:  syntheticLocalAddr,
		remoteAddr: syntheticRemoteAddr,
		onClose:    onClose,
	}
	if len(initialPacket) > 0 {
		c.firstPkt = append([]byte(nil), initialPacket...)
		c.hasFirst.Store(true)
	}
	return c
}

func (c *flowPacketConn) ReadFrom(p []byte) (int, net.Addr, error) {
	if c.hasFirst.Load() {
		c.mu.Lock()
		if len(c.firstPkt) > 0 {
			pkt := c.firstPkt
			c.firstPkt = nil
			c.hasFirst.Store(false)
			c.mu.Unlock()
			n := copy(p, pkt)
			return n, c.remoteAddr, nil
		}
		c.mu.Unlock()
	}

	if len(p) >= MaxPayload+1 {
		n, err := c.flow.Read(p[:MaxPayload+1])
		if err != nil {
			return 0, nil, err
		}
		if n > MaxPayload {
			return 0, nil, errDatagramExceedsMTU
		}
		return n, c.remoteAddr, nil
	}

	var scratch [MaxPayload + 1]byte
	n, err := c.flow.Read(scratch[:])
	if err != nil {
		return 0, nil, err
	}
	if n > MaxPayload {
		return 0, nil, errDatagramExceedsMTU
	}
	copied := copy(p, scratch[:n])
	return copied, c.remoteAddr, nil
}

func (c *flowPacketConn) WriteTo(p []byte, _ net.Addr) (int, error) {
	if len(p) > MaxPayload {
		return 0, errDatagramExceedsMTU
	}
	return c.flow.Write(p)
}

func (c *flowPacketConn) Close() error {
	var err error
	c.closeOnce.Do(func() {
		err = c.flow.Close()
		if c.onClose != nil {
			c.onClose()
		}
	})
	return err
}

func (c *flowPacketConn) LocalAddr() net.Addr                { return c.localAddr }
func (c *flowPacketConn) RemoteAddr() net.Addr               { return c.remoteAddr }
func (c *flowPacketConn) SetDeadline(t time.Time) error      { return c.flow.SetDeadline(t) }
func (c *flowPacketConn) SetReadDeadline(t time.Time) error  { return c.flow.SetReadDeadline(t) }
func (c *flowPacketConn) SetWriteDeadline(t time.Time) error { return c.flow.SetWriteDeadline(t) }

// SendProbe executes the exact 1200-byte "LetsAssist Tailcat UDP probe v1\x00" echo handshake
// from native/tailcat/main.go before starting QUIC over the Tailcat flow.
func SendProbe(ctx context.Context, flow net.Conn) error {
	packet := make([]byte, ProbeSize)
	copy(packet, ProbePrefix)
	if _, err := rand.Read(packet[len(ProbePrefix):]); err != nil {
		return err
	}
	reply := make([]byte, ProbeSize+1)
	deadline, ok := ctx.Deadline()
	if !ok {
		deadline = time.Now().Add(20 * time.Second)
	}
	for time.Now().Before(deadline) {
		stepDeadline := time.Now().Add(2 * time.Second)
		if deadline.Before(stepDeadline) {
			stepDeadline = deadline
		}
		if err := flow.SetDeadline(stepDeadline); err != nil {
			return err
		}
		if _, err := flow.Write(packet); err != nil {
			return err
		}
		n, err := flow.Read(reply)
		if err == nil && bytes.Equal(packet, reply[:n]) {
			return flow.SetDeadline(time.Time{})
		}
		if err != nil {
			var ne net.Error
			if !errors.As(err, &ne) || !ne.Timeout() {
				return err
			}
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
	}
	return context.DeadlineExceeded
}

// AcceptProbedFlow echoes incoming 1200-byte probes on a Receiver Tailcat flow (verifying DERP path
// when proxied) and returns the first non-probe QUIC Initial datagram once the probe completes!
func AcceptProbedFlow(ctx context.Context, flow net.Conn, verifyPath func() error) ([]byte, error) {
	if deadline, ok := ctx.Deadline(); ok {
		_ = flow.SetReadDeadline(deadline)
		defer func() { _ = flow.SetReadDeadline(time.Time{}) }()
	}
	packet := make([]byte, MaxPayload+1)
	for {
		n, err := flow.Read(packet)
		if err != nil {
			return nil, err
		}
		if n > MaxPayload {
			return nil, errDatagramExceedsMTU
		}
		if n == ProbeSize && bytes.HasPrefix(packet[:n], []byte(ProbePrefix)) {
			if verifyPath != nil {
				if err := verifyPath(); err != nil {
					return nil, err
				}
			}
			if _, err := flow.Write(packet[:n]); err != nil {
				return nil, err
			}
			continue
		}
		if verifyPath != nil {
			if err := verifyPath(); err != nil {
				return nil, err
			}
		}
		first := make([]byte, n)
		copy(first, packet[:n])
		return first, nil
	}
}

// ServerEndpoint manages an ephemeral Receiver Tailcat listener on UDP port 45820.
type ServerEndpoint struct {
	server     *tc.Server
	listener   net.Listener
	addr       string
	proxied    bool
	proxyScope *activeProxyScope

	mu        sync.Mutex
	route     string
	closeOnce sync.Once
}

// newSinglePeerAllowHook pins an ephemeral Tailcat server to the first valid
// peer node key that connects, rejecting any second distinct client at the
// WireGuard layer for the lifetime of the listener.
func newSinglePeerAllowHook() func(key.NodePublic) bool {
	var mu sync.Mutex
	var allowed key.NodePublic
	return func(k key.NodePublic) bool {
		if k.IsZero() {
			return false
		}
		mu.Lock()
		defer mu.Unlock()
		if allowed.IsZero() {
			allowed = k
			return true
		}
		return allowed == k
	}
}

// Listen starts an ephemeral Receiver Tailcat UDP listener on port 45820 (optionally routed
// through pkg/proxy's authenticated local CONNECT adapter) and immediately exposes TailcatAddr().
func Listen(ctx context.Context, proxyCfg *proxy.Config) (*ServerEndpoint, error) {
	cfg := proxy.CurrentConfig()
	if proxyCfg != nil {
		cfg = *proxyCfg
	}
	proxied := cfg.RequiresRelay()

	scope, err := acquireProxyScope(cfg)
	if err != nil {
		return nil, err
	}

	server := &tc.Server{
		Logf:        logger.Discard,
		OnlyTCP443:  proxied,
		AllowClient: newSinglePeerAllowHook(),
	}
	if proxied {
		region, rerr := proxyServerRegion(ctx)
		if rerr != nil {
			_ = server.Close()
			scope.Close()
			return nil, rerr
		}
		server.Region = region
	}

	ln, err := server.Listen(ctx, "udp", fmt.Sprintf(":%d", TunnelPort))
	if err != nil {
		_ = server.Close()
		scope.Close()
		return nil, err
	}

	return &ServerEndpoint{
		server:     server,
		listener:   ln,
		addr:       string(server.TailcatAddr()),
		proxied:    proxied,
		proxyScope: scope,
		route:      "unknown",
	}, nil
}

// TailcatAddr returns the ephemeral Tailcat server address string to seal over rendezvous.
func (s *ServerEndpoint) TailcatAddr() string { return s.addr }

// Route returns the active Tailcat route classification ("direct", "peer-relay", "derp", or "derp (via proxy)").
func (s *ServerEndpoint) Route() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.route
}

func classifyTailcatStatus(st *ipnstate.Status) string {
	if st == nil {
		return "unknown"
	}
	for _, peer := range st.Peer {
		if peer.CurAddr != "" {
			return "direct"
		}
		if peer.PeerRelay != "" {
			return "peer-relay"
		}
		if peer.Relay != "" {
			return "derp"
		}
	}
	return "unknown"
}

func (s *ServerEndpoint) inspectPath() string {
	return classifyTailcatStatus(s.server.Status())
}

// AcceptPacketConn waits for the Assistant's Tailcat flow, completes the 1200-byte UDP probe
// (enforcing DERP-only when proxied), and returns a net.PacketConn ready for internal/transport/quic.Listen!
func (s *ServerEndpoint) AcceptPacketConn(ctx context.Context) (net.PacketConn, error) {
	acceptDone := make(chan struct{})
	go func() {
		select {
		case <-ctx.Done():
			_ = s.listener.Close()
		case <-acceptDone:
		}
	}()
	flow, err := s.listener.Accept()
	close(acceptDone)
	if err != nil {
		return nil, err
	}

	firstQuicPkt, err := AcceptProbedFlow(ctx, flow, func() error {
		if s.proxied && s.inspectPath() != "derp" {
			return errors.New("DERP route not confirmed through proxy")
		}
		return nil
	})
	if err != nil {
		_ = flow.Close()
		return nil, err
	}

	p := s.inspectPath()
	if s.proxied && p == "derp" {
		p = "derp (via proxy)"
	}
	s.mu.Lock()
	s.route = p
	s.mu.Unlock()

	return newFlowPacketConn(flow, firstQuicPkt, func() {
		_ = s.Close()
	}), nil
}

func (s *ServerEndpoint) Close() error {
	s.closeOnce.Do(func() {
		if s.listener != nil {
			_ = s.listener.Close()
		}
		if s.server != nil {
			_ = s.server.Close()
		}
		s.proxyScope.Close()
	})
	return nil
}

// ClientEndpoint wraps an outbound Assistant Tailcat connection.
type ClientEndpoint struct {
	conn       *flowPacketConn
	client     *tc.Client
	proxied    bool
	proxyScope *activeProxyScope

	mu     sync.Mutex
	route  string
	closed atomic.Bool
}

func (c *ClientEndpoint) PacketConn() net.PacketConn { return c.conn }
func (c *ClientEndpoint) RemoteAddr() net.Addr       { return c.conn.RemoteAddr() }
func (c *ClientEndpoint) Close() error {
	c.closed.Store(true)
	return c.conn.Close()
}

// DERPRegion returns the DERP region selected by the Tailcat client, if available.
func (c *ClientEndpoint) DERPRegion() *tailcfg.DERPRegion {
	if c == nil || c.client == nil {
		return nil
	}
	return c.client.DERPRegion()
}

// DERPNodeHost returns the primary relay hostname embedded in the active DERP region, if available.
func (c *ClientEndpoint) DERPNodeHost() string {
	return formatDERPNodeHost(c.DERPRegion())
}

// Route returns the live Tailcat route classification ("direct", "peer-relay", "derp", "derp (via proxy)", or "unknown").
func (c *ClientEndpoint) Route() string {
	if c == nil {
		return "unknown"
	}
	if c.proxied {
		return "derp (via proxy)"
	}
	if c.client != nil && !c.closed.Load() {
		if p := classifyTailcatStatus(c.client.Status()); p != "unknown" {
			c.mu.Lock()
			c.route = p
			c.mu.Unlock()
			return p
		}
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.route == "" {
		return "unknown"
	}
	return c.route
}

// PathSummary formats a human-readable transport summary for the viewer HUD and diagnostics
// (e.g. "Tailcat (Direct)", "Tailcat (DERP)", "Tailcat (DERP via proxy)").
func (c *ClientEndpoint) PathSummary() string {
	if c == nil {
		return "Tailcat"
	}
	return formatClientPathSummary(c.proxied, c.Route())
}

func formatDERPNodeHost(r *tailcfg.DERPRegion) string {
	if r == nil {
		return ""
	}
	for _, n := range r.Nodes {
		if n != nil && n.HostName != "" {
			return n.HostName
		}
	}
	return ""
}

func formatClientPathSummary(proxied bool, route string) string {
	if proxied {
		return "Tailcat (DERP via proxy)"
	}
	switch route {
	case "direct":
		return "Tailcat (Direct)"
	case "derp":
		return "Tailcat (DERP)"
	case "derp (via proxy)":
		return "Tailcat (DERP via proxy)"
	case "peer-relay":
		return "Tailcat (Peer Relay)"
	default:
		return "Tailcat"
	}
}

// Dial connects to a Receiver's ephemeral Tailcat address on UDP port 45820, completes the 1200-byte
// UDP probe, and returns a ClientEndpoint whose PacketConn() plugs straight into internal/transport/quic.Dial!
func Dial(ctx context.Context, rawAddr string, proxyCfg *proxy.Config) (*ClientEndpoint, error) {
	if len(rawAddr) < 4 || len(rawAddr) > 4096 {
		return nil, errors.New("invalid Tailcat address length")
	}
	cfg := proxy.CurrentConfig()
	if proxyCfg != nil {
		cfg = *proxyCfg
	}
	proxied := cfg.RequiresRelay()

	scope, err := acquireProxyScope(cfg)
	if err != nil {
		return nil, err
	}

	target := tc.Addr(rawAddr)
	if proxied {
		target, err = proxyClientAddress(ctx, target)
		if err != nil {
			scope.Close()
			return nil, err
		}
	}

	client := &tc.Client{
		Server:     target,
		Logf:       logger.Discard,
		OnlyTCP443: proxied,
	}
	flow, err := client.DialUDPPort(ctx, TunnelPort)
	if err != nil {
		_ = client.Close()
		scope.Close()
		return nil, err
	}

	if err := SendProbe(ctx, flow); err != nil {
		_ = flow.Close()
		_ = client.Close()
		scope.Close()
		return nil, err
	}

	fc := newFlowPacketConn(flow, nil, func() {
		_ = client.Close()
		scope.Close()
	})
	return &ClientEndpoint{
		conn:       fc,
		client:     client,
		proxied:    proxied,
		proxyScope: scope,
	}, nil
}
