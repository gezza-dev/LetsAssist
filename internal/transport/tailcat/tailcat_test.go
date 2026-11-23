package tailcat

import (
	"bytes"
	"context"
	"errors"
	"net"
	"net/http"
	"sync"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/crypto"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/transport/quic"
	"github.com/LetsAssistProject/letsassist/pkg/proxy"
	"tailscale.com/feature"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tailcfg"
	"tailscale.com/types/key"
)

func TestTailcatProxyScopeCanReopen(t *testing.T) {
	if !proxyHooksInstalled {
		t.Skip("Tailscale proxy hooks unavailable")
	}
	direct, err := acquireProxyScope(proxy.Config{})
	if err != nil {
		t.Fatal(err)
	}
	defer direct.Close()
	cfg := proxy.Config{URL: "http://127.0.0.1:1"}
	if scope, err := acquireProxyScope(cfg); err == nil {
		scope.Close()
		t.Fatal("proxy changed settings during a direct session")
	}
	direct.Close()

	for range 2 {
		scope, err := acquireProxyScope(cfg)
		if err != nil {
			t.Fatal(err)
		}
		defer scope.Close()
		findProxy := feature.HookProxyFromEnvironment.Get()
		u, err := findProxy(&http.Request{})
		if err != nil || u == nil {
			t.Fatalf("missing active proxy: %v", err)
		}
		auth, err := feature.HookProxyGetAuthHeader.Get()(u)
		if err != nil || auth == "" {
			t.Fatalf("missing proxy authentication: %v", err)
		}
		scope.Close()
		if u, err = findProxy(&http.Request{}); err != nil || u != nil {
			t.Fatal("closed scope is still used for proxy routing")
		}
	}
}

func TestFilterProxyRegionPort443AndSTUNDisable(t *testing.T) {
	reg := &tailcfg.DERPRegion{
		RegionID:   1,
		RegionCode: "nyc",
		Nodes: []*tailcfg.DERPNode{
			{Name: "1a", HostName: "derp1a.tailscale.com", DERPPort: 443, STUNPort: 3478, InsecureForTests: true},
			{Name: "1b-stunonly", HostName: "stun.tailscale.com", STUNOnly: true, DERPPort: 443},
			{Name: "1c-customport", HostName: "derp8443.tailscale.com", DERPPort: 8443},
			{Name: "1d-badhost", HostName: "bad_host!.tailscale.com", DERPPort: 443},
		},
	}
	filtered := FilterProxyRegion(reg)
	if filtered == nil || len(filtered.Nodes) != 1 {
		t.Fatalf("FilterProxyRegion got %+v; want 1 node", filtered)
	}
	got := filtered.Nodes[0]
	if got.HostName != "derp1a.tailscale.com" || got.STUNPort != -1 || got.InsecureForTests {
		t.Fatalf("unexpected filtered node: %+v", got)
	}
}

// dgramPipe simulates a datagram-framed Tailcat net.Conn flow in memory (with full deadline support)
// so we can test the 1200-byte Tailcat probe AND full QUIC 1.3 over flowPacketConn inside sandbox!
type dgramEnd struct {
	rx           chan []byte
	peer         *dgramEnd
	closed       chan struct{}
	deadlineWake chan struct{}
	mu           sync.Mutex
	readDeadline time.Time
}

func newDgramPipe() (*dgramEnd, *dgramEnd) {
	a := &dgramEnd{rx: make(chan []byte, 256), closed: make(chan struct{}), deadlineWake: make(chan struct{}, 1)}
	b := &dgramEnd{rx: make(chan []byte, 256), closed: make(chan struct{}), deadlineWake: make(chan struct{}, 1)}
	a.peer = b
	b.peer = a
	return a, b
}

func (d *dgramEnd) Read(b []byte) (int, error) {
	for {
		d.mu.Lock()
		dl := d.readDeadline
		d.mu.Unlock()

		var timer *time.Timer
		var timeoutCh <-chan time.Time
		if !dl.IsZero() {
			wait := time.Until(dl)
			if wait <= 0 {
				return 0, context.DeadlineExceeded
			}
			timer = time.NewTimer(wait)
			timeoutCh = timer.C
		}

		select {
		case <-d.closed:
			if timer != nil {
				timer.Stop()
			}
			return 0, net.ErrClosed
		case <-d.deadlineWake:
			if timer != nil {
				timer.Stop()
			}
			continue
		case <-timeoutCh:
			return 0, context.DeadlineExceeded
		case pkt := <-d.rx:
			if timer != nil {
				timer.Stop()
			}
			return copy(b, pkt), nil
		}
	}
}

func (d *dgramEnd) Write(b []byte) (int, error) {
	select {
	case <-d.closed:
		return 0, net.ErrClosed
	default:
	}
	cp := append([]byte(nil), b...)
	select {
	case d.peer.rx <- cp:
	default:
	}
	return len(b), nil
}

func (d *dgramEnd) Close() error {
	select {
	case <-d.closed:
	default:
		close(d.closed)
	}
	return nil
}

func (d *dgramEnd) LocalAddr() net.Addr                { return syntheticLocalAddr }
func (d *dgramEnd) RemoteAddr() net.Addr               { return syntheticRemoteAddr }
func (d *dgramEnd) SetDeadline(t time.Time) error      { return d.SetReadDeadline(t) }
func (d *dgramEnd) SetWriteDeadline(_ time.Time) error { return nil }
func (d *dgramEnd) SetReadDeadline(t time.Time) error {
	d.mu.Lock()
	d.readDeadline = t
	d.mu.Unlock()
	select {
	case d.deadlineWake <- struct{}{}:
	default:
	}
	return nil
}

func TestTailcatProbeHandshakeAndQUICOverFlowPacketConn(t *testing.T) {
	srvFlow, cliFlow := newDgramPipe()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	srvConnCh := make(chan net.PacketConn, 1)
	srvErrCh := make(chan error, 1)
	go func() {
		firstPkt, err := AcceptProbedFlow(ctx, srvFlow, func() error { return nil })
		if err != nil {
			srvErrCh <- err
			return
		}
		srvConnCh <- newFlowPacketConn(srvFlow, firstPkt, nil)
	}()

	if err := SendProbe(ctx, cliFlow); err != nil {
		t.Fatalf("SendProbe: %v", err)
	}
	cliConn := newFlowPacketConn(cliFlow, nil, nil)

	cert, expectedPin, err := crypto.EphemeralTLSCertificate()
	if err != nil {
		t.Fatal(err)
	}

	// Start client QUIC Dial so its QUIC Initial datagram unblocks AcceptProbedFlow on srvFlow!
	cliSessCh := make(chan *quic.Session, 1)
	cliErrCh := make(chan error, 1)
	go func() {
		sess, derr := quic.Dial(ctx, cliConn.RemoteAddr(), quic.DialOptions{
			PacketConn:      cliConn,
			TunnelMTU:       true,
			ExpectedCertPin: &expectedPin,
		})
		if derr != nil {
			cliErrCh <- derr
			return
		}
		cliSessCh <- sess
	}()

	var srvConn net.PacketConn
	select {
	case srvConn = <-srvConnCh:
	case err := <-srvErrCh:
		t.Fatalf("AcceptProbedFlow: %v", err)
	case <-ctx.Done():
		t.Fatal("timed out waiting for first QUIC Initial packet after probe")
	}

	ln, err := quic.Listen(quic.ListenOptions{
		PacketConn:  srvConn,
		Certificate: cert,
		TunnelMTU:   true,
	})
	if err != nil {
		t.Fatalf("quic.Listen: %v", err)
	}
	defer ln.Close()

	rxCtrl := make(chan []byte, 2)
	srvSessCh := make(chan *quic.Session, 1)
	go func() {
		s, aerr := ln.Accept(ctx, quic.SessionCallbacks{
			OnControlData: func(data []byte) { rxCtrl <- data },
		})
		if aerr == nil {
			srvSessCh <- s
		}
	}()

	var cliSess *quic.Session
	select {
	case cliSess = <-cliSessCh:
	case err := <-cliErrCh:
		t.Fatalf("quic.Dial over flowPacketConn: %v", err)
	case <-ctx.Done():
		t.Fatal("quic.Dial timed out")
	}
	defer cliSess.Close()

	hello, _ := protocol.EncodeTextMessage(protocol.MsgHello, "Over-Tailcat-Flow")
	if err := cliSess.SendControl(hello); err != nil {
		t.Fatal(err)
	}

	var srvSess *quic.Session
	select {
	case srvSess = <-srvSessCh:
	case <-ctx.Done():
		t.Fatal("ln.Accept timed out")
	}
	defer srvSess.Close()

	select {
	case got := <-rxCtrl:
		if !bytes.Equal(got, hello) {
			t.Fatalf("got %x; want %x", got, hello)
		}
	case <-ctx.Done():
		t.Fatal("server did not receive control message over Tailcat flowPacketConn")
	}
}

func TestAcceptProbedFlowEnforcesVerifyPathWithoutProbe(t *testing.T) {
	srvFlow, cliFlow := newDgramPipe()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()

	// Peer skips LA-TC1 probe and sends an arbitrary non-probe datagram first.
	if _, err := cliFlow.Write([]byte("NON-PROBE-QUIC-INITIAL")); err != nil {
		t.Fatal(err)
	}

	verifyErr := errors.New("direct P2P disallowed under proxy")
	called := false
	_, err := AcceptProbedFlow(ctx, srvFlow, func() error {
		called = true
		return verifyErr
	})
	if !called {
		t.Fatal("verifyPath was not called when peer skipped LA-TC1 probe")
	}
	if !errors.Is(err, verifyErr) {
		t.Fatalf("expected verifyPath error %v, got %v", verifyErr, err)
	}
}

type fixedPayloadConn struct {
	payload []byte
}

func (f *fixedPayloadConn) Read(b []byte) (int, error)          { return copy(b, f.payload), nil }
func (f *fixedPayloadConn) Write(b []byte) (int, error)         { return len(b), nil }
func (f *fixedPayloadConn) Close() error                        { return nil }
func (f *fixedPayloadConn) LocalAddr() net.Addr                 { return syntheticLocalAddr }
func (f *fixedPayloadConn) RemoteAddr() net.Addr                { return syntheticRemoteAddr }
func (f *fixedPayloadConn) SetDeadline(_ time.Time) error       { return nil }
func (f *fixedPayloadConn) SetReadDeadline(_ time.Time) error   { return nil }
func (f *fixedPayloadConn) SetWriteDeadline(_ time.Time) error  { return nil }

func TestFlowPacketConnReadFromFastPathAndMTUEnforcement(t *testing.T) {
	initial := []byte("initial-quic-pkt")
	payload := bytes.Repeat([]byte{0x5A}, MaxPayload)
	flow := &fixedPayloadConn{payload: payload}
	conn := newFlowPacketConn(flow, initial, nil)

	// Fast-path buffer size (typical quic-go pooled packet buffer).
	buf := make([]byte, MaxPayload+64)

	// 1. First read returns initialPacket once.
	n, addr, err := conn.ReadFrom(buf)
	if err != nil {
		t.Fatalf("ReadFrom(initial): %v", err)
	}
	if addr != syntheticRemoteAddr || !bytes.Equal(buf[:n], initial) {
		t.Fatalf("ReadFrom(initial) got (%q, %v); want (%q, %v)", buf[:n], addr, initial, syntheticRemoteAddr)
	}

	// 2. Subsequent fast-path read returns exact MaxPayload bytes directly into buf.
	n, addr, err = conn.ReadFrom(buf)
	if err != nil {
		t.Fatalf("ReadFrom(fast): %v", err)
	}
	if addr != syntheticRemoteAddr || n != MaxPayload || !bytes.Equal(buf[:n], payload) {
		t.Fatalf("ReadFrom(fast) got len=%d addr=%v; want len=%d", n, addr, MaxPayload)
	}

	// 3. Fast-path must perform zero heap allocations.
	allocs := testing.AllocsPerRun(1000, func() {
		rn, _, rerr := conn.ReadFrom(buf)
		if rerr != nil || rn != MaxPayload {
			t.Fatalf("ReadFrom alloc check got (%d, %v)", rn, rerr)
		}
	})
	if allocs != 0 {
		t.Fatalf("ReadFrom fast-path allocated %.2f times per call; want 0", allocs)
	}

	// 4. Oversized datagram (> MaxPayload) must be rejected on fast-path.
	flow.payload = bytes.Repeat([]byte{0xEE}, MaxPayload+1)
	if _, _, err := conn.ReadFrom(buf); !errors.Is(err, errDatagramExceedsMTU) {
		t.Fatalf("ReadFrom(fast oversized) err=%v; want %v", err, errDatagramExceedsMTU)
	}

	// 5. Fallback small-buffer path must still detect oversized datagram (> MaxPayload).
	small := make([]byte, 64)
	if _, _, err := conn.ReadFrom(small); !errors.Is(err, errDatagramExceedsMTU) {
		t.Fatalf("ReadFrom(small oversized) err=%v; want %v", err, errDatagramExceedsMTU)
	}

	// 6. Fallback small-buffer path succeeds for valid datagrams.
	flow.payload = []byte("small-valid-packet")
	n, addr, err = conn.ReadFrom(small)
	if err != nil {
		t.Fatalf("ReadFrom(small valid): %v", err)
	}
	if addr != syntheticRemoteAddr || string(small[:n]) != "small-valid-packet" {
		t.Fatalf("ReadFrom(small valid) got (%q, %v)", small[:n], addr)
	}
}

func BenchmarkFlowPacketConnReadFrom(b *testing.B) {
	flow := &fixedPayloadConn{payload: bytes.Repeat([]byte{0x42}, MaxPayload)}
	conn := newFlowPacketConn(flow, nil, nil)
	buf := make([]byte, MaxPayload+64)
	b.ReportAllocs()
	b.ResetTimer()
	for range b.N {
		n, _, err := conn.ReadFrom(buf)
		if err != nil || n != MaxPayload {
			b.Fatalf("ReadFrom got (%d, %v)", n, err)
		}
	}
}

func TestSinglePeerAllowHook(t *testing.T) {
	allow := newSinglePeerAllowHook()

	var zero key.NodePublic
	if allow(zero) {
		t.Fatal("zero node key must be rejected")
	}

	first := key.NewNode().Public()
	second := key.NewNode().Public()
	if !allow(first) {
		t.Fatal("first valid peer key must be allowed")
	}
	if !allow(first) {
		t.Fatal("same first peer key must continue to be allowed")
	}
	if allow(second) {
		t.Fatal("second distinct peer key must be rejected")
	}

	// Verify concurrency safety under -race.
	var wg sync.WaitGroup
	for range 16 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if !allow(first) {
				t.Errorf("concurrent check for first key failed")
			}
			if allow(second) {
				t.Errorf("concurrent check unexpectedly allowed second key")
			}
		}()
	}
	wg.Wait()
}

func TestClientEndpointPathSummaryAndRouteClassification(t *testing.T) {
	if got := formatDERPNodeHost(nil); got != "" {
		t.Fatalf("nil region host = %q; want empty", got)
	}
	if got := formatDERPNodeHost(&tailcfg.DERPRegion{Nodes: []*tailcfg.DERPNode{{HostName: "derp24b.tailscale.com"}}}); got != "derp24b.tailscale.com" {
		t.Fatalf("node host = %q; want derp24b.tailscale.com", got)
	}

	k := key.NewNode().Public()
	if got := classifyTailcatStatus(nil); got != "unknown" {
		t.Fatalf("nil status = %q; want unknown", got)
	}
	if got := classifyTailcatStatus(&ipnstate.Status{Peer: map[key.NodePublic]*ipnstate.PeerStatus{k: {CurAddr: "1.2.3.4:51820", Relay: "fra"}}}); got != "direct" {
		t.Fatalf("direct status = %q; want direct", got)
	}
	if got := classifyTailcatStatus(&ipnstate.Status{Peer: map[key.NodePublic]*ipnstate.PeerStatus{k: {PeerRelay: "5.6.7.8:40000", Relay: "fra"}}}); got != "peer-relay" {
		t.Fatalf("peer-relay status = %q; want peer-relay", got)
	}
	if got := classifyTailcatStatus(&ipnstate.Status{Peer: map[key.NodePublic]*ipnstate.PeerStatus{k: {Relay: "1"}}}); got != "derp" {
		t.Fatalf("derp status = %q; want derp", got)
	}

	cases := []struct {
		proxied bool
		route   string
		want    string
	}{
		{false, "direct", "Tailcat (Direct)"},
		{false, "derp", "Tailcat (DERP)"},
		{false, "peer-relay", "Tailcat (Peer Relay)"},
		{false, "unknown", "Tailcat"},
		{true, "derp", "Tailcat (DERP via proxy)"},
		{true, "unknown", "Tailcat (DERP via proxy)"},
	}
	for _, tc := range cases {
		if got := formatClientPathSummary(tc.proxied, tc.route); got != tc.want {
			t.Fatalf("formatClientPathSummary(%v, %q) = %q; want %q", tc.proxied, tc.route, got, tc.want)
		}
	}
}
