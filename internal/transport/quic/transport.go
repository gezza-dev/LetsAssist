package quic

import (
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"net"
	"sync"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/crypto"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	quicgo "github.com/quic-go/quic-go"
)

const (
	HandshakeIdleTimeout = 10 * time.Second
	MaxIdleTimeout       = 120 * time.Second
	KeepAlivePeriod      = 5 * time.Second
	TailcatUDPMTU        = 1232
	MaxFileFramePayload  = 60000
	gracefulCloseTimeout = 2 * time.Second
)

// PathTelemetry reports live QUIC path RTT, packet loss, and video send queue depth.
type PathTelemetry struct {
	MinRTT            time.Duration
	SmoothedRTT       time.Duration
	LatestRTT         time.Duration
	BytesSent         uint64
	PacketsSent       uint64
	BytesReceived     uint64
	PacketsReceived   uint64
	BytesLost         uint64
	PacketsLost       uint64
	PendingVideoBytes uint64
}

// SessionCallbacks receives incoming stream frames and lifecycle notifications.
type SessionCallbacks struct {
	OnControlData func(data []byte)
	OnVideoData   func(data []byte)
	OnVideoClosed func()
	OnFilePacket  func(text string)
	OnClosed      func(err error)
}

// DialOptions configures an outbound Assistant QUIC connection.
type DialOptions struct {
	// PacketConn optionally supplies an existing UDP/Tailcat PacketConn.
	// When nil, Dial opens a dedicated ephemeral UDP socket and closes it with Session.
	PacketConn net.PacketConn
	// TunnelMTU clamps QUIC packet size to 1232 bytes and disables PMTUD (used over Tailcat).
	TunnelMTU bool
	// ExpectedCertPin, when non-zero, rejects the TLS handshake unless SHA-256(serverCert) matches.
	ExpectedCertPin *[32]byte
	Callbacks       SessionCallbacks
}

// ListenOptions configures an inbound Receiver QUIC listener.
type ListenOptions struct {
	// PacketConn optionally supplies an existing UDP/Tailcat PacketConn.
	// When nil, Listen binds a UDP socket on ListenAddr (e.g. ":45820").
	PacketConn  net.PacketConn
	ListenAddr  string
	Certificate tls.Certificate
	TunnelMTU   bool
}

func buildQUICConfig(tunnelMTU bool) *quicgo.Config {
	cfg := &quicgo.Config{
		HandshakeIdleTimeout:       HandshakeIdleTimeout,
		MaxIdleTimeout:             MaxIdleTimeout,
		KeepAlivePeriod:            KeepAlivePeriod,
		MaxIncomingStreams:         2,
		MaxIncomingUniStreams:      2,
		InitialStreamReceiveWindow: 1024 * 1024,
		MaxStreamReceiveWindow:     8 * 1024 * 1024,
		MaxConnectionReceiveWindow: 16 * 1024 * 1024,
	}
	if tunnelMTU {
		cfg.InitialPacketSize = TailcatUDPMTU
		cfg.DisablePathMTUDiscovery = true
	}
	return cfg
}

// Listener accepts incoming LetsAssist QUIC connections.
type Listener struct {
	ql          *quicgo.Listener
	qt          *quicgo.Transport
	ownedConn   net.PacketConn
	certBinding [32]byte
}

// Listen starts a QUIC server listener speaking ALPN "letsassist-1.0.0".
func Listen(opts ListenOptions) (*Listener, error) {
	binding, err := crypto.CertificateChannelBinding(opts.Certificate)
	if err != nil {
		return nil, err
	}
	pconn := opts.PacketConn
	var owned net.PacketConn
	if pconn == nil {
		addr := opts.ListenAddr
		if addr == "" {
			addr = ":0"
		}
		udpAddr, err := net.ResolveUDPAddr("udp", addr)
		if err != nil {
			return nil, err
		}
		uc, err := net.ListenUDP("udp", udpAddr)
		if err != nil {
			return nil, err
		}
		pconn = uc
		owned = uc
	}

	tlsCfg := &tls.Config{
		MinVersion:   tls.VersionTLS13,
		Certificates: []tls.Certificate{opts.Certificate},
		NextProtos:   []string{protocol.ALPN},
	}
	qt := &quicgo.Transport{Conn: pconn}
	ql, err := qt.Listen(tlsCfg, buildQUICConfig(opts.TunnelMTU))
	if err != nil {
		_ = qt.Close()
		if owned != nil {
			_ = owned.Close()
		}
		return nil, err
	}
	return &Listener{
		ql:          ql,
		qt:          qt,
		ownedConn:   owned,
		certBinding: binding,
	}, nil
}

func (l *Listener) Addr() net.Addr { return l.ql.Addr() }

func (l *Listener) ChannelBinding() [32]byte { return l.certBinding }

// Accept waits for the next QUIC client connection AND its initial bidirectional
// Control stream (matching MsQuicTransport.pas FWaitingForPeerStream behavior).
func (l *Listener) Accept(ctx context.Context, cb SessionCallbacks) (*Session, error) {
	for {
		conn, err := l.ql.Accept(ctx)
		if err != nil {
			return nil, err
		}
		acceptCtx, cancel := context.WithTimeout(ctx, HandshakeIdleTimeout)
		ctrlStream, err := conn.AcceptStream(acceptCtx)
		cancel()
		if err == nil {
			return newSession(conn, nil, nil, ctrlStream, l.certBinding, false, cb), nil
		}
		_ = conn.CloseWithError(1, "missing control stream")
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
	}
}

func (l *Listener) Close() error {
	var firstErr error
	if l.ql != nil {
		if err := l.ql.Close(); err != nil && firstErr == nil {
			firstErr = err
		}
	}
	if l.qt != nil {
		if err := l.qt.Close(); err != nil && firstErr == nil {
			firstErr = err
		}
	}
	if l.ownedConn != nil {
		if err := l.ownedConn.Close(); err != nil && firstErr == nil {
			firstErr = err
		}
	}
	return firstErr
}

// Dial connects as an Assistant to remoteAddr, captures the server certificate's
// SHA-256 channel binding, and opens Bidirectional Stream 0 as the Control stream.
func Dial(ctx context.Context, remoteAddr net.Addr, opts DialOptions) (*Session, error) {
	pconn := opts.PacketConn
	var owned net.PacketConn
	if pconn == nil {
		network := "udp"
		localAddr := &net.UDPAddr{Port: 0}
		if ra, ok := remoteAddr.(*net.UDPAddr); ok && ra != nil && ra.IP != nil {
			if ra.IP.To4() != nil {
				network = "udp4"
				localAddr.IP = net.IPv4zero
			} else {
				network = "udp6"
				localAddr.IP = net.IPv6zero
			}
		}
		uc, err := net.ListenUDP(network, localAddr)
		if err != nil {
			return nil, err
		}
		pconn = uc
		owned = uc
	}

	var peerBinding [32]byte
	var gotBinding bool
	tlsCfg := &tls.Config{
		MinVersion:         tls.VersionTLS13,
		InsecureSkipVerify: true, // Authenticated via OPAQUE channel binding (or LAN LA-ID1 pin)
		NextProtos:         []string{protocol.ALPN},
		VerifyPeerCertificate: func(rawCerts [][]byte, _ [][]*x509.Certificate) error {
			if len(rawCerts) == 0 || len(rawCerts[0]) == 0 {
				return errors.New("missing peer TLS leaf certificate")
			}
			if _, err := x509.ParseCertificate(rawCerts[0]); err != nil {
				return fmt.Errorf("invalid peer TLS certificate: %w", err)
			}
			sum := sha256.Sum256(rawCerts[0])
			if opts.ExpectedCertPin != nil && sum != *opts.ExpectedCertPin {
				return errors.New("peer TLS certificate pin mismatch")
			}
			peerBinding = sum
			gotBinding = true
			return nil
		},
	}

	qt := &quicgo.Transport{Conn: pconn}
	conn, err := qt.Dial(ctx, remoteAddr, tlsCfg, buildQUICConfig(opts.TunnelMTU))
	if err != nil {
		_ = qt.Close()
		if owned != nil {
			_ = owned.Close()
		}
		return nil, err
	}
	if !gotBinding {
		_ = conn.CloseWithError(2, "missing channel binding")
		_ = qt.Close()
		if owned != nil {
			_ = owned.Close()
		}
		return nil, errors.New("TLS handshake completed without peer certificate binding")
	}

	ctrlStream, err := conn.OpenStreamSync(ctx)
	if err != nil {
		_ = conn.CloseWithError(3, "open control stream failed")
		_ = qt.Close()
		if owned != nil {
			_ = owned.Close()
		}
		return nil, err
	}

	return newSession(conn, qt, owned, ctrlStream, peerBinding, true, opts.Callbacks), nil
}

// Session wraps a connected LetsAssist QUIC session (Control, Video, and File streams).
type Session struct {
	conn      *quicgo.Conn
	qt        *quicgo.Transport
	ownedConn net.PacketConn
	isClient  bool
	binding   [32]byte
	sched     *priorityScheduler

	cbReady     chan struct{}
	cbOnce      sync.Once
	controlDone chan struct{}

	mu            sync.Mutex
	cb            SessionCallbacks
	ctrlStream    *quicgo.Stream
	videoSend     *quicgo.Stream
	fileSend      *quicgo.SendStream
	videoAllow    bool
	closed        bool
	finalizing    bool
	closedErr     error
	closeObserved bool
	closeNotified bool
	closeOnce     sync.Once
}

func hasAnyCallback(cb SessionCallbacks) bool {
	return cb.OnControlData != nil || cb.OnVideoData != nil ||
		cb.OnVideoClosed != nil || cb.OnFilePacket != nil || cb.OnClosed != nil
}

func newSession(
	conn *quicgo.Conn,
	qt *quicgo.Transport,
	owned net.PacketConn,
	ctrl *quicgo.Stream,
	binding [32]byte,
	isClient bool,
	cb SessionCallbacks,
) *Session {
	s := &Session{
		conn:        conn,
		qt:          qt,
		ownedConn:   owned,
		isClient:    isClient,
		binding:     binding,
		cbReady:     make(chan struct{}),
		controlDone: make(chan struct{}),
		cb:          cb,
		sched:       newPriorityScheduler(),
		ctrlStream:  ctrl,
		videoAllow:  isClient,
	}
	if hasAnyCallback(cb) {
		s.cbOnce.Do(func() { close(s.cbReady) })
	}
	go s.readControlLoop(ctrl)
	go s.acceptBidiStreamsLoop()
	go s.acceptUniStreamsLoop()
	go s.watchConnectionClose()
	return s
}

// BindCallbacks attaches session callbacks after Accept/Dial returns and unblocks stream readers.
func (s *Session) BindCallbacks(cb SessionCallbacks) {
	s.mu.Lock()
	s.cb = cb
	s.mu.Unlock()
	s.cbOnce.Do(func() { close(s.cbReady) })
	s.notifyClosed()
}

func (s *Session) callbacks() SessionCallbacks {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.cb
}

func (s *Session) waitCallbacksReady() bool {
	select {
	case <-s.cbReady:
		return true
	case <-s.conn.Context().Done():
		return false
	}
}

func (s *Session) ChannelBinding() [32]byte { return s.binding }
func (s *Session) RemoteAddr() net.Addr     { return s.conn.RemoteAddr() }
func (s *Session) LocalAddr() net.Addr      { return s.conn.LocalAddr() }
func (s *Session) Context() context.Context { return s.conn.Context() }

// AllowVideoReceive enables accepting an incoming peer-opened bidirectional video stream.
func (s *Session) AllowVideoReceive(allow bool) {
	s.mu.Lock()
	s.videoAllow = allow
	s.mu.Unlock()
}

// SendControl queues high-priority LAS1 control/input frame bytes.
func (s *Session) SendControl(data []byte) error {
	if len(data) == 0 {
		return nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed || s.finalizing || s.ctrlStream == nil {
		return ErrTransportClosed
	}
	return s.sched.enqueueControl(context.Background(), s.ctrlStream, data, false)
}

// SendFinal queues the final LAS1 frame, sends FIN, and gives the peer time
// to read it and close the connection. The caller owns the final Close.
func (s *Session) SendFinal(data []byte) error {
	s.mu.Lock()
	ctrl := s.ctrlStream
	if s.closed || s.finalizing || ctrl == nil {
		s.mu.Unlock()
		return ErrTransportClosed
	}
	s.finalizing = true
	s.mu.Unlock()

	ctx, cancel := context.WithTimeout(s.conn.Context(), gracefulCloseTimeout)
	defer cancel()
	deadline, _ := ctx.Deadline()
	_ = ctrl.SetWriteDeadline(deadline)
	if err := s.sched.enqueueControl(ctx, ctrl, data, true); err != nil {
		return err
	}
	if err := ctrl.Close(); err != nil {
		return err
	}
	select {
	case <-s.conn.Context().Done():
		return nil
	case <-ctx.Done():
		if s.conn.Context().Err() != nil {
			return nil
		}
		return ctx.Err()
	}
}

// TrySendDiagnostic queues low-priority diagnostic log frames when video/control queues are idle.
func (s *Session) TrySendDiagnostic(data []byte) bool {
	if len(data) == 0 {
		return true
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed || s.finalizing || s.ctrlStream == nil {
		return false
	}
	return s.sched.enqueueDiagnostic(s.ctrlStream, data) == nil
}

// OpenVideoSend opens the dedicated server-to-client bidirectional video stream.
func (s *Session) OpenVideoSend(ctx context.Context) error {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return ErrTransportClosed
	}
	if s.videoSend != nil {
		s.mu.Unlock()
		return errors.New("video send stream already open")
	}
	s.mu.Unlock()

	vs, err := s.conn.OpenStreamSync(ctx)
	if err != nil {
		return err
	}
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		_ = vs.Close()
		return ErrTransportClosed
	}
	s.videoSend = vs
	s.mu.Unlock()
	return nil
}

// SendVideo queues LAV1 encoded video wire bytes on the video stream.
func (s *Session) SendVideo(data []byte) error {
	if len(data) == 0 {
		return nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed || s.videoSend == nil {
		return ErrTransportClosed
	}
	return s.sched.enqueueVideo(s.videoSend, data)
}

// VideoQueueProgress signals that video writes left the transport queue.
// Notifications may be coalesced, so read VideoStats for the current depth.
func (s *Session) VideoQueueProgress() <-chan struct{} {
	return s.sched.videoProgress
}

// FinishVideoSend closes the send direction of the video stream cleanly.
func (s *Session) FinishVideoSend() error {
	s.mu.Lock()
	vs := s.videoSend
	s.videoSend = nil
	s.mu.Unlock()
	if vs == nil {
		return nil
	}
	return vs.Close()
}

// ResetVideo aborts any pending video sends and resets the video send stream.
func (s *Session) ResetVideo() {
	s.mu.Lock()
	vs := s.videoSend
	s.videoSend = nil
	s.sched.resetVideoQueue()
	s.mu.Unlock()
	if vs != nil {
		vs.CancelWrite(0)
		vs.CancelRead(0)
	}
}

// SetFileForeground toggles whether outgoing file frames run ahead of or behind video frames.
func (s *Session) SetFileForeground(foreground bool) {
	s.sched.setFileForeground(foreground)
}

// SendFile opens the dedicated file stream lazily. File chunks can wait for
// queue space, while signaling messages must return promptly to the reader.
func (s *Session) SendFile(ctx context.Context, frameData []byte, chunk bool) bool {
	if len(frameData) == 0 || len(frameData) > protocol.FrameHeaderSize+protocol.MaxPayloadSize {
		return false
	}
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return false
	}
	fs := s.fileSend
	s.mu.Unlock()

	if fs == nil {
		opened, err := s.conn.OpenUniStreamSync(ctx)
		if err != nil {
			return false
		}
		s.mu.Lock()
		if s.closed {
			s.mu.Unlock()
			opened.CancelWrite(1)
			return false
		}
		if s.fileSend == nil {
			s.fileSend = opened
		} else {
			opened.CancelWrite(1)
		}
		fs = s.fileSend
		s.mu.Unlock()
	}
	return s.sched.enqueueFile(ctx, fs, frameData, chunk) == nil
}

func (s *Session) PendingVideoBytes() uint64      { return s.sched.pendingVideoBytes() }
func (s *Session) VideoStats() VideoSendStats     { return s.sched.snapshotVideo() }
func (s *Session) ControlStats() ControlSendStats { return s.sched.snapshotControl() }

// Telemetry returns a snapshot of QUIC RTT, packet loss, and pending video bytes.
func (s *Session) Telemetry() PathTelemetry {
	cs := s.conn.ConnectionStats()
	return PathTelemetry{
		MinRTT:            cs.MinRTT,
		SmoothedRTT:       cs.SmoothedRTT,
		LatestRTT:         cs.LatestRTT,
		BytesSent:         cs.BytesSent,
		PacketsSent:       cs.PacketsSent,
		BytesReceived:     cs.BytesReceived,
		PacketsReceived:   cs.PacketsReceived,
		BytesLost:         cs.BytesLost,
		PacketsLost:       cs.PacketsLost,
		PendingVideoBytes: s.sched.pendingVideoBytes(),
	}
}

// Close terminates the QUIC connection and releases any owned transport/socket resources.
func (s *Session) Close() error {
	s.closeOnce.Do(func() {
		s.mu.Lock()
		s.closed = true
		s.mu.Unlock()
		_ = s.conn.CloseWithError(0, "session closed")
		s.sched.close()
		if s.qt != nil {
			_ = s.qt.Close()
		}
		if s.ownedConn != nil {
			_ = s.ownedConn.Close()
		}
	})
	return nil
}

func (s *Session) watchConnectionClose() {
	<-s.conn.Context().Done()
	err := context.Cause(s.conn.Context())
	_ = s.Close()
	<-s.controlDone
	s.mu.Lock()
	s.closedErr = err
	s.closeObserved = true
	s.mu.Unlock()
	s.notifyClosed()
}

func (s *Session) notifyClosed() {
	s.mu.Lock()
	cb := s.cb.OnClosed
	if !s.closeObserved || s.closeNotified || cb == nil {
		s.mu.Unlock()
		return
	}
	s.closeNotified = true
	err := s.closedErr
	s.mu.Unlock()
	cb(err)
}

func (s *Session) readControlLoop(st *quicgo.Stream) {
	defer close(s.controlDone)
	if !s.waitCallbacksReady() {
		return
	}
	buf := make([]byte, 32*1024)
	for {
		n, err := st.Read(buf)
		if n > 0 {
			if cb := s.callbacks(); cb.OnControlData != nil {
				chunk := make([]byte, n)
				copy(chunk, buf[:n])
				cb.OnControlData(chunk)
			}
		}
		if err != nil {
			// The peer has finished (or reset) the session's control stream.
			// Dispatch all data first so the final LAS1 reason is available.
			_ = s.conn.CloseWithError(0, "control stream closed")
			return
		}
	}
}

func (s *Session) acceptBidiStreamsLoop() {
	ctx := s.conn.Context()
	acceptedVideo := false
	for {
		st, err := s.conn.AcceptStream(ctx)
		if err != nil {
			return
		}
		s.mu.Lock()
		allow := s.videoAllow && !acceptedVideo && !s.closed
		if allow {
			acceptedVideo = true
		}
		s.mu.Unlock()
		if !allow {
			st.CancelRead(1)
			st.CancelWrite(1)
			continue
		}
		go s.readVideoLoop(st)
	}
}

func (s *Session) readVideoLoop(st *quicgo.Stream) {
	if !s.waitCallbacksReady() {
		return
	}
	defer func() {
		if cb := s.callbacks(); cb.OnVideoClosed != nil {
			cb.OnVideoClosed()
		}
	}()
	buf := make([]byte, 64*1024)
	for {
		n, err := st.Read(buf)
		if n > 0 {
			if cb := s.callbacks(); cb.OnVideoData != nil {
				chunk := make([]byte, n)
				copy(chunk, buf[:n])
				cb.OnVideoData(chunk)
			}
		}
		if err != nil {
			return
		}
	}
}

func (s *Session) acceptUniStreamsLoop() {
	ctx := s.conn.Context()
	acceptedFile := false
	for {
		rs, err := s.conn.AcceptUniStream(ctx)
		if err != nil {
			return
		}
		s.mu.Lock()
		allow := !acceptedFile && !s.closed
		if allow {
			acceptedFile = true
		}
		s.mu.Unlock()
		if !allow {
			rs.CancelRead(1)
			continue
		}
		go s.readFileLoop(rs)
	}
}

func (s *Session) readFileLoop(rs *quicgo.ReceiveStream) {
	if !s.waitCallbacksReady() {
		return
	}
	var dec protocol.ControlDecoder
	buf := make([]byte, 32*1024)
	for {
		n, err := rs.Read(buf)
		if n > 0 {
			dec.Append(buf[:n])
			for {
				frame, ok, ferr := dec.TryReadFrame()
				if ferr != nil {
					rs.CancelRead(1)
					return
				}
				if !ok {
					break
				}
				if frame.MessageType != protocol.MsgFileTransfer || len(frame.Payload) > MaxFileFramePayload {
					rs.CancelRead(1)
					return
				}
				txt, terr := protocol.DecodeTextPayload(frame)
				if terr != nil {
					rs.CancelRead(1)
					return
				}
				if cb := s.callbacks(); cb.OnFilePacket != nil {
					cb.OnFilePacket(txt)
				}
			}
			if dec.BufferedByteCount() > protocol.FrameHeaderSize+MaxFileFramePayload {
				rs.CancelRead(1)
				return
			}
		}
		if err != nil {
			if !errors.Is(err, io.EOF) {
				rs.CancelRead(1)
			}
			return
		}
	}
}
