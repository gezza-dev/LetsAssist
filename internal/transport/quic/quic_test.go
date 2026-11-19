package quic

import (
	"bytes"
	"context"
	"crypto/tls"
	"net"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/crypto"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	quicgo "github.com/quic-go/quic-go"
)

func TestListenerAcceptsReconnectAfterMissingControlStream(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	cert, _, err := crypto.EphemeralTLSCertificate()
	if err != nil {
		t.Fatal(err)
	}
	ln, err := Listen(ListenOptions{ListenAddr: "127.0.0.1:0", Certificate: cert})
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()

	accepted := make(chan *Session, 1)
	acceptErr := make(chan error, 1)
	go func() {
		for range 2 {
			server, err := ln.Accept(ctx, SessionCallbacks{})
			if err != nil {
				acceptErr <- err
				return
			}
			accepted <- server
			<-server.Context().Done()
		}
	}()

	first, err := quicgo.DialAddr(ctx, ln.Addr().String(), &tls.Config{
		InsecureSkipVerify: true, // Ephemeral test certificate.
		NextProtos:         []string{protocol.ALPN},
	}, buildQUICConfig(false))
	if err != nil {
		t.Fatal(err)
	}
	_ = first.CloseWithError(0, "no control stream sent")

	for range 2 {
		client, err := Dial(ctx, ln.Addr(), DialOptions{})
		if err != nil {
			t.Fatal(err)
		}
		defer client.Close()
		wire, err := protocol.EncodeTextMessage(protocol.MsgDisconnect, "final reason")
		if err != nil {
			t.Fatal(err)
		}
		finalErr := make(chan error, 1)
		go func() { finalErr <- client.SendFinal(wire) }()

		var server *Session
		select {
		case server = <-accepted:
		case err := <-acceptErr:
			t.Fatal(err)
		case <-ctx.Done():
			t.Fatal("listener stopped accepting")
		}
		defer server.Close()
		var received []byte
		closed := make(chan []byte, 1)
		server.BindCallbacks(SessionCallbacks{
			OnControlData: func(data []byte) { received = append(received, data...) },
			OnClosed:      func(error) { closed <- received },
		})
		select {
		case got := <-closed:
			if !bytes.Equal(got, wire) {
				t.Fatalf("close callback saw %q, want %q", got, wire)
			}
		case <-ctx.Done():
			t.Fatal("peer did not close the control stream")
		}
		// The peer may close the connection while SendFinal waits for FIN.
		select {
		case err := <-finalErr:
			if err != nil && client.Context().Err() == nil {
				t.Fatal(err)
			}
		case <-ctx.Done():
			t.Fatal("final send did not finish")
		}
	}
}

// memPacketConn implements an in-memory net.PacketConn pair so full QUIC 1.3
// handshakes, streams, and telemetry run 100% deterministically in sandbox!
type memPacket struct {
	data []byte
	from net.Addr
}

type memPacketConn struct {
	local        net.Addr
	rx           chan memPacket
	peer         *memPacketConn
	closedCh     chan struct{}
	deadlineWake chan struct{}
	once         sync.Once

	mu           sync.Mutex
	readDeadline time.Time
}

func newMemPacketConnPair() (*memPacketConn, *memPacketConn) {
	a := &memPacketConn{
		local:        &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 45820},
		rx:           make(chan memPacket, 256),
		closedCh:     make(chan struct{}),
		deadlineWake: make(chan struct{}, 1),
	}
	b := &memPacketConn{
		local:        &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 55001},
		rx:           make(chan memPacket, 256),
		closedCh:     make(chan struct{}),
		deadlineWake: make(chan struct{}, 1),
	}
	a.peer = b
	b.peer = a
	return a, b
}

func (m *memPacketConn) ReadFrom(p []byte) (int, net.Addr, error) {
	for {
		m.mu.Lock()
		dl := m.readDeadline
		m.mu.Unlock()

		var timer *time.Timer
		var timeoutCh <-chan time.Time
		if !dl.IsZero() {
			wait := time.Until(dl)
			if wait <= 0 {
				return 0, nil, os.ErrDeadlineExceeded
			}
			timer = time.NewTimer(wait)
			timeoutCh = timer.C
		}

		select {
		case <-m.closedCh:
			if timer != nil {
				timer.Stop()
			}
			return 0, nil, net.ErrClosed
		case <-m.deadlineWake:
			if timer != nil {
				timer.Stop()
			}
			continue
		case <-timeoutCh:
			return 0, nil, os.ErrDeadlineExceeded
		case pkt := <-m.rx:
			if timer != nil {
				timer.Stop()
			}
			n := copy(p, pkt.data)
			return n, pkt.from, nil
		}
	}
}

func (m *memPacketConn) WriteTo(p []byte, _ net.Addr) (int, net.Addr, error) {
	select {
	case <-m.closedCh:
		return 0, nil, net.ErrClosed
	default:
	}
	cp := append([]byte(nil), p...)
	select {
	case m.peer.rx <- memPacket{data: cp, from: m.local}:
	default:
	}
	return len(p), m.peer.local, nil
}

func (m *memPacketConn) writeToCompat(p []byte, addr net.Addr) (int, error) {
	n, _, err := m.WriteTo(p, addr)
	return n, err
}

func (m *memPacketConn) Close() error {
	m.once.Do(func() { close(m.closedCh) })
	return nil
}

func (m *memPacketConn) LocalAddr() net.Addr { return m.local }

func (m *memPacketConn) SetDeadline(t time.Time) error {
	return m.SetReadDeadline(t)
}

func (m *memPacketConn) SetReadDeadline(t time.Time) error {
	m.mu.Lock()
	m.readDeadline = t
	m.mu.Unlock()
	select {
	case m.deadlineWake <- struct{}{}:
	default:
	}
	return nil
}

func (m *memPacketConn) SetWriteDeadline(_ time.Time) error { return nil }

// packetConnAdapter satisfies net.PacketConn's exact WriteTo signature.
type packetConnAdapter struct {
	*memPacketConn
}

func (a packetConnAdapter) WriteTo(p []byte, addr net.Addr) (int, error) {
	return a.memPacketConn.writeToCompat(p, addr)
}

func TestQUICChannelBindingControlVideoAndFileStreams(t *testing.T) {
	srvRaw, cliRaw := newMemPacketConnPair()
	srvConn := packetConnAdapter{srvRaw}
	cliConn := packetConnAdapter{cliRaw}

	cert, expectedBinding, err := crypto.EphemeralTLSCertificate()
	if err != nil {
		t.Fatal(err)
	}

	listener, err := Listen(ListenOptions{
		PacketConn:  srvConn,
		Certificate: cert,
		TunnelMTU:   true,
	})
	if err != nil {
		t.Fatalf("Listen: %v", err)
	}
	defer listener.Close()

	srvControlCh := make(chan []byte, 4)
	cliVideoCh := make(chan []byte, 4)
	cliFileCh := make(chan string, 4)

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	srvSessCh := make(chan *Session, 1)
	srvErrCh := make(chan error, 1)
	go func() {
		sess, err := listener.Accept(ctx, SessionCallbacks{
			OnControlData: func(data []byte) { srvControlCh <- data },
		})
		if err != nil {
			srvErrCh <- err
			return
		}
		srvSessCh <- sess
	}()

	cliSess, err := Dial(ctx, srvConn.LocalAddr(), DialOptions{
		PacketConn:      cliConn,
		TunnelMTU:       true,
		ExpectedCertPin: &expectedBinding,
		Callbacks: SessionCallbacks{
			OnVideoData:  func(data []byte) { cliVideoCh <- data },
			OnFilePacket: func(text string) { cliFileCh <- text },
		},
	})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer cliSess.Close()

	// Client sends initial LAS1 HELLO frame so stream 0 becomes visible to server AcceptStream!
	helloWire, err := protocol.EncodeTextMessage(protocol.MsgHello, "Assistant-Fyne")
	if err != nil {
		t.Fatal(err)
	}
	if err := cliSess.SendControl(helloWire); err != nil {
		t.Fatal(err)
	}

	var srvSess *Session
	select {
	case srvSess = <-srvSessCh:
	case err := <-srvErrCh:
		t.Fatalf("Accept failed: %v", err)
	case <-ctx.Done():
		t.Fatal("Accept timed out")
	}
	defer srvSess.Close()

	if cliSess.ChannelBinding() != srvSess.ChannelBinding() || cliSess.ChannelBinding() != expectedBinding {
		t.Fatal("QUIC TLS channel binding mismatch")
	}

	select {
	case got := <-srvControlCh:
		if !bytes.Equal(got, helloWire) {
			t.Fatalf("control mismatch: %x != %x", got, helloWire)
		}
	case <-ctx.Done():
		t.Fatal("server did not receive control frame")
	}

	// Server opens video stream and sends LAV1 configuration.
	if err := srvSess.OpenVideoSend(ctx); err != nil {
		t.Fatalf("OpenVideoSend: %v", err)
	}
	vidCfgWire, err := protocol.EncodeVideoConfiguration(protocol.VideoEncoderConfiguration{
		Codec:      protocol.VideoCodecH264,
		Width:      1920,
		Height:     1080,
		FPSNum:     60,
		FPSDen:     1,
		BitrateBps: 3_000_000,
	}, 0)
	if err != nil {
		t.Fatal(err)
	}
	if err := srvSess.SendVideo(vidCfgWire); err != nil {
		t.Fatal(err)
	}
	select {
	case gotVid := <-cliVideoCh:
		if !bytes.Equal(gotVid, vidCfgWire) {
			t.Fatal("video payload mismatch")
		}
	case <-ctx.Done():
		t.Fatal("client did not receive video stream")
	}

	// Server sends file transfer packet over unidirectional stream.
	fileWire, err := protocol.EncodeTextMessage(protocol.MsgFileTransfer, "list-request|/Users")
	if err != nil {
		t.Fatal(err)
	}
	if !srvSess.SendFile(ctx, fileWire, false) {
		t.Fatal("SendFile returned false")
	}
	select {
	case gotFile := <-cliFileCh:
		if gotFile != "list-request|/Users" {
			t.Fatalf("gotFile=%q", gotFile)
		}
	case <-ctx.Done():
		t.Fatal("client did not receive file stream packet")
	}

	tel := srvSess.Telemetry()
	if tel.PacketsSent == 0 {
		t.Fatal("expected non-zero QUIC PacketsSent telemetry")
	}
}
