package session

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"net"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/audit"
	"github.com/LetsAssistProject/letsassist/internal/crypto"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/transport/quic"
)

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
		rx:           make(chan memPacket, 1024),
		closedCh:     make(chan struct{}),
		deadlineWake: make(chan struct{}, 1),
	}
	b := &memPacketConn{
		local:        &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 55001},
		rx:           make(chan memPacket, 1024),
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

func (m *memPacketConn) WriteTo(p []byte, _ net.Addr) (int, error) {
	select {
	case <-m.closedCh:
		return 0, net.ErrClosed
	default:
	}
	cp := append([]byte(nil), p...)
	select {
	case m.peer.rx <- memPacket{data: cp, from: m.local}:
	default:
	}
	return len(p), nil
}

func (m *memPacketConn) Close() error {
	m.once.Do(func() { close(m.closedCh) })
	return nil
}

func (m *memPacketConn) LocalAddr() net.Addr                { return m.local }
func (m *memPacketConn) SetDeadline(t time.Time) error      { return m.SetReadDeadline(t) }
func (m *memPacketConn) SetWriteDeadline(_ time.Time) error { return nil }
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

type mockInjector struct {
	mu        sync.Mutex
	enabled   bool
	events    []protocol.RemoteInputEvent
	injectErr error
}

func (m *mockInjector) SetEnabled(en bool) {
	m.mu.Lock()
	m.enabled = en
	m.mu.Unlock()
}

func (m *mockInjector) setInjectErr(err error) {
	m.mu.Lock()
	m.injectErr = err
	m.mu.Unlock()
}

func (m *mockInjector) Inject(ev protocol.RemoteInputEvent) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.injectErr != nil {
		return m.injectErr
	}
	m.events = append(m.events, ev)
	return nil
}

func (m *mockInjector) snapshot() (bool, []protocol.RemoteInputEvent) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]protocol.RemoteInputEvent, len(m.events))
	copy(out, m.events)
	return m.enabled, out
}

type mockClipboard struct {
	mu   sync.Mutex
	text string
	seq  uint64
}

func (m *mockClipboard) Sequence() uint64 {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.seq
}

func (m *mockClipboard) ReadText() (string, uint64, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.text, m.seq, m.text != ""
}

func (m *mockClipboard) WriteText(t string) uint64 {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.seq++
	m.text = t
	return m.seq
}

func (m *mockClipboard) ClearIfUnchanged(expected string, expectedSeq uint64) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.seq != expectedSeq || m.text != expected {
		return false
	}
	m.seq++
	m.text = ""
	return true
}

func waitForState(t *testing.T, c *Controller, target State, timeout time.Duration) {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if c.State() == target {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for state %v (current: %v)", target, c.State())
}

func TestSessionClipboardSecretLeaseAndNoEcho(t *testing.T) {
	native := &mockClipboard{}
	// Pre-existing secret before session starts must NEVER be exported.
	native.WriteText("pre-session-private-notes")

	var sent []string
	clip := NewSessionClipboard(native, func(txt string) error {
		sent = append(sent, txt)
		return nil
	})

	t0 := time.Now()
	clip.Poll(true, t0)
	if len(sent) != 0 {
		t.Fatalf("expected pre-session clipboard not to be exported, got %v", sent)
	}

	// Copy temporary password with 60s lease -> must NOT be exported over wire!
	clip.CopyPassword("ABCD1234", t0.Add(time.Second))
	clip.Poll(true, t0.Add(2*time.Second))
	if len(sent) != 0 {
		t.Fatalf("copied temporary password leaked over session clipboard: %v", sent)
	}

	// Simulate 61 seconds passing -> password auto-clears from local OS clipboard!
	clip.Poll(true, t0.Add(62*time.Second))
	if txt, _, ok := native.ReadText(); ok || txt != "" {
		t.Fatalf("expected leased temporary password to be cleared after 60s, got %q", txt)
	}

	// User copies normal text during ready session -> exported once!
	native.WriteText("hello from local user")
	clip.Poll(true, t0.Add(63*time.Second))
	if len(sent) != 1 || sent[0] != "hello from local user" {
		t.Fatalf("expected normal clipboard export, got %v", sent)
	}

	// Apply remote clipboard text -> written locally without echoing back!
	if err := clip.ApplyRemote(true, "reply from remote peer"); err != nil {
		t.Fatalf("ApplyRemote: %v", err)
	}
	clip.Poll(true, t0.Add(64*time.Second))
	if len(sent) != 1 {
		t.Fatalf("remote clipboard echoed back to sender: %v", sent)
	}
}

func TestSessionClipboardPortalGrantAndLocalPasswordLease(t *testing.T) {
	local, portal := &mockClipboard{}, &mockClipboard{}
	var sent []string
	clip := NewSessionClipboard(local, func(text string) error {
		sent = append(sent, text)
		return nil
	})
	clip.SetSyncClipboard(portal)
	now := time.Now()
	clip.Poll(true, now) // The portal has not granted the clipboard yet.
	portal.WriteText("private text from before the grant")
	clip.Poll(true, now.Add(time.Second))
	clip.CopyPassword("temporary-password", now)
	portal.WriteText("temporary-password") // The OS has reflected the local clipboard into Wayland.
	clip.Poll(true, now.Add(2*time.Second))
	if len(sent) != 0 {
		t.Fatalf("clipboard exported pre-grant text or a password: %v", sent)
	}

	portal.WriteText("nuovo testo è 😀")
	clip.Poll(true, now.Add(3*time.Second))
	if len(sent) != 1 || sent[0] != "nuovo testo è 😀" {
		t.Fatalf("portal text was not sent: %v", sent)
	}
	if err := clip.ApplyRemote(true, "risposta à"); err != nil {
		t.Fatal(err)
	}
	clip.Poll(true, now.Add(4*time.Second))
	if text, _, _ := portal.ReadText(); text != "risposta à" || len(sent) != 1 {
		t.Fatalf("remote paste or echo suppression failed: %q, %v", text, sent)
	}
	if text, _, _ := local.ReadText(); text != "temporary-password" {
		t.Fatalf("remote paste overwrote the local lease: %q", text)
	}
	clip.Poll(true, now.Add(PasswordClipboardLifetime+time.Second))
	if text, _, _ := local.ReadText(); text != "" {
		t.Fatal("the local clipboard lease did not expire")
	}
	clip.SetSyncClipboard(nil)
	clip.Poll(true, now.Add(PasswordClipboardLifetime+2*time.Second))
	local.WriteText("local clipboard")
	clip.Poll(true, now.Add(PasswordClipboardLifetime+3*time.Second))
	if len(sent) != 2 || sent[1] != "local clipboard" {
		t.Fatalf("local clipboard was not restored: %v", sent)
	}
}

func TestSessionControllerOPAQUEControlCursorAndFileTransferE2E(t *testing.T) {
	srvConn, cliConn := newMemPacketConnPair()
	cert, expectedPin, err := crypto.EphemeralTLSCertificate()
	if err != nil {
		t.Fatal(err)
	}

	listener, err := quic.Listen(quic.ListenOptions{
		PacketConn:  srvConn,
		Certificate: cert,
		TunnelMTU:   true,
	})
	if err != nil {
		t.Fatalf("Listen: %v", err)
	}
	defer listener.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()

	var (
		rxCtrlMu sync.Mutex
		rxCtrl   *Controller
		rxFiles  *FileTransferManager

		axCtrlMu sync.Mutex
		axFiles  *FileTransferManager

		cursorCh          = make(chan protocol.RemoteCursorState, 4)
		fileBrowserOpened = make(chan struct{}, 1)
		receiverStates    = make(chan State, 10)
	)

	injector := &mockInjector{}

	srvReadyErr := make(chan error, 1)
	go func() {
		sess, aerr := listener.Accept(ctx, quic.SessionCallbacks{})
		if aerr != nil {
			srvReadyErr <- aerr
			return
		}
		ctrl, cerr := NewController(NewQUICTransportAdapter(ctx, sess), Config{
			Role:              protocol.AuthRoleReceiver,
			LocalName:         "Receiver-Mac",
			TemporaryPassword: "K9M2-7P4Q",
			AutoGrantConsent:  true,
			HasVideo:          true,
			InputInjector:     injector,
			Observer: Observer{
				OnStateChanged: func(st State, _ string) {
					receiverStates <- st
				},
				OnFilePacket: func(pkt string) {
					rxCtrlMu.Lock()
					fm := rxFiles
					rxCtrlMu.Unlock()
					if fm != nil {
						fm.HandlePacket(pkt)
					}
				},
			},
		})
		if cerr != nil {
			srvReadyErr <- cerr
			return
		}
		fm := NewFileTransferManager(ctrl, FileTransferObserver{
			OnOpenBrowserRequested: func() { fileBrowserOpened <- struct{}{} },
		})
		rxCtrlMu.Lock()
		rxCtrl = ctrl
		rxFiles = fm
		rxCtrlMu.Unlock()

		sess.BindCallbacks(quic.SessionCallbacks{
			OnControlData: ctrl.OnControlData,
			OnFilePacket:  ctrl.OnFilePacket,
			OnClosed:      ctrl.OnTransportClosed,
		})
		srvReadyErr <- ctrl.Start()
	}()

	cliSess, err := quic.Dial(ctx, srvConn.LocalAddr(), quic.DialOptions{
		PacketConn:      cliConn,
		TunnelMTU:       true,
		ExpectedCertPin: &expectedPin,
	})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer cliSess.Close()

	// Create Assistant WITHOUT upfront password to verify StateAwaitingPassword -> SupplyTemporaryPassword!
	axController, err := NewController(NewQUICTransportAdapter(ctx, cliSess), Config{
		Role:      protocol.AuthRoleAssistant,
		LocalName: "Assistant-Go",
		HasVideo:  true,
		Observer: Observer{
			OnRemoteCursor: func(cur protocol.RemoteCursorState) {
				cursorCh <- cur
			},
			OnFilePacket: func(pkt string) {
				axCtrlMu.Lock()
				fm := axFiles
				axCtrlMu.Unlock()
				if fm != nil {
					fm.HandlePacket(pkt)
				}
			},
		},
	})
	if err != nil {
		t.Fatalf("NewController(Assistant): %v", err)
	}
	axFM := NewFileTransferManager(axController, FileTransferObserver{})
	defer axFM.Close()

	axCtrlMu.Lock()
	axFiles = axFM
	axCtrlMu.Unlock()

	cliSess.BindCallbacks(quic.SessionCallbacks{
		OnControlData: axController.OnControlData,
		OnFilePacket:  axController.OnFilePacket,
		OnClosed:      axController.OnTransportClosed,
	})

	if err := axController.Start(); err != nil {
		t.Fatalf("axController.Start: %v", err)
	}
	if err := <-srvReadyErr; err != nil {
		t.Fatalf("Receiver start: %v", err)
	}
	rxCtrlMu.Lock()
	rxController := rxCtrl
	rxFM := rxFiles
	rxCtrlMu.Unlock()
	defer rxFM.Close()

	// Both peers wait for the user to enter the password before OPAQUE starts.
	waitForState(t, axController, StateAwaitingPassword, 5*time.Second)
	waitForState(t, rxController, StateAwaitingPassword, 5*time.Second)
	if err := axController.SupplyTemporaryPassword("k9m2 7p4q"); err != nil {
		t.Fatalf("SupplyTemporaryPassword: %v", err)
	}
	waitForState(t, axController, StateReady, 5*time.Second)
	waitForState(t, rxController, StateReady, 5*time.Second)
	statusTimeout := time.After(5 * time.Second)
	for _, want := range []State{StateNegotiating, StateAwaitingPassword, StateAuthenticating, StateAwaitingConsent, StateReady} {
		select {
		case got := <-receiverStates:
			if got != want {
				t.Fatalf("receiver reported %s, want %s", got, want)
			}
		case <-statusTimeout:
			t.Fatalf("receiver did not report %s", want)
		}
	}

	// Verify heartbeat PING/PONG roundtrip
	axController.Tick(time.Now())
	time.Sleep(50 * time.Millisecond)

	// 2. Remote Control grant + LAI1 input + local control suspension!
	if err := axController.RequestControl(); err != nil {
		t.Fatalf("RequestControl: %v", err)
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if rxController.GrantControl() == nil {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	// Wait for Assistant to receive MsgControlGranted
	for time.Now().Before(deadline) {
		if err := axController.SendRemoteInput(protocol.RemoteInputEvent{
			Kind:  protocol.InputKindMouseMove,
			NormX: 16384,
			NormY: 32768,
		}); err == nil {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	time.Sleep(40 * time.Millisecond)
	en, evs := injector.snapshot()
	if !en || len(evs) != 1 || evs[0].NormX != 16384 {
		t.Fatalf("expected 1 injected mouse event, enabled=%v len=%d", en, len(evs))
	}

	// Receiver suspends remote control locally (e.g. local mouse override) -> Assistant events accepted on wire sequence but NOT injected!
	if paused, changed := rxController.ToggleRemoteControlSuspension(); !paused || !changed {
		t.Fatal("expected ToggleRemoteControlSuspension to pause local injection")
	}
	if err := axController.SendRemoteInput(protocol.RemoteInputEvent{
		Kind:  protocol.InputKindMouseMove,
		NormX: 20000,
		NormY: 20000,
	}); err != nil {
		t.Fatalf("SendRemoteInput while suspended: %v", err)
	}
	time.Sleep(40 * time.Millisecond)
	_, evs = injector.snapshot()
	if len(evs) != 1 {
		t.Fatalf("expected suspended receiver not to inject event, got %d events", len(evs))
	}
	if paused, changed := rxController.SuspendRemoteControl(); !paused || changed {
		t.Fatal("local mouse activity must leave an already suspended session paused")
	}
	if rxController.State() != StateReady || axController.State() != StateReady {
		t.Fatal("suspending control must preserve the session")
	}
	// Resume local control -> next sequence number injects cleanly!
	if paused, changed := rxController.ToggleRemoteControlSuspension(); paused || !changed {
		t.Fatal("expected ToggleRemoteControlSuspension to resume local injection")
	}
	if err := axController.SendRemoteInput(protocol.RemoteInputEvent{
		Kind:  protocol.InputKindMouseMove,
		NormX: 30000,
		NormY: 40000,
	}); err != nil {
		t.Fatalf("SendRemoteInput after resume: %v", err)
	}
	time.Sleep(40 * time.Millisecond)
	_, evs = injector.snapshot()
	if len(evs) != 2 || evs[1].NormX != 30000 {
		t.Fatalf("expected resumed injection with continuous sequence, got %d events", len(evs))
	}

	// 3. LAC2 v3 Cursor Image Caching (pixels sent once, elided on second move with same ImageID!)
	bgra := bytes.Repeat([]byte{0x10, 0x20, 0x30, 0xFF}, 4*4)
	cur1 := protocol.RemoteCursorState{
		Visible:     true,
		Shape:       protocol.CursorShapeArrow,
		NormX:       1000,
		NormY:       2000,
		ImageID:     protocol.CursorImageFingerprint(4, 4, 1, 1, bgra),
		ImageWidth:  4,
		ImageHeight: 4,
		ImageHotX:   1,
		ImageHotY:   1,
		ImageBGRA:   bgra,
	}
	if err := rxController.SendRemoteCursorState(cur1); err != nil {
		t.Fatalf("SendRemoteCursorState(1): %v", err)
	}
	gotCur1 := <-cursorCh
	if !bytes.Equal(gotCur1.ImageBGRA, bgra) {
		t.Fatal("first v3 cursor state did not deliver BGRA pixels")
	}
	cur2 := cur1
	cur2.NormX = 5000
	if err := rxController.SendRemoteCursorState(cur2); err != nil {
		t.Fatalf("SendRemoteCursorState(2): %v", err)
	}
	gotCur2 := <-cursorCh
	if gotCur2.NormX != 5000 || !bytes.Equal(gotCur2.ImageBGRA, bgra) {
		t.Fatal("second v3 cursor state failed to restore cached BGRA pixels after wire elision")
	}

	// 4. Full E2E FileTransferManager over dedicated QUIC unidirectional file stream!
	if err := axFM.RequestOpenBrowser(ctx); err != nil {
		t.Fatalf("RequestOpenBrowser: %v", err)
	}
	select {
	case <-fileBrowserOpened:
	case <-time.After(time.Second):
		t.Fatal("assisted peer did not receive the browser open request")
	}
	rxDir := t.TempDir()
	axDir := t.TempDir()
	// Resolve macOS /var -> /private/var symlink on temp roots so paths are real non-symlink paths!
	if eval, err := filepath.EvalSymlinks(rxDir); err == nil {
		rxDir = eval
	}
	if eval, err := filepath.EvalSymlinks(axDir); err == nil {
		axDir = eval
	}

	// Create remote subfolder via protocol
	if err := axFM.CreateDirectory(ctx, rxDir, "Uploads"); err != nil {
		t.Fatalf("CreateDirectory: %v", err)
	}
	remoteUploads := filepath.Join(rxDir, "Uploads")

	// Multi-chunk 100 KiB upload (> 3 * 32 KiB chunks) + SHA-1/SHA-256 verification
	payload := make([]byte, 100*1024+321)
	_, _ = rand.Read(payload)
	localSrc := filepath.Join(axDir, "report.bin")
	if err := os.WriteFile(localSrc, payload, 0o600); err != nil {
		t.Fatal(err)
	}

	final1, err := axFM.UploadFile(ctx, localSrc, remoteUploads)
	if err != nil {
		t.Fatalf("UploadFile(1): %v", err)
	}
	if final1 != "report.bin" {
		t.Fatalf("expected final1 == report.bin, got %q", final1)
	}

	// Upload same file again -> atomic collision suffix `report (1).bin` without overwriting!
	final2, err := axFM.UploadFile(ctx, localSrc, remoteUploads)
	if err != nil {
		t.Fatalf("UploadFile(2): %v", err)
	}
	if final2 != "report (1).bin" {
		t.Fatalf("expected collision-safe name 'report (1).bin', got %q", final2)
	}

	// List remote directory and verify both files appear
	items, err := axFM.ListDirectory(ctx, remoteUploads, false)
	if err != nil {
		t.Fatalf("ListDirectory: %v", err)
	}
	if len(items) != 2 {
		t.Fatalf("expected 2 uploaded files in remote listing, got %d (%+v)", len(items), items)
	}

	// Download `report (1).bin` back into axDir/Downloaded
	dlDir := filepath.Join(axDir, "Downloaded")
	if err := os.Mkdir(dlDir, 0o755); err != nil {
		t.Fatal(err)
	}
	dlName, err := axFM.DownloadFile(ctx, filepath.Join(remoteUploads, "report (1).bin"), dlDir)
	if err != nil {
		t.Fatalf("DownloadFile: %v", err)
	}
	dlBytes, err := os.ReadFile(filepath.Join(dlDir, dlName))
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(dlBytes, payload) {
		t.Fatal("downloaded payload does not match original 100 KiB payload")
	}

	// Symlink traversal rejection test on Unix
	if runtime.GOOS != "windows" {
		secretOutside := filepath.Join(rxDir, "outside-secret.txt")
		_ = os.WriteFile(secretOutside, []byte("top-secret"), 0o600)
		symPath := filepath.Join(remoteUploads, "evil-link.txt")
		if err := os.Symlink(secretOutside, symPath); err == nil {
			if _, err := axFM.DownloadFile(ctx, symPath, dlDir); err == nil {
				t.Fatal("expected symlink download to be rejected")
			}
			if err := axFM.DeleteEntries(ctx, remoteUploads, []string{"evil-link.txt"}); err == nil {
				t.Fatal("expected symlink deletion to be rejected")
			}
			_ = os.Remove(symPath)
		}
	}

	// Delete uploaded files cleanly
	if err := axFM.DeleteEntries(ctx, remoteUploads, []string{"report.bin", "report (1).bin"}); err != nil {
		t.Fatalf("DeleteEntries: %v", err)
	}
	afterDel, err := axFM.ListDirectory(ctx, remoteUploads, false)
	if err != nil {
		t.Fatalf("ListDirectory after delete: %v", err)
	}
	if len(afterDel) != 0 {
		t.Fatalf("expected empty directory after delete, got %+v", afterDel)
	}
}

func TestPasswordNormalizationCaseInsensitive(t *testing.T) {
	srvConn, cliConn := newMemPacketConnPair()
	cert, expectedPin, err := crypto.EphemeralTLSCertificate()
	if err != nil {
		t.Fatal(err)
	}
	listener, err := quic.Listen(quic.ListenOptions{
		PacketConn:  srvConn,
		Certificate: cert,
		TunnelMTU:   true,
	})
	if err != nil {
		t.Fatalf("Listen: %v", err)
	}
	defer listener.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()

	var (
		rxMu   sync.Mutex
		rxCtrl *Controller
	)
	srvErr := make(chan error, 1)
	go func() {
		sess, aerr := listener.Accept(ctx, quic.SessionCallbacks{})
		if aerr != nil {
			srvErr <- aerr
			return
		}
		ctrl, cerr := NewController(NewQUICTransportAdapter(ctx, sess), Config{
			Role:              protocol.AuthRoleReceiver,
			LocalName:         "Receiver-Case",
			TemporaryPassword: "a39k9psr", // canonical Pascal lowercase 8-char password
			AutoGrantConsent:  true,
		})
		if cerr != nil {
			srvErr <- cerr
			return
		}
		rxMu.Lock()
		rxCtrl = ctrl
		rxMu.Unlock()
		sess.BindCallbacks(quic.SessionCallbacks{
			OnControlData: ctrl.OnControlData,
			OnClosed:      ctrl.OnTransportClosed,
		})
		srvErr <- ctrl.Start()
	}()

	cliSess, err := quic.Dial(ctx, srvConn.LocalAddr(), quic.DialOptions{
		PacketConn:      cliConn,
		TunnelMTU:       true,
		ExpectedCertPin: &expectedPin,
	})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer cliSess.Close()

	axCtrl, err := NewController(NewQUICTransportAdapter(ctx, cliSess), Config{
		Role:      protocol.AuthRoleAssistant,
		LocalName: "Assistant-Case",
	})
	if err != nil {
		t.Fatalf("NewController(Assistant): %v", err)
	}
	cliSess.BindCallbacks(quic.SessionCallbacks{
		OnControlData: axCtrl.OnControlData,
		OnClosed:      axCtrl.OnTransportClosed,
	})
	if err := axCtrl.Start(); err != nil {
		t.Fatal(err)
	}
	if err := <-srvErr; err != nil {
		t.Fatalf("Receiver start: %v", err)
	}
	waitForState(t, axCtrl, StateAwaitingPassword, 5*time.Second)
	if err := axCtrl.SupplyTemporaryPassword("A39K-9PSR"); err != nil {
		t.Fatalf("SupplyTemporaryPassword: %v", err)
	}
	waitForState(t, axCtrl, StateReady, 5*time.Second)
	rxMu.Lock()
	rc := rxCtrl
	rxMu.Unlock()
	waitForState(t, rc, StateReady, 5*time.Second)
}

type recordingFileSender struct {
	mu   sync.Mutex
	sent []string
	onTx func(msg string)
}

func (s *recordingFileSender) SendFileMessage(_ context.Context, msg string, _ bool) bool {
	s.mu.Lock()
	s.sent = append(s.sent, msg)
	cb := s.onTx
	s.mu.Unlock()
	if cb != nil {
		cb(msg)
	}
	return true
}

func (s *recordingFileSender) SetFileForeground(_ bool) {}

func (s *recordingFileSender) packets() []string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]string(nil), s.sent...)
}

func TestFileTransferWirePreservesZeroAndEmptyFields(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	var peerFM *FileTransferManager
	senderA := &recordingFileSender{}
	fmA := NewFileTransferManager(senderA, FileTransferObserver{})
	defer fmA.Close()

	senderB := &recordingFileSender{}
	peerFM = NewFileTransferManager(senderB, FileTransferObserver{})
	defer peerFM.Close()

	senderA.onTx = func(msg string) {
		peerFM.HandlePacket(msg)
	}
	senderB.onTx = func(msg string) {
		fmA.HandlePacket(msg)
	}

	if err := fmA.SetPriorityForeground(ctx, false); err != nil {
		t.Fatalf("SetPriorityForeground: %v", err)
	}

	// Empty directory listing: verify "path":"" / "offset":0 / "showHidden":false and "items":[] / "next":-1.
	emptyDir := t.TempDir()
	if eval, err := filepath.EvalSymlinks(emptyDir); err == nil {
		emptyDir = eval
	}
	items, err := fmA.ListDirectory(ctx, emptyDir, false)
	if err != nil || len(items) != 0 {
		t.Fatalf("ListDirectory(empty): items=%+v err=%v", items, err)
	}
	// Trigger explicit root list packet with empty path to verify "path":"" as well.
	_ = fmA.sendPacket(ctx, fileWirePacket{
		Op:         "list",
		ID:         NewTransferGUID(),
		Path:       "",
		Offset:     0,
		ShowHidden: false,
	})

	// Multi-chunk 10-byte file upload to emptyDir -> verifies offer "size" and first chunk "offset":0!
	srcDir := t.TempDir()
	if eval, err := filepath.EvalSymlinks(srcDir); err == nil {
		srcDir = eval
	}
	zeroFile := filepath.Join(srcDir, "empty.txt")
	if err := os.WriteFile(zeroFile, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := fmA.uploadFileWithID(ctx, NewTransferGUID(), zeroFile, emptyDir); err != nil {
		t.Fatalf("upload 0-byte file: %v", err)
	}
	smallFile := filepath.Join(srcDir, "hello.txt")
	if err := os.WriteFile(smallFile, []byte("hello"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := fmA.UploadFile(ctx, smallFile, emptyDir); err != nil {
		t.Fatalf("UploadFile(small): %v", err)
	}
	_ = fmA.sendPacket(ctx, fileWirePacket{
		Op:          "offer",
		ID:          NewTransferGUID(),
		Name:        "empty.txt",
		Size:        0,
		Destination: "",
	})
	_ = fmA.sendPacket(ctx, fileWirePacket{
		Op:     "ack",
		ID:     NewTransferGUID(),
		Offset: 0,
	})

	joinedA := strings.Join(senderA.packets(), "\n")
	for _, want := range []string{
		`"foreground":false`,
		`"path":""`,
		`"offset":0`,
		`"showHidden":false`,
		`"size":0`,
		`"destination":""`,
	} {
		if !strings.Contains(joinedA, want) {
			t.Fatalf("outbound packets from fmA missing %s in:\n%s", want, joinedA)
		}
	}

	joinedB := strings.Join(senderB.packets(), "\n")
	for _, want := range []string{`"items":[]`, `"next":-1`} {
		if !strings.Contains(joinedB, want) {
			t.Fatalf("outbound packets from peerFM missing %s in:\n%s", want, joinedB)
		}
	}
}

type recordingSessionTransport struct {
	mu       sync.Mutex
	controls [][]byte
}

type finalControlTransport struct {
	recordingSessionTransport
	onFinal func()
}

func (r *finalControlTransport) SendFinal([]byte) error {
	r.onFinal()
	return nil
}

func TestDisconnectIgnoresHeartbeatInFlight(t *testing.T) {
	tr := &finalControlTransport{}
	ctrl, err := NewController(tr, Config{
		Role:      protocol.AuthRoleAssistant,
		LocalName: "Assistant",
	})
	if err != nil {
		t.Fatal(err)
	}
	ctrl.state = StateReady
	ctrl.sessionKey = make([]byte, crypto.OpaqueSessionKeyLen)
	tr.onFinal = func() {
		for _, kind := range []protocol.MessageType{protocol.MsgPing, protocol.MsgPong} {
			wire, err := protocol.EncodeNonceMessage(kind, 1)
			if err != nil {
				t.Fatal(err)
			}
			ctrl.OnControlData(wire)
			if got := ctrl.State(); got != StateDisconnecting {
				t.Fatalf("state during final send after %v = %v", kind, got)
			}
		}
	}
	if err := ctrl.Disconnect("test disconnect"); err != nil {
		t.Fatal(err)
	}
	if len(ctrl.sessionKey) != 0 {
		t.Fatal("disconnect retained the authentication key")
	}
}

func (r *recordingSessionTransport) ChannelBinding() [32]byte            { return [32]byte{} }
func (r *recordingSessionTransport) SendFinal([]byte) error              { return nil }
func (r *recordingSessionTransport) TrySendDiagnostic([]byte) bool       { return true }
func (r *recordingSessionTransport) OpenVideoSend(context.Context) error { return nil }
func (r *recordingSessionTransport) SendVideo([]byte) error              { return nil }
func (r *recordingSessionTransport) FinishVideoSend() error              { return nil }
func (r *recordingSessionTransport) ResetVideo()                         {}
func (r *recordingSessionTransport) SendFile(context.Context, []byte, bool) bool {
	return true
}
func (r *recordingSessionTransport) SetFileForeground(bool)    {}
func (r *recordingSessionTransport) PendingVideoBytes() uint64 { return 0 }
func (r *recordingSessionTransport) Close() error              { return nil }
func (r *recordingSessionTransport) SendControl(data []byte) error {
	r.mu.Lock()
	r.controls = append(r.controls, append([]byte(nil), data...))
	r.mu.Unlock()
	return nil
}

func TestCursorSendElisionAndUncachedFallback(t *testing.T) {
	tr := &recordingSessionTransport{}
	ctrl, err := NewController(tr, Config{
		Role:              protocol.AuthRoleReceiver,
		LocalName:         "Rec",
		TemporaryPassword: "a39k9psr",
	})
	if err != nil {
		t.Fatal(err)
	}
	ctrl.mu.Lock()
	ctrl.state = StateReady
	ctrl.localCaps = protocol.KnownCapabilities
	ctrl.peerCaps = protocol.KnownCapabilities
	ctrl.mu.Unlock()

	// Uncached ImageID != 0 with empty ImageBGRA must fall back to 16-byte v2 payload.
	if err := ctrl.SendRemoteCursorState(protocol.RemoteCursorState{
		Visible:     true,
		Shape:       protocol.CursorShapeArrow,
		Width:       16,
		Height:      16,
		ImageID:     0x12345678,
		ImageWidth:  4,
		ImageHeight: 4,
	}); err != nil {
		t.Fatalf("SendRemoteCursorState uncached fallback failed: %v", err)
	}

	pixels := bytes.Repeat([]byte{0x11, 0x22, 0x33, 0xFF}, 4*4)
	fp := protocol.CursorImageFingerprint(4, 4, 1, 1, pixels)
	curFull := protocol.RemoteCursorState{
		Visible:     true,
		Shape:       protocol.CursorShapeHand,
		Width:       16,
		Height:      16,
		ImageID:     fp,
		ImageWidth:  4,
		ImageHeight: 4,
		ImageHotX:   1,
		ImageHotY:   1,
		ImageBGRA:   pixels,
	}
	if err := ctrl.SendRemoteCursorState(curFull); err != nil {
		t.Fatalf("SendRemoteCursorState full v3 failed: %v", err)
	}
	// Repeat with same ImageID -> must elide pixels (32-byte v3 payload).
	curFull.NormX = 2000
	if err := ctrl.SendRemoteCursorState(curFull); err != nil {
		t.Fatalf("SendRemoteCursorState elided v3 failed: %v", err)
	}

	tr.mu.Lock()
	defer tr.mu.Unlock()
	if len(tr.controls) != 3 {
		t.Fatalf("expected 3 cursor control frames, got %d", len(tr.controls))
	}
	var dec protocol.ControlDecoder
	for _, raw := range tr.controls {
		dec.Append(raw)
	}
	var payloads [][]byte
	for {
		fr, ok, err := dec.TryReadFrame()
		if err != nil {
			t.Fatal(err)
		}
		if !ok {
			break
		}
		payloads = append(payloads, fr.Payload)
	}
	if len(payloads) != 3 {
		t.Fatalf("decoded %d frames; want 3", len(payloads))
	}
	if len(payloads[0]) != protocol.CursorWireV2Size {
		t.Fatalf("frame 0 (uncached empty pixels) len = %d; want %d (v2)", len(payloads[0]), protocol.CursorWireV2Size)
	}
	if len(payloads[1]) != protocol.CursorWireV3Size+len(pixels) {
		t.Fatalf("frame 1 (full v3) len = %d; want %d", len(payloads[1]), protocol.CursorWireV3Size+len(pixels))
	}
	if len(payloads[2]) != protocol.CursorWireV3Size {
		t.Fatalf("frame 2 (elided v3) len = %d; want %d", len(payloads[2]), protocol.CursorWireV3Size)
	}
}

func TestSessionCodecSelectionFallbackAndFIFOObserverOrdering(t *testing.T) {
	srvConn, cliConn := newMemPacketConnPair()
	cert, expectedPin, err := crypto.EphemeralTLSCertificate()
	if err != nil {
		t.Fatal(err)
	}

	listener, err := quic.Listen(quic.ListenOptions{
		PacketConn:  srvConn,
		Certificate: cert,
		TunnelMTU:   true,
	})
	if err != nil {
		t.Fatalf("Listen: %v", err)
	}
	defer listener.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	profiles := []protocol.VideoCodecProfile{
		protocol.CodecProfileH264Hardware,
		protocol.CodecProfileH264Software,
		protocol.CodecProfileHEVCHardware,
	}

	var (
		rxEventsMu sync.Mutex
		rxEvents   []string
		rxCodecCh  = make(chan string, 4)
		axCodecCh  = make(chan string, 4)
		rxCtrlCh   = make(chan *Controller, 1)
	)

	go func() {
		sess, aerr := listener.Accept(ctx, quic.SessionCallbacks{})
		if aerr != nil {
			return
		}
		var ctrl *Controller
		ctrl, _ = NewController(NewQUICTransportAdapter(ctx, sess), Config{
			Role:              protocol.AuthRoleReceiver,
			LocalName:         "Original-Compat-Rx",
			TemporaryPassword: "A1B2-C3D4",
			AutoGrantConsent:  true,
			HasVideo:          true,
			HevcEncode:        true,
			EncodeProfiles:    profiles,
			Observer: Observer{
				OnStateChanged: func(st State, _ string) {
					rxEventsMu.Lock()
					rxEvents = append(rxEvents, "state:"+st.String())
					rxEventsMu.Unlock()
				},
				OnVideoReceiveReady: func() {
					rxEventsMu.Lock()
					rxEvents = append(rxEvents, "video_ready")
					rxEventsMu.Unlock()
				},
				OnVideoCodecMessage: func(msg string) {
					rxCodecCh <- msg
				},
			},
		})
		sess.BindCallbacks(quic.SessionCallbacks{
			OnControlData: ctrl.OnControlData,
			OnClosed:      ctrl.OnTransportClosed,
		})
		_ = ctrl.Start()
		rxCtrlCh <- ctrl
	}()

	cliSess, err := quic.Dial(ctx, srvConn.LocalAddr(), quic.DialOptions{
		PacketConn:      cliConn,
		TunnelMTU:       true,
		ExpectedCertPin: &expectedPin,
	})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer cliSess.Close()

	axCtrl, err := NewController(NewQUICTransportAdapter(ctx, cliSess), Config{
		Role:              protocol.AuthRoleAssistant,
		LocalName:         "Go-Assistant",
		TemporaryPassword: "A1B2-C3D4",
		HasVideo:          true,
		HevcDecode:        true,
		DecodeProfiles:    profiles,
		Observer: Observer{
			OnVideoCodecMessage: func(msg string) {
				axCodecCh <- msg
			},
		},
	})
	if err != nil {
		t.Fatalf("NewController(Assistant): %v", err)
	}
	cliSess.BindCallbacks(quic.SessionCallbacks{
		OnControlData: axCtrl.OnControlData,
		OnClosed:      axCtrl.OnTransportClosed,
	})
	if err := axCtrl.Start(); err != nil {
		t.Fatal(err)
	}

	rxCtrl := <-rxCtrlCh
	waitForState(t, axCtrl, StateReady, 5*time.Second)
	waitForState(t, rxCtrl, StateReady, 5*time.Second)

	if !axCtrl.CodecSelectionNegotiated() || !rxCtrl.CodecSelectionNegotiated() {
		t.Fatalf("expected CapVideoCodecSelection negotiated on both sides (ax=%v rx=%v)",
			axCtrl.CodecSelectionNegotiated(), rxCtrl.CodecSelectionNegotiated())
	}
	if got := rxCtrl.InitialCodecProfile(); got != protocol.CodecProfileHEVCHardware {
		t.Fatalf("InitialCodecProfile = %v; want CodecProfileHEVCHardware", got)
	}

	// Announce video receive readiness immediately after StateReady -> Receiver must observe StateReady BEFORE OnVideoReceiveReady!
	if err := axCtrl.AnnounceVideoReceiveReady(); err != nil {
		t.Fatalf("AnnounceVideoReceiveReady: %v", err)
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		rxEventsMu.Lock()
		n := len(rxEvents)
		last := ""
		if n > 0 {
			last = rxEvents[n-1]
		}
		rxEventsMu.Unlock()
		if last == "video_ready" {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}

	rxEventsMu.Lock()
	evSnap := append([]string(nil), rxEvents...)
	rxEventsMu.Unlock()
	readyIdx, videoIdx := -1, -1
	for i, e := range evSnap {
		if e == "state:"+StateReady.String() {
			readyIdx = i
		}
		if e == "video_ready" {
			videoIdx = i
		}
	}
	if readyIdx == -1 || videoIdx == -1 || readyIdx > videoIdx {
		t.Fatalf("FIFO observer ordering violated: events=%v", evSnap)
	}

	// Simulate Receiver hardware HEVC fallback -> H.264 SW notification ("backend:1:2")
	backendCmd, _ := protocol.EncodeCodecCommand(protocol.CodecCmdBackend, 1, protocol.CodecProfileH264Software)
	if !rxCtrl.SendVideoCodecMessage(backendCmd) {
		t.Fatal("Receiver SendVideoCodecMessage(backend) failed")
	}
	select {
	case got := <-axCodecCh:
		if got != backendCmd {
			t.Fatalf("Assistant got %q; want %q", got, backendCmd)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for backend codec fallback message on Assistant")
	}

	// Simulate Assistant requesting explicit H.264 HW ("request:2:1") and Receiver confirming ("applied:2:1")
	reqCmd, _ := protocol.EncodeCodecCommand(protocol.CodecCmdRequest, 2, protocol.CodecProfileH264Hardware)
	if !axCtrl.SendVideoCodecMessage(reqCmd) {
		t.Fatal("Assistant SendVideoCodecMessage(request) failed")
	}
	select {
	case got := <-rxCodecCh:
		if got != reqCmd {
			t.Fatalf("Receiver got %q; want %q", got, reqCmd)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for codec request on Receiver")
	}

	appCmd, _ := protocol.EncodeCodecCommand(protocol.CodecCmdApplied, 2, protocol.CodecProfileH264Hardware)
	if !rxCtrl.SendVideoCodecMessage(appCmd) {
		t.Fatal("Receiver SendVideoCodecMessage(applied) failed")
	}
	select {
	case got := <-axCodecCh:
		if got != appCmd {
			t.Fatalf("Assistant got %q; want %q", got, appCmd)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for applied codec confirmation on Assistant")
	}

	// Verify PeerDisconnectReason is preserved when Receiver disconnects with an explicit diagnostic reason!
	_ = rxCtrl.Disconnect("Screen video startup failed")
	waitForState(t, axCtrl, StateIdle, 5*time.Second)
	if got := axCtrl.PeerDisconnectReason(); got != "Screen video startup failed" {
		t.Fatalf("PeerDisconnectReason = %q; want %q", got, "Screen video startup failed")
	}
}

func TestSessionDenyControlAndInjectorRevocation(t *testing.T) {
	srvConn, cliConn := newMemPacketConnPair()
	cert, expectedPin, err := crypto.EphemeralTLSCertificate()
	if err != nil {
		t.Fatal(err)
	}

	listener, err := quic.Listen(quic.ListenOptions{
		PacketConn:  srvConn,
		Certificate: cert,
		TunnelMTU:   true,
	})
	if err != nil {
		t.Fatalf("Listen: %v", err)
	}
	defer listener.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	inj := &mockInjector{}
	rxCtrlCh := make(chan *Controller, 1)
	rxMsgCh := make(chan protocol.MessageType, 8)
	type msgDetail struct {
		mt     protocol.MessageType
		detail string
	}
	axMsgCh := make(chan msgDetail, 8)

	go func() {
		sess, aerr := listener.Accept(ctx, quic.SessionCallbacks{})
		if aerr != nil {
			return
		}
		ctrl, _ := NewController(NewQUICTransportAdapter(ctx, sess), Config{
			Role:              protocol.AuthRoleReceiver,
			LocalName:         "Mac-Assisted",
			TemporaryPassword: "A1B2-C3D4",
			AutoGrantConsent:  true,
			InputInjector:     inj,
			Observer: Observer{
				OnMessage: func(mt protocol.MessageType, _ string) {
					switch mt {
					case protocol.MsgControlRequest, protocol.MsgControlGranted, protocol.MsgControlDenied, protocol.MsgControlRevoked:
						rxMsgCh <- mt
					}
				},
			},
		})
		sess.BindCallbacks(quic.SessionCallbacks{
			OnControlData: ctrl.OnControlData,
			OnClosed:      ctrl.OnTransportClosed,
		})
		_ = ctrl.Start()
		rxCtrlCh <- ctrl
	}()

	cliSess, err := quic.Dial(ctx, srvConn.LocalAddr(), quic.DialOptions{
		PacketConn:      cliConn,
		TunnelMTU:       true,
		ExpectedCertPin: &expectedPin,
	})
	if err != nil {
		t.Fatalf("Dial: %v", err)
	}
	defer cliSess.Close()

	axCtrl, err := NewController(NewQUICTransportAdapter(ctx, cliSess), Config{
		Role:              protocol.AuthRoleAssistant,
		LocalName:         "Go-Assistant",
		TemporaryPassword: "A1B2-C3D4",
		Observer: Observer{
			OnMessage: func(mt protocol.MessageType, detail string) {
				switch mt {
				case protocol.MsgControlRequest, protocol.MsgControlGranted, protocol.MsgControlDenied, protocol.MsgControlRevoked:
					axMsgCh <- msgDetail{mt: mt, detail: detail}
				}
			},
		},
	})
	if err != nil {
		t.Fatalf("NewController(Assistant): %v", err)
	}
	cliSess.BindCallbacks(quic.SessionCallbacks{
		OnControlData: axCtrl.OnControlData,
		OnClosed:      axCtrl.OnTransportClosed,
	})
	if err := axCtrl.Start(); err != nil {
		t.Fatal(err)
	}

	rxCtrl := <-rxCtrlCh
	waitForState(t, axCtrl, StateReady, 5*time.Second)
	waitForState(t, rxCtrl, StateReady, 5*time.Second)

	// 1. Verify LAI1 byte 5 uses 1..5 ordinals matching LetsAssist 1.0.0.
	for i, kind := range []protocol.InputKind{
		protocol.InputKindMouseMove,
		protocol.InputKindMouseButton,
		protocol.InputKindMouseWheel,
		protocol.InputKindKey,
		protocol.InputKindText,
	} {
		ev := protocol.RemoteInputEvent{Kind: kind}
		if kind == protocol.InputKindMouseButton {
			ev.Action = protocol.InputActionPress
			ev.Button = protocol.MouseButtonLeft
		} else if kind == protocol.InputKindMouseWheel {
			ev.WheelDelta = 120
		} else if kind == protocol.InputKindKey {
			ev.Action = protocol.InputActionPress
			ev.HIDUsagePage = 7
			ev.HIDUsageID = 4
		} else if kind == protocol.InputKindText {
			ev.CodePoint = 'A'
		}
		wire, err := protocol.EncodeRemoteInputEvent(ev)
		if err != nil {
			t.Fatalf("EncodeRemoteInputEvent(%d): %v", kind, err)
		}
		wantByte := byte(i + 1)
		if wire[5] != wantByte {
			t.Fatalf("LAI1 byte 5 for %d = %d; want %d", kind, wire[5], wantByte)
		}
	}

	// 2. DenyControl must reject control cleanly while keeping both sides in StateReady.
	if err := axCtrl.RequestControl(); err != nil {
		t.Fatalf("RequestControl #1: %v", err)
	}
	select {
	case mt := <-rxMsgCh:
		if mt != protocol.MsgControlRequest {
			t.Fatalf("receiver got %v; want MsgControlRequest", mt)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for MsgControlRequest #1")
	}
	const denyReason = "Accessibility permission is required in macOS System Settings"
	if err := rxCtrl.DenyControl(denyReason); err != nil {
		t.Fatalf("DenyControl: %v", err)
	}
	// Drain receiver's MsgControlDenied notification before #2.
	select {
	case mt := <-rxMsgCh:
		if mt != protocol.MsgControlDenied {
			t.Fatalf("receiver got %v; want MsgControlDenied", mt)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for receiver MsgControlDenied")
	}
	select {
	case got := <-axMsgCh:
		if got.mt != protocol.MsgControlDenied || got.detail != denyReason {
			t.Fatalf("assistant got (%v, %q); want (MsgControlDenied, %q)", got.mt, got.detail, denyReason)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for assistant MsgControlDenied")
	}
	if axCtrl.State() != StateReady || rxCtrl.State() != StateReady {
		t.Fatalf("session closed after DenyControl: ax=%v rx=%v", axCtrl.State(), rxCtrl.State())
	}

	// 3. Re-request and grant control, then deliver live input and trigger mid-session Inject error.
	if err := axCtrl.RequestControl(); err != nil {
		t.Fatalf("RequestControl #2: %v", err)
	}
	select {
	case mt := <-rxMsgCh:
		if mt != protocol.MsgControlRequest {
			t.Fatalf("receiver got %v; want MsgControlRequest #2", mt)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for MsgControlRequest #2")
	}
	if err := rxCtrl.GrantControl(); err != nil {
		t.Fatalf("GrantControl: %v", err)
	}
	select {
	case got := <-axMsgCh:
		if got.mt != protocol.MsgControlGranted {
			t.Fatalf("assistant got %v; want MsgControlGranted", got.mt)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for MsgControlGranted")
	}

	if err := axCtrl.SendRemoteInput(protocol.RemoteInputEvent{
		Kind:  protocol.InputKindMouseMove,
		NormX: 30000,
		NormY: 40000,
	}); err != nil {
		t.Fatalf("SendRemoteInput(move): %v", err)
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		enabled, evs := inj.snapshot()
		if enabled && len(evs) == 1 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if enabled, evs := inj.snapshot(); !enabled || len(evs) != 1 || evs[0].Kind != protocol.InputKindMouseMove {
		t.Fatalf("injector snapshot = (%v, %+v); want enabled with 1 MouseMove", enabled, evs)
	}

	// 4. Inject error revokes control cleanly via MsgControlRevoked without dropping StateReady even under click burst.
	const revokeReason = "macOS Accessibility permission is required"
	inj.setInjectErr(errors.New(revokeReason))
	for _, ev := range []protocol.RemoteInputEvent{
		{Kind: protocol.InputKindMouseMove, NormX: 31000, NormY: 41000},
		{Kind: protocol.InputKindMouseButton, Action: protocol.InputActionPress, Button: protocol.MouseButtonLeft, NormX: 31000, NormY: 41000},
		{Kind: protocol.InputKindMouseButton, Action: protocol.InputActionRelease, Button: protocol.MouseButtonLeft, NormX: 31000, NormY: 41000},
	} {
		_ = axCtrl.SendRemoteInput(ev)
	}

	select {
	case mt := <-rxMsgCh:
		if mt != protocol.MsgControlRevoked {
			t.Fatalf("receiver got %v; want MsgControlRevoked", mt)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for receiver MsgControlRevoked")
	}
	select {
	case got := <-axMsgCh:
		if got.mt != protocol.MsgControlRevoked || got.detail != revokeReason {
			t.Fatalf("assistant got (%v, %q); want (MsgControlRevoked, %q)", got.mt, got.detail, revokeReason)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for assistant MsgControlRevoked")
	}

	time.Sleep(50 * time.Millisecond)
	if axCtrl.State() != StateReady || rxCtrl.State() != StateReady {
		t.Fatalf("session dropped after Inject error: ax=%v rx=%v", axCtrl.State(), rxCtrl.State())
	}
	if enabled, _ := inj.snapshot(); enabled {
		t.Fatal("expected injector to be disabled after revocation")
	}
	if err := axCtrl.SendRemoteInput(protocol.RemoteInputEvent{Kind: protocol.InputKindMouseMove}); err == nil {
		t.Fatal("expected SendRemoteInput to fail after MsgControlRevoked")
	}

	// 5. Abrupt transport close without MSG_DISCONNECT must still preserve a generic PeerDisconnectReason.
	_ = cliSess.Close()
	waitForState(t, rxCtrl, StateIdle, 5*time.Second)
	if got := rxCtrl.PeerDisconnectReason(); got != "Connection closed by remote peer" {
		t.Fatalf("PeerDisconnectReason after abrupt close = %q; want %q", got, "Connection closed by remote peer")
	}
}

func TestDisplayChangeResumesOnlyActiveInput(t *testing.T) {
	input := &mockInjector{enabled: true}
	ctrl := &Controller{
		cfg:            Config{Role: protocol.AuthRoleReceiver, InputInjector: input},
		state:          StateReady,
		localCaps:      protocol.CapRemoteInputReceive,
		peerCaps:       protocol.CapRemoteInputSend,
		controlGranted: true,
	}
	ctrl.WithInputPausedForDisplay(func() bool {
		if input.enabled {
			t.Fatal("the injector must release input before the display changes")
		}
		return true
	})
	if !input.enabled {
		t.Fatal("an active grant should resume when capture restarts")
	}

	ctrl.WithInputPausedForDisplay(func() bool {
		ctrl.SuspendRemoteControl()
		return true
	})
	if input.enabled {
		t.Fatal("a suspension during the display change was lost")
	}
	ctrl.ToggleRemoteControlSuspension()
	ctrl.WithInputPausedForDisplay(func() bool { return false })
	if input.enabled {
		t.Fatal("a failed capture restart must not re-enable input")
	}
}

type busyClipboard struct {
	mockClipboard
	locked bool
}

func (b *busyClipboard) ReadText() (string, uint64, bool) {
	if b.locked {
		return "", 0, false
	}
	return b.mockClipboard.ReadText()
}

func (b *busyClipboard) ClearIfUnchanged(text string, rev uint64) bool {
	return !b.locked && b.mockClipboard.ClearIfUnchanged(text, rev)
}

func TestSessionClipboardBusyLeaseAndRecopy(t *testing.T) {
	native := &busyClipboard{}
	var sent []string
	clip := NewSessionClipboard(native, func(text string) error {
		sent = append(sent, text)
		return nil
	})
	start := time.Now()
	native.WriteText("baseline")
	clip.SetActive(true)
	clip.CopyPassword("otp", start)
	native.locked = true
	expired := start.Add(PasswordClipboardLifetime)
	clip.Poll(true, expired)
	native.locked = false
	clip.Poll(true, expired.Add(time.Second))
	if text, _, _ := native.ReadText(); text != "otp" || len(sent) != 0 {
		t.Fatal("lease should stay private until the retry")
	}
	clip.Poll(true, expired.Add(PasswordClipboardRetry))
	if text, _, _ := native.ReadText(); text != "" || len(sent) != 0 {
		t.Fatal("lease retry should clear the unchanged password")
	}

	later := expired.Add(time.Minute)
	clip.CopyPassword("new otp", later)
	native.WriteText("new otp")
	clip.SetActive(false)
	clip.Poll(false, later.Add(PasswordClipboardLifetime))
	if text, _, _ := native.ReadText(); text != "new otp" {
		t.Fatal("a different clipboard revision must not be cleared")
	}

	clip.SetActive(true)
	native.WriteText("latest user copy")
	native.locked = true
	clip.Poll(true, later.Add(time.Minute))
	native.locked = false
	clip.Poll(true, later.Add(time.Minute+ClipboardPollInterval))
	if len(sent) != 1 || sent[0] != "latest user copy" {
		t.Fatalf("busy read should not consume the pending revision, sent %v", sent)
	}
}

type noopTransport struct {
	mu     sync.Mutex
	closed bool
}

func (t *noopTransport) ChannelBinding() [32]byte                      { return [32]byte{} }
func (t *noopTransport) SendControl([]byte) error                      { return nil }
func (t *noopTransport) SendFinal([]byte) error                        { return nil }
func (t *noopTransport) TrySendDiagnostic([]byte) bool                 { return false }
func (t *noopTransport) OpenVideoSend(context.Context) error           { return nil }
func (t *noopTransport) SendVideo([]byte) error                        { return nil }
func (t *noopTransport) FinishVideoSend() error                        { return nil }
func (t *noopTransport) ResetVideo()                                   {}
func (t *noopTransport) SendFile(context.Context, []byte, bool) bool   { return true }
func (t *noopTransport) SetFileForeground(bool)                        {}
func (t *noopTransport) PendingVideoBytes() uint64                     { return 0 }
func (t *noopTransport) Close() error {
	t.mu.Lock()
	t.closed = true
	t.mu.Unlock()
	return nil
}

func TestPreAuthDisconnectRecordsAuthenticationFailure(t *testing.T) {
	throttle := audit.NewAuthenticationThrottle()
	tr := &noopTransport{}
	pw, err := crypto.GenerateTemporaryPassword()
	if err != nil {
		t.Fatal(err)
	}
	ctrl, err := NewController(tr, Config{
		Role:              protocol.AuthRoleReceiver,
		LocalName:         "Receiver",
		TemporaryPassword: pw,
		Throttle:          throttle,
	})
	if err != nil {
		t.Fatal(err)
	}
	ctrl.mu.Lock()
	ctrl.state = StateAuthenticating
	ctrl.mu.Unlock()

	wire, err := protocol.EncodeTextMessage(protocol.MsgDisconnect, "abort")
	if err != nil {
		t.Fatal(err)
	}
	ctrl.OnControlData(wire)

	if throttle.Failures() != 1 || throttle.RemainingDelay(time.Now()) <= 0 {
		t.Fatalf("expected pre-auth MsgDisconnect to count toward AuthenticationThrottle, got failures=%d delay=%v",
			throttle.Failures(), throttle.RemainingDelay(time.Now()))
	}
}

func TestCachedV3CursorDimensionMismatchRejected(t *testing.T) {
	tr := &noopTransport{}
	ctrl, err := NewController(tr, Config{
		Role:      protocol.AuthRoleAssistant,
		LocalName: "Assistant",
	})
	if err != nil {
		t.Fatal(err)
	}
	bgra := bytes.Repeat([]byte{0x10, 0x20, 0x30, 0xFF}, 4*4)
	imgID := protocol.CursorImageFingerprint(4, 4, 1, 1, bgra)
	ctrl.mu.Lock()
	ctrl.state = StateReady
	ctrl.lastReceivedCursor = protocol.RemoteCursorState{
		Visible:     true,
		Shape:       protocol.CursorShapeArrow,
		ImageID:     imgID,
		ImageWidth:  4,
		ImageHeight: 4,
		ImageHotX:   1,
		ImageHotY:   1,
		ImageBGRA:   bgra,
	}
	ctrl.mu.Unlock()

	// Wire frame claims 8x8 dimensions while omitting ImageBGRA for cached 4x4 ImageID.
	bad := protocol.RemoteCursorState{
		Visible:     true,
		Shape:       protocol.CursorShapeArrow,
		NormX:       100,
		NormY:       200,
		ImageID:     imgID,
		ImageWidth:  8,
		ImageHeight: 8,
		ImageHotX:   1,
		ImageHotY:   1,
	}
	payload, err := protocol.EncodeRemoteCursorState(bad, true)
	if err != nil {
		t.Fatal(err)
	}
	ctrl.mu.Lock()
	err = ctrl.handleFrameLocked(protocol.ControlFrame{
		MessageType: protocol.MsgRemoteCursorState,
		Payload:     payload,
	})
	ctrl.mu.Unlock()
	if err == nil {
		t.Fatal("expected cached v3 cursor dimension mismatch to return an error")
	}
}
