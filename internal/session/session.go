package session

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/audit"
	"github.com/LetsAssistProject/letsassist/internal/crypto"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/transport/quic"
	"github.com/LetsAssistProject/letsassist/internal/version"
)

const (
	PasswordWaitTimeout   = 120 * time.Second
	AuthenticationTimeout = 30 * time.Second
	HeartbeatInterval     = 5 * time.Second
	HeartbeatTimeout      = 15 * time.Second
)

// State represents the LAS1 session controller lifecycle state.
type State int

const (
	StateIdle State = iota
	StateListening
	StateConnecting
	StateNegotiating
	StateAwaitingPassword
	StateAuthenticating
	StateAwaitingConsent
	StateReady
	StateDisconnecting
	StateFailed
)

func (s State) String() string {
	switch s {
	case StateIdle:
		return "Idle"
	case StateListening:
		return "Listening"
	case StateConnecting:
		return "Connecting"
	case StateNegotiating:
		return "Negotiating"
	case StateAwaitingPassword:
		return "Awaiting password"
	case StateAuthenticating:
		return "Authenticating"
	case StateAwaitingConsent:
		return "Awaiting consent"
	case StateReady:
		return "Ready"
	case StateDisconnecting:
		return "Disconnecting"
	case StateFailed:
		return "Failed"
	default:
		return "Unknown"
	}
}

// Transport abstracts the underlying connected QUIC session streams for SessionController.
type Transport interface {
	ChannelBinding() [32]byte
	SendControl(data []byte) error
	SendFinal(data []byte) error
	TrySendDiagnostic(data []byte) bool
	OpenVideoSend(ctx context.Context) error
	SendVideo(data []byte) error
	FinishVideoSend() error
	ResetVideo()
	SendFile(ctx context.Context, frameData []byte, chunk bool) bool
	SetFileForeground(foreground bool)
	PendingVideoBytes() uint64
	Close() error
}

// QUICTransportAdapter adapts *quic.Session to Transport.
type QUICTransportAdapter struct {
	ctx  context.Context
	sess *quic.Session
}

func NewQUICTransportAdapter(ctx context.Context, sess *quic.Session) *QUICTransportAdapter {
	if ctx == nil {
		ctx = context.Background()
	}
	return &QUICTransportAdapter{ctx: ctx, sess: sess}
}

func (a *QUICTransportAdapter) ChannelBinding() [32]byte      { return a.sess.ChannelBinding() }
func (a *QUICTransportAdapter) SendControl(data []byte) error { return a.sess.SendControl(data) }
func (a *QUICTransportAdapter) SendFinal(data []byte) error   { return a.sess.SendFinal(data) }
func (a *QUICTransportAdapter) TrySendDiagnostic(data []byte) bool {
	return a.sess.TrySendDiagnostic(data)
}
func (a *QUICTransportAdapter) OpenVideoSend(ctx context.Context) error {
	return a.sess.OpenVideoSend(ctx)
}
func (a *QUICTransportAdapter) SendVideo(data []byte) error { return a.sess.SendVideo(data) }
func (a *QUICTransportAdapter) FinishVideoSend() error      { return a.sess.FinishVideoSend() }
func (a *QUICTransportAdapter) ResetVideo()                 { a.sess.ResetVideo() }
func (a *QUICTransportAdapter) SendFile(ctx context.Context, frameData []byte, chunk bool) bool {
	return a.sess.SendFile(ctx, frameData, chunk)
}
func (a *QUICTransportAdapter) SetFileForeground(fg bool) { a.sess.SetFileForeground(fg) }
func (a *QUICTransportAdapter) PendingVideoBytes() uint64 { return a.sess.PendingVideoBytes() }
func (a *QUICTransportAdapter) Close() error              { return a.sess.Close() }

// InputInjector injects validated LAI1 remote mouse/keyboard events into the OS desktop.
type InputInjector interface {
	SetEnabled(enabled bool)
	Inject(ev protocol.RemoteInputEvent) error
}

// Observer receives notifications from Controller.
type Observer struct {
	OnStateChanged            func(state State, detail string)
	OnMessage                 func(msgType protocol.MessageType, detail string)
	OnClipboardText           func(text string)
	OnLogLines                func(lines string)
	OnRemoteCursor            func(cursor protocol.RemoteCursorState)
	OnVideoReceiverFeedback   func(fb protocol.VideoReceiverFeedback)
	OnVideoSenderActivity     func(act protocol.VideoSenderActivity)
	OnVideoReceiveReady       func()
	OnVideoKeyFrameRequest    func()
	OnVideoCodecMessage       func(msg string)
	OnScreenResolutionMessage func(msg string)
	OnVideoQualityMessage     func(msg string)
	OnWallpaperMessage        func(msg string)
	OnFilePacket              func(packet string)
}

// Config configures a SessionController instance for one connected peer session.
type Config struct {
	Role               protocol.AuthRole // AuthRoleReceiver or AuthRoleAssistant
	LocalName          string
	TemporaryPassword  string // Required on Receiver; optional upfront on Assistant
	Proxied            bool
	AutoGrantConsent   bool // Defaults to true in 1.0.0 (password possession grants session)
	AutoGrantControl   bool // Optional auto-grant of remote input on Receiver
	HasVideo           bool
	HevcEncode         bool
	HevcDecode         bool
	PreferH264         bool
	EncodeProfiles     []protocol.VideoCodecProfile
	DecodeProfiles     []protocol.VideoCodecProfile
	WallpaperSupported bool
	ScreenResSupported bool
	CapabilityMask     protocol.Capabilities
	InputInjector      InputInjector
	Throttle           *audit.AuthenticationThrottle
	Observer           Observer
}

type heartbeatTracker struct {
	pending  bool
	nonce    uint64
	sentAt   time.Time
	deadline time.Time
	nextPing time.Time
}

func (h *heartbeatTracker) reset() {
	h.pending = false
	h.nonce = 0
	h.sentAt = time.Time{}
	h.deadline = time.Time{}
	h.nextPing = time.Time{}
}

func (h *heartbeatTracker) startPing(nonce uint64, now time.Time) bool {
	if h.pending || (!h.nextPing.IsZero() && now.Before(h.nextPing)) {
		return false
	}
	h.pending = true
	h.nonce = nonce
	h.sentAt = now
	h.deadline = now.Add(HeartbeatTimeout)
	h.nextPing = now.Add(HeartbeatInterval)
	return true
}

func (h *heartbeatTracker) acceptPong(nonce uint64) (time.Duration, bool) {
	if !h.pending || h.nonce != nonce {
		return 0, false
	}
	rtt := time.Since(h.sentAt)
	h.pending = false
	h.nonce = 0
	h.sentAt = time.Time{}
	h.deadline = time.Time{}
	return rtt, true
}

func (h *heartbeatTracker) timedOut(now time.Time) bool {
	return h.pending && now.After(h.deadline)
}

// Controller implements the complete LAS1 v1.0 SessionController state machine
// matching LetsAssistSession.pas byte-for-byte.
type Controller struct {
	mu        sync.Mutex
	cfg       Config
	transport Transport
	decoder   protocol.ControlDecoder
	inputSeq  protocol.InputSequenceValidator
	hb        heartbeatTracker

	state          State
	localCaps      protocol.Capabilities
	peerCaps       protocol.Capabilities
	peerVersion    protocol.ProtocolVersion
	peerName       string
	localNonce     [protocol.AuthNonceSize]byte
	peerNonce      [protocol.AuthNonceSize]byte
	gotHello       bool
	gotVersion     bool
	gotCaps        bool
	gotNonce       bool
	authCtx        []byte
	tempPassword   []byte
	awaitingPW     bool
	pwWaitDeadline time.Time
	authDeadline   time.Time

	server          *crypto.OpaqueServer
	serverLogin     *crypto.OpaqueServerLogin
	clientLogin     *crypto.OpaqueClientLogin
	sessionKey      []byte
	rxAuthDone      bool
	rxAttemptLogged bool

	consentReqRecv         bool
	controlGranted         bool
	controlReqRecv         bool
	controlReqSent         bool
	controlRevokedOrDenied bool
	remoteControlSuspended bool
	inputGeometryChanging  bool
	localVideoReady        bool
	peerVideoReady         bool
	nextInputSeq           uint64
	activeCodecProfile     protocol.VideoCodecProfile
	lastSentCursorImageID  uint64
	lastReceivedCursor     protocol.RemoteCursorState
	peerDisconnectReason   string

	asyncMu     sync.Mutex
	obsQ        []func()
	obsRunning  bool
	sendQ       []sendJob
	sendRunning bool
}

type sendJob struct {
	wire []byte
	done chan error
}

func normalizePasswordBytes(code string) []byte {
	norm := crypto.NormalizeTemporaryPassword(code)
	norm = strings.ReplaceAll(norm, " ", "")
	norm = strings.ReplaceAll(norm, "-", "")
	if !crypto.CheckTemporaryPassword(norm) {
		return nil
	}
	return []byte(norm)
}

// NewController constructs a SessionController bound to transport and begins LAS1 negotiation when Start() is called.
func NewController(tr Transport, cfg Config) (*Controller, error) {
	if tr == nil {
		return nil, errors.New("transport is required")
	}
	if strings.TrimSpace(cfg.LocalName) == "" {
		cfg.LocalName = "LetsAssist"
	}
	if cfg.CapabilityMask == 0 {
		cfg.CapabilityMask = ^protocol.Capabilities(0)
	}
	if cfg.Throttle == nil {
		cfg.Throttle = audit.NewAuthenticationThrottle()
	}

	c := &Controller{
		cfg:       cfg,
		transport: tr,
		state:     StateIdle,
	}

	if cfg.Role == protocol.AuthRoleReceiver {
		if delay := cfg.Throttle.RemainingDelay(time.Now()); delay > 0 {
			return nil, fmt.Errorf("authentication retry delayed for %v", delay.Round(time.Second))
		}
		pw := normalizePasswordBytes(cfg.TemporaryPassword)
		if len(pw) == 0 {
			return nil, errors.New("receiver temporary password is required")
		}
		srv, err := crypto.NewOpaqueServer(string(pw), "")
		clear(pw)
		if err != nil {
			return nil, err
		}
		c.server = srv
	} else if cfg.TemporaryPassword != "" {
		c.tempPassword = normalizePasswordBytes(cfg.TemporaryPassword)
	}
	return c, nil
}

func (c *Controller) computeLocalCapabilitiesLocked() protocol.Capabilities {
	caps := protocol.CapClipboardText | protocol.CapProxyStatus | protocol.CapCursorImages
	if c.cfg.Proxied {
		caps |= protocol.CapProxyEnabled
	}
	if c.cfg.Observer.OnScreenResolutionMessage != nil &&
		(c.cfg.Role == protocol.AuthRoleAssistant || c.cfg.ScreenResSupported) {
		caps |= protocol.CapScreenResolution
	}
	if c.cfg.Observer.OnVideoQualityMessage != nil {
		caps |= protocol.CapVideoQuality
	}
	if c.cfg.Observer.OnWallpaperMessage != nil &&
		(c.cfg.Role == protocol.AuthRoleAssistant || c.cfg.WallpaperSupported) {
		caps |= protocol.CapDesktopWallpaper
	}
	if c.cfg.Observer.OnFilePacket != nil {
		caps |= protocol.CapFileTransferShared
	}
	if c.cfg.HasVideo && ((c.cfg.Role == protocol.AuthRoleReceiver && c.cfg.HevcEncode) ||
		(c.cfg.Role == protocol.AuthRoleAssistant && c.cfg.HevcDecode)) {
		caps |= protocol.CapVideoCodecHEVC
	}
	if c.cfg.Observer.OnVideoCodecMessage != nil && c.cfg.HasVideo {
		if c.cfg.Role == protocol.AuthRoleReceiver {
			caps |= protocol.CodecProfileCapabilities(c.cfg.EncodeProfiles)
			if len(c.cfg.EncodeProfiles) > 0 {
				caps |= protocol.CapVideoCodecSelection
			}
		} else {
			caps |= protocol.CodecProfileCapabilities(c.cfg.DecodeProfiles)
			if len(c.cfg.DecodeProfiles) > 0 {
				caps |= protocol.CapVideoCodecSelection
			}
		}
	}
	if c.cfg.PreferH264 {
		caps |= protocol.CapVideoPreferH264
		caps &^= protocol.CapVideoCodecHEVC
	}
	if c.cfg.Role == protocol.AuthRoleReceiver {
		if c.cfg.HasVideo {
			caps |= protocol.CapScreenCapture |
				protocol.CapRemoteCursorSend |
				protocol.CapVideoFeedbackRecv |
				protocol.CapVideoSenderActivity |
				protocol.CapVideoCodecH264
		}
		if c.cfg.InputInjector != nil {
			caps |= protocol.CapRemoteInputReceive
		}
	} else {
		if c.cfg.HasVideo {
			caps |= protocol.CapScreenView |
				protocol.CapRemoteCursorReceive |
				protocol.CapVideoFeedbackSend |
				protocol.CapVideoSenderActivity |
				protocol.CapVideoCodecH264
		}
		caps |= protocol.CapRemoteInputSend
	}
	return caps & c.cfg.CapabilityMask
}

// Start sends the initial LAS1 negotiation burst (HELLO, PROTOCOL_VERSION, SESSION_CAPABILITIES, AUTH_NONCE).
func (c *Controller) Start() error {
	c.mu.Lock()
	c.pwWaitDeadline = time.Now().Add(PasswordWaitTimeout)
	c.authDeadline = time.Time{}
	c.localCaps = c.computeLocalCapabilitiesLocked()
	if _, err := rand.Read(c.localNonce[:]); err != nil {
		c.mu.Unlock()
		return err
	}
	c.setStateLocked(StateNegotiating, "Exchanging protocol identity, capabilities, and authentication nonce")

	helloWire, err1 := protocol.EncodeTextMessage(protocol.MsgHello, c.cfg.LocalName)
	verWire, err2 := protocol.EncodeProtocolVersionFrame()
	capsWire, err3 := protocol.EncodeSessionCapabilitiesFrame(c.localCaps)
	nonceWire, err4 := protocol.EncodeAuthenticationMessage(protocol.MsgAuthNonce, c.localNonce[:])
	if err := errors.Join(err1, err2, err3, err4); err != nil {
		c.mu.Unlock()
		return err
	}
	ch1 := c.enqueueSyncLocked(helloWire)
	ch2 := c.enqueueSyncLocked(verWire)
	ch3 := c.enqueueSyncLocked(capsWire)
	ch4 := c.enqueueSyncLocked(nonceWire)
	c.tryStartAuthenticationLocked()
	c.mu.Unlock()

	for _, ch := range []<-chan error{ch1, ch2, ch3, ch4} {
		if err := <-ch; err != nil {
			return err
		}
	}
	return nil
}

func (c *Controller) State() State {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.state
}

func (c *Controller) PeerName() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.peerName
}

func (c *Controller) LocalCapabilities() protocol.Capabilities {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.localCaps
}

func (c *Controller) PeerCapabilities() protocol.Capabilities {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.peerCaps
}

func (c *Controller) NegotiatedVideoCodec() protocol.NegotiatedVideoCodec {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.activeCodecProfile != protocol.CodecProfileNone {
		return protocol.CodecProfileCodec(c.activeCodecProfile)
	}
	return protocol.NegotiateVideoCodec(c.localCaps, c.peerCaps)
}

func (c *Controller) PeerDisconnectReason() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.peerDisconnectReason
}

func (c *Controller) AvailableCodecProfiles() []protocol.VideoCodecProfile {
	c.mu.Lock()
	defer c.mu.Unlock()
	return protocol.SessionCodecProfiles(c.localCaps, c.peerCaps)
}

func (c *Controller) InitialCodecProfile() protocol.VideoCodecProfile {
	c.mu.Lock()
	defer c.mu.Unlock()
	return protocol.DefaultCodecProfile(c.localCaps, c.peerCaps)
}

func (c *Controller) ActiveCodecProfile() protocol.VideoCodecProfile {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.activeCodecProfile
}

func (c *Controller) CodecSelectionNegotiated() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.state == StateReady && len(protocol.SessionCodecProfiles(c.localCaps, c.peerCaps)) > 0
}

func (c *Controller) ConfirmCodecProfile(profile protocol.VideoCodecProfile) {
	if profile < protocol.CodecProfileH264Hardware || profile > protocol.CodecProfileHEVCSoftware {
		return
	}
	c.mu.Lock()
	c.activeCodecProfile = profile
	c.mu.Unlock()
}

func containsCodecProfile(list []protocol.VideoCodecProfile, target protocol.VideoCodecProfile) bool {
	for _, p := range list {
		if p == target {
			return true
		}
	}
	return false
}

// SendVideoCodecMessage validates and sends a MsgVideoCodec text command ("<cmd>:<rev>:<profile>").
func (c *Controller) SendVideoCodecMessage(msg string) bool {
	cmd, _, prof, ok := protocol.DecodeCodecCommand(msg)
	if !ok {
		return false
	}
	wire, err := protocol.EncodeTextMessage(protocol.MsgVideoCodec, msg)
	if err != nil {
		return false
	}
	c.mu.Lock()
	avail := protocol.SessionCodecProfiles(c.localCaps, c.peerCaps)
	ready := c.state == StateReady && len(avail) > 0 && containsCodecProfile(avail, prof)
	if ready {
		if c.cfg.Role == protocol.AuthRoleAssistant {
			ready = cmd == protocol.CodecCmdRequest
		} else {
			ready = cmd == protocol.CodecCmdApplied || cmd == protocol.CodecCmdError || cmd == protocol.CodecCmdBackend
		}
	}
	if !ready {
		c.mu.Unlock()
		return false
	}
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch == nil
}

// SendVideoQualityMessage validates and sends a MsgVideoQuality request or reply.
func (c *Controller) SendVideoQualityMessage(msg string) bool {
	wire, err := protocol.EncodeTextMessage(protocol.MsgVideoQuality, msg)
	if err != nil {
		return false
	}
	c.mu.Lock()
	ok := c.state == StateReady && ((c.localCaps & c.peerCaps & protocol.CapVideoQuality) != 0) &&
		validVideoQualityText(msg, c.cfg.Role == protocol.AuthRoleAssistant)
	if !ok {
		c.mu.Unlock()
		return false
	}
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch == nil
}

// SendScreenResolutionMessage validates and sends a MsgScreenResolution request or reply.
func (c *Controller) SendScreenResolutionMessage(msg string) bool {
	rm, err := protocol.DecodeResolutionMessage(msg)
	if err != nil {
		return false
	}
	wire, err := protocol.EncodeTextMessage(protocol.MsgScreenResolution, msg)
	if err != nil {
		return false
	}
	c.mu.Lock()
	ok := false
	if c.state == StateReady && ((c.localCaps & c.peerCaps & protocol.CapScreenResolution) != 0) {
		if c.cfg.Role == protocol.AuthRoleAssistant {
			ok = c.canSendRemoteInputLocked() && (rm.Kind == protocol.ResMsgList || rm.Kind == protocol.ResMsgSet)
		} else {
			ok = c.canReceiveRemoteInputLocked() &&
				(rm.Kind == protocol.ResMsgCatalog || rm.Kind == protocol.ResMsgError || rm.Kind == protocol.ResMsgLayout)
		}
	}
	if !ok {
		c.mu.Unlock()
		return false
	}
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch == nil
}

// SendWallpaperMessage validates and sends a MsgDesktopWallpaper request or status reply.
func (c *Controller) SendWallpaperMessage(msg string) bool {
	wire, err := protocol.EncodeTextMessage(protocol.MsgDesktopWallpaper, msg)
	if err != nil {
		return false
	}
	c.mu.Lock()
	ok := false
	if c.state == StateReady && ((c.localCaps & c.peerCaps & protocol.CapDesktopWallpaper) != 0) {
		if c.cfg.Role == protocol.AuthRoleAssistant {
			ok = c.canSendRemoteInputLocked() && (msg == "hide" || msg == "show")
		} else {
			ok = msg == "hidden" || msg == "visible" || msg == "error"
		}
	}
	if !ok {
		c.mu.Unlock()
		return false
	}
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch == nil
}

func (c *Controller) AwaitingTemporaryPassword() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.awaitingPW && c.cfg.Role == protocol.AuthRoleAssistant && c.state == StateAwaitingPassword
}

// SupplyTemporaryPassword resumes Assistant OPAQUE login when State == StateAwaitingPassword.
func (c *Controller) SupplyTemporaryPassword(password string) error {
	pw := normalizePasswordBytes(password)
	if len(pw) == 0 {
		return errors.New("temporary password is empty or invalid")
	}
	c.mu.Lock()
	if c.cfg.Role != protocol.AuthRoleAssistant || !c.awaitingPW || c.state != StateAwaitingPassword {
		c.mu.Unlock()
		clear(pw)
		return errors.New("session is not waiting for a temporary password")
	}
	c.awaitingPW = false
	clear(c.tempPassword)
	c.tempPassword = pw
	err := c.startAssistantLoginLocked()
	c.mu.Unlock()
	return err
}

func (c *Controller) tryStartAuthenticationLocked() {
	if !c.gotHello || !c.gotVersion || !c.gotCaps || !c.gotNonce || len(c.authCtx) > 0 {
		return
	}
	binding := c.transport.ChannelBinding()
	localPeer := protocol.AuthPeerTranscript{
		DisplayName:  c.cfg.LocalName,
		Nonce:        c.localNonce,
		Capabilities: c.localCaps,
		Version:      protocol.ProtocolVersion{Major: version.Major, Minor: version.Minor, Patch: version.Patch},
	}
	remotePeer := protocol.AuthPeerTranscript{
		DisplayName:  c.peerName,
		Nonce:        c.peerNonce,
		Capabilities: c.peerCaps,
		Version:      c.peerVersion,
	}
	var authCtx []byte
	var err error
	if c.cfg.Role == protocol.AuthRoleReceiver {
		authCtx, err = protocol.BuildAuthenticationContext(binding, localPeer, remotePeer)
	} else {
		authCtx, err = protocol.BuildAuthenticationContext(binding, remotePeer, localPeer)
	}
	if err != nil {
		c.authFailedLocked("Failed to build authentication transcript: " + err.Error())
		return
	}
	c.authCtx = authCtx

	if c.cfg.Role == protocol.AuthRoleReceiver {
		c.setStateLocked(StateAwaitingPassword, "Waiting for the assistant to start password authentication")
		return
	}
	if len(c.tempPassword) == 0 {
		c.awaitingPW = true
		c.setStateLocked(StateAwaitingPassword, "Waiting for the temporary password of "+c.peerName)
		return
	}
	_ = c.startAssistantLoginLocked()
}

func (c *Controller) startAssistantLoginLocked() error {
	c.authDeadline = time.Now().Add(AuthenticationTimeout)
	c.setStateLocked(StateAuthenticating, "Authenticating the temporary password")
	cl, ke1, err := crypto.StartOpaqueClientLogin(string(c.tempPassword), "", c.authCtx)
	clear(c.tempPassword)
	c.tempPassword = nil
	if err != nil {
		c.authFailedLocked("OPAQUE client login start failed")
		return err
	}
	c.clientLogin = cl
	wire, err := protocol.EncodeAuthenticationMessage(protocol.MsgOpaqueCredentialRequest, ke1)
	clear(ke1)
	if err != nil {
		c.authFailedLocked(err.Error())
		return err
	}
	c.sendAsyncLocked(wire)
	return nil
}

// OnControlData feeds incoming QUIC control stream bytes into the LAS1 decoder & state machine.
func (c *Controller) OnControlData(data []byte) {
	c.mu.Lock()
	defer c.mu.Unlock()

	skippedBefore := c.decoder.SkippedFrameCount()
	c.decoder.Append(data)
	for {
		frame, ok, err := c.decoder.TryReadFrame()
		if err != nil {
			c.setStateLocked(StateFailed, err.Error())
			go func() { _ = c.transport.Close() }()
			return
		}
		if !ok {
			break
		}
		if err := c.handleFrameLocked(frame); err != nil {
			c.authFailedLocked(err.Error())
			return
		}
	}
	skippedAfter := c.decoder.SkippedFrameCount()
	if skippedAfter > skippedBefore {
		c.notifyMsgLocked(protocol.MsgProtocolVersion, fmt.Sprintf(
			"Ignored %d unknown message(s); last type %d",
			skippedAfter-skippedBefore, c.decoder.LastSkippedType(),
		))
	}
}

// OnFilePacket delivers a validated MsgFileTransfer JSON string received on the QUIC unidirectional stream.
func (c *Controller) OnFilePacket(packet string) {
	c.mu.Lock()
	ok := c.state == StateReady &&
		((c.localCaps & c.peerCaps & protocol.CapFileTransferShared) != 0) &&
		len(packet) <= quic.MaxFileFramePayload
	cb := c.cfg.Observer.OnFilePacket
	c.mu.Unlock()
	if ok && cb != nil {
		cb(packet)
	}
}

// OnTransportClosed transitions the session to StateIdle when the underlying QUIC link closes.
func (c *Controller) OnTransportClosed(err error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.state == StateReady && c.peerDisconnectReason == "" && err != nil {
		c.peerDisconnectReason = "Connection closed by remote peer"
	}
	if c.state == StateNegotiating || c.state == StateAwaitingPassword || c.state == StateAuthenticating || c.state == StateFailed {
		c.recordIncompleteReceiverAuthLocked()
	}
	c.cleanupSecretsLocked()
	c.setStateLocked(StateIdle, "Session closed")
}

func (c *Controller) handleFrameLocked(f protocol.ControlFrame) error {
	switch f.MessageType {
	case protocol.MsgHello:
		if c.gotHello {
			return errors.New("duplicate HELLO message")
		}
		name, err := protocol.DecodeTextPayload(f)
		if err != nil || len(name) == 0 || len(name) > protocol.MaxAuthDisplayNameBytes {
			return errors.New("invalid HELLO peer name")
		}
		c.gotHello = true
		c.peerName = name
		c.notifyMsgLocked(protocol.MsgHello, name)

	case protocol.MsgProtocolVersion:
		if c.gotVersion {
			return errors.New("duplicate PROTOCOL_VERSION message")
		}
		pv, err := protocol.DecodeProtocolVersionFrame(f)
		if err != nil || !protocol.IsCompatibleProtocolVersion(pv) {
			return errors.New("incompatible peer protocol version")
		}
		c.gotVersion = true
		c.peerVersion = pv
		c.notifyMsgLocked(protocol.MsgProtocolVersion, pv.String())

	case protocol.MsgSessionCapabilities:
		if c.gotCaps || (c.state != StateListening && c.state != StateConnecting && c.state != StateNegotiating) {
			return errors.New("unexpected SESSION_CAPABILITIES message")
		}
		caps, err := protocol.DecodeSessionCapabilitiesFrame(f)
		if err != nil {
			return err
		}
		c.gotCaps = true
		c.peerCaps = caps
		c.notifyMsgLocked(protocol.MsgSessionCapabilities, fmt.Sprintf("0x%016x", uint64(caps)))

	case protocol.MsgAuthNonce:
		if c.gotNonce {
			return errors.New("duplicate AUTH_NONCE message")
		}
		nonce, err := protocol.DecodeAuthenticationPayload(f)
		if err != nil {
			return err
		}
		copy(c.peerNonce[:], nonce)
		c.gotNonce = true
		c.notifyMsgLocked(protocol.MsgAuthNonce, "32-byte session nonce received")

	case protocol.MsgOpaqueCredentialRequest:
		if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateAwaitingPassword || c.server == nil {
			return errors.New("unexpected OPAQUE credential request")
		}
		ke1, err := protocol.DecodeAuthenticationPayload(f)
		if err != nil {
			return err
		}
		defer clear(ke1)
		c.authDeadline = time.Now().Add(AuthenticationTimeout)
		c.setStateLocked(StateAuthenticating, "Authenticating the temporary password")
		sl, ke2, err := c.server.StartLogin(ke1, c.authCtx)
		if err != nil {
			return errors.New("temporary password was rejected")
		}
		c.serverLogin = sl
		wire, err := protocol.EncodeAuthenticationMessage(protocol.MsgOpaqueCredentialResponse, ke2)
		clear(ke2)
		if err != nil {
			return err
		}
		c.sendAsyncLocked(wire)

	case protocol.MsgOpaqueCredentialResponse:
		if c.cfg.Role != protocol.AuthRoleAssistant || c.state != StateAuthenticating || c.clientLogin == nil {
			return errors.New("unexpected OPAQUE credential response")
		}
		ke2, err := protocol.DecodeAuthenticationPayload(f)
		if err != nil {
			return err
		}
		defer clear(ke2)
		ke3, sk, err := c.clientLogin.Finish(ke2)
		c.clientLogin = nil
		if err != nil {
			return errors.New("temporary password was rejected")
		}
		c.sessionKey = append([]byte(nil), sk[:]...)
		clear(sk[:])
		wire, err := protocol.EncodeAuthenticationMessage(protocol.MsgOpaqueCredentialFinalization, ke3)
		clear(ke3)
		if err != nil {
			return err
		}
		c.sendAsyncLocked(wire)

	case protocol.MsgOpaqueCredentialFinalization:
		if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateAuthenticating || c.serverLogin == nil {
			return errors.New("unexpected OPAQUE credential finalization")
		}
		ke3, err := protocol.DecodeAuthenticationPayload(f)
		if err != nil {
			return err
		}
		defer clear(ke3)
		sk, err := c.serverLogin.Finish(ke3)
		c.serverLogin = nil
		if err != nil {
			return errors.New("temporary password was rejected")
		}
		c.sessionKey = append([]byte(nil), sk[:]...)
		clear(sk[:])
		c.rxAuthDone = true
		c.cfg.Throttle.RecordSuccess()
		c.setStateLocked(StateAwaitingConsent, "Waiting for an authenticated consent request")
		wire, err := protocol.EncodeAuthenticationMessage(protocol.MsgAuthenticationSuccess, nil)
		if err != nil {
			return err
		}
		c.sendAsyncLocked(wire)

	case protocol.MsgAuthenticationSuccess:
		if c.cfg.Role != protocol.AuthRoleAssistant || c.state != StateAuthenticating ||
			c.clientLogin != nil || len(c.sessionKey) != crypto.OpaqueSessionKeyLen {
			return errors.New("unexpected AUTHENTICATION_SUCCESS")
		}
		if _, err := protocol.DecodeAuthenticationPayload(f); err != nil {
			return err
		}
		c.setStateLocked(StateAwaitingConsent, "Waiting for receiver consent")
		wire, err := protocol.EncodeTextMessage(protocol.MsgConsentRequest, "")
		if err != nil {
			return err
		}
		c.sendAsyncLocked(wire)

	case protocol.MsgConsentRequest:
		if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateAwaitingConsent || c.consentReqRecv {
			return errors.New("unexpected CONSENT_REQUEST")
		}
		if _, err := protocol.DecodeTextPayload(f); err != nil {
			return err
		}
		c.consentReqRecv = true
		c.notifyMsgLocked(protocol.MsgConsentRequest, "Authenticated assistant requested local consent")
		if c.cfg.AutoGrantConsent {
			c.grantConsentLocked()
		}

	case protocol.MsgConsentGranted:
		if c.cfg.Role != protocol.AuthRoleAssistant || c.state != StateAwaitingConsent {
			return errors.New("unexpected CONSENT_GRANTED")
		}
		if _, err := protocol.DecodeTextPayload(f); err != nil {
			return err
		}
		c.hb.reset()
		c.setStateLocked(StateReady, "Protocol negotiation, authentication, and local consent complete")

	case protocol.MsgConsentDenied:
		if c.cfg.Role != protocol.AuthRoleAssistant || c.state != StateAwaitingConsent {
			return errors.New("unexpected CONSENT_DENIED")
		}
		reason, _ := protocol.DecodeTextPayload(f)
		c.notifyMsgLocked(protocol.MsgConsentDenied, reason)
		c.setStateLocked(StateDisconnecting, "Receiver denied local consent")
		go func() { _ = c.transport.Close() }()

	case protocol.MsgPing:
		if c.state == StateDisconnecting && len(c.sessionKey) == crypto.OpaqueSessionKeyLen {
			return nil
		}
		if c.state != StateReady {
			return errors.New("PING received before session ready")
		}
		nonce, err := protocol.DecodeNonceFrame(f)
		if err != nil {
			return err
		}
		pong, err := protocol.EncodeNonceMessage(protocol.MsgPong, nonce)
		if err == nil {
			c.sendAsyncLocked(pong)
		}

	case protocol.MsgPong:
		if c.state == StateDisconnecting && len(c.sessionKey) == crypto.OpaqueSessionKeyLen {
			return nil
		}
		if c.state != StateReady {
			return errors.New("PONG received before session ready")
		}
		nonce, err := protocol.DecodeNonceFrame(f)
		if err != nil {
			return err
		}
		if _, ok := c.hb.acceptPong(nonce); !ok {
			return errors.New("unexpected PONG nonce")
		}

	case protocol.MsgDisconnect:
		reason, _ := protocol.DecodeTextPayload(f)
		c.peerDisconnectReason = strings.TrimSpace(reason)
		if c.state == StateNegotiating || c.state == StateAwaitingPassword || c.state == StateAuthenticating || c.state == StateFailed {
			c.recordIncompleteReceiverAuthLocked()
		}
		c.cleanupSecretsLocked()
		c.notifyMsgLocked(protocol.MsgDisconnect, reason)
		c.setStateLocked(StateDisconnecting, "Peer requested disconnect")
		go func() { _ = c.transport.Close() }()

	case protocol.MsgVideoReceiveReady:
		if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateReady ||
			(c.localCaps&protocol.CapScreenCapture) == 0 || (c.peerCaps&protocol.CapScreenView) == 0 || len(f.Payload) != 0 {
			return errors.New("unexpected VIDEO_RECEIVE_READY")
		}
		c.peerVideoReady = true
		if cb := c.cfg.Observer.OnVideoReceiveReady; cb != nil {
			c.enqueueObserver(cb)
		}

	case protocol.MsgVideoKeyFrameRequest:
		if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateReady || !c.peerVideoReady || len(f.Payload) != 0 {
			return errors.New("unexpected VIDEO_KEY_FRAME_REQUEST")
		}
		if cb := c.cfg.Observer.OnVideoKeyFrameRequest; cb != nil {
			c.enqueueObserver(cb)
		}

	case protocol.MsgVideoSenderActivity:
		if c.cfg.Role != protocol.AuthRoleAssistant || c.state != StateReady || !c.localVideoReady {
			return errors.New("unexpected VIDEO_SENDER_ACTIVITY")
		}
		act, err := protocol.DecodeVideoSenderActivityFrame(f)
		if err != nil {
			return err
		}
		if cb := c.cfg.Observer.OnVideoSenderActivity; cb != nil {
			c.enqueueObserver(func() { cb(act) })
		}

	case protocol.MsgVideoReceiverFeedback:
		if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateReady || !c.peerVideoReady {
			return errors.New("unexpected VIDEO_RECEIVER_FEEDBACK")
		}
		fb, err := protocol.DecodeVideoReceiverFeedbackFrame(f)
		if err != nil {
			return err
		}
		if cb := c.cfg.Observer.OnVideoReceiverFeedback; cb != nil {
			c.enqueueObserver(func() { cb(fb) })
		}

	case protocol.MsgControlRequest:
		if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateReady || c.controlReqRecv || c.controlGranted ||
			(c.localCaps&protocol.CapRemoteInputReceive) == 0 || (c.peerCaps&protocol.CapRemoteInputSend) == 0 {
			return errors.New("unexpected CONTROL_REQUEST")
		}
		c.controlReqRecv = true
		c.notifyMsgLocked(protocol.MsgControlRequest, "Authenticated assistant requested remote control")
		if c.cfg.AutoGrantControl {
			c.grantControlLocked()
		}

	case protocol.MsgControlGranted:
		if c.cfg.Role != protocol.AuthRoleAssistant || c.state != StateReady || !c.controlReqSent || c.controlGranted {
			return errors.New("unexpected CONTROL_GRANTED")
		}
		c.controlReqSent = false
		c.controlGranted = true
		c.notifyMsgLocked(protocol.MsgControlGranted, "Receiver enabled remote control")

	case protocol.MsgControlDenied:
		if c.cfg.Role != protocol.AuthRoleAssistant || c.state != StateReady || !c.controlReqSent || c.controlGranted {
			return errors.New("unexpected CONTROL_DENIED")
		}
		c.controlReqSent = false
		reason, _ := protocol.DecodeTextPayload(f)
		c.notifyMsgLocked(protocol.MsgControlDenied, reason)

	case protocol.MsgControlRevoked:
		if c.state != StateReady || !c.controlGranted {
			return errors.New("unexpected CONTROL_REVOKED")
		}
		c.controlGranted = false
		c.remoteControlSuspended = false
		c.controlReqRecv = false
		c.controlReqSent = false
		c.disableInjectorLocked()
		reason, _ := protocol.DecodeTextPayload(f)
		c.notifyMsgLocked(protocol.MsgControlRevoked, reason)

	case protocol.MsgRemoteInputEvent:
		canRecv := c.canReceiveRemoteInputLocked()
		suspended := c.isRemoteControlSuspendedLocked()
		if (!canRecv && !suspended && !c.controlRevokedOrDenied) || c.cfg.InputInjector == nil {
			return errors.New("remote input received without active permission")
		}
		ev, err := protocol.DecodeRemoteInputEvent(f.Payload)
		if err != nil {
			return err
		}
		if err := c.inputSeq.Accept(ev.Sequence); err != nil {
			return err
		}
		if !canRecv || suspended || c.inputGeometryChanging {
			return nil
		}
		if err := c.cfg.InputInjector.Inject(ev); err != nil {
			reason := strings.TrimSpace(err.Error())
			if reason == "" {
				reason = "Remote input injection failed"
			}
			c.controlGranted = false
			c.remoteControlSuspended = false
			c.controlReqRecv = false
			c.controlReqSent = false
			c.controlRevokedOrDenied = true
			c.disableInjectorLocked()
			c.notifyMsgLocked(protocol.MsgControlRevoked, reason)
			if wire, werr := protocol.EncodeTextMessage(protocol.MsgControlRevoked, reason); werr == nil {
				c.sendAsyncLocked(wire)
			}
			return nil
		}

	case protocol.MsgClipboardText:
		if !c.canExchangeClipboardLocked() {
			return errors.New("clipboard text received without negotiated support")
		}
		txt, err := protocol.DecodeClipboardTextFrame(f)
		if err != nil {
			return err
		}
		if cb := c.cfg.Observer.OnClipboardText; cb != nil {
			c.enqueueObserver(func() { cb(txt) })
		}

	case protocol.MsgRemoteCursorState:
		if c.cfg.Role != protocol.AuthRoleAssistant || c.state != StateReady ||
			(c.localCaps&protocol.CapRemoteCursorReceive) == 0 || (c.peerCaps&protocol.CapRemoteCursorSend) == 0 {
			return errors.New("unexpected REMOTE_CURSOR_STATE")
		}
		if len(f.Payload) > 0 && f.Payload[0] == protocol.CursorWireV3 &&
			((c.localCaps & c.peerCaps & protocol.CapCursorImages) == 0) {
			return errors.New("cursor v3 images were not negotiated")
		}
		cur, err := protocol.DecodeRemoteCursorState(f.Payload)
		if err != nil {
			return err
		}
		// Resolve cached v3 cursor BGRA image from lastReceivedCursor, validating dimensions and hotspot.
		if cur.ImageID != 0 && len(cur.ImageBGRA) == 0 && cur.ImageID == c.lastReceivedCursor.ImageID && len(c.lastReceivedCursor.ImageBGRA) > 0 {
			if cur.ImageWidth != c.lastReceivedCursor.ImageWidth ||
				cur.ImageHeight != c.lastReceivedCursor.ImageHeight ||
				cur.ImageHotX != c.lastReceivedCursor.ImageHotX ||
				cur.ImageHotY != c.lastReceivedCursor.ImageHotY ||
				len(c.lastReceivedCursor.ImageBGRA) != int(cur.ImageWidth)*int(cur.ImageHeight)*4 {
				return errors.New("cached cursor image dimensions mismatch")
			}
			cur.ImageBGRA = c.lastReceivedCursor.ImageBGRA
		}
		c.lastReceivedCursor = cur
		if cb := c.cfg.Observer.OnRemoteCursor; cb != nil {
			c.enqueueObserver(func() { cb(cur) })
		}

	case protocol.MsgLogLines:
		if (c.localCaps & c.peerCaps & protocol.CapLogArchive) == 0 {
			return nil
		}
		if c.state == StateDisconnecting && len(c.sessionKey) > 0 {
			return nil
		}
		if c.state != StateReady {
			return errors.New("LOG_LINES received outside ready session")
		}
		lines, err := protocol.DecodeLogLinesFrame(f)
		if err != nil {
			return err
		}
		if cb := c.cfg.Observer.OnLogLines; cb != nil {
			c.enqueueObserver(func() { cb(lines) })
		}

	case protocol.MsgVideoCodec:
		if c.state != StateReady || ((c.localCaps & c.peerCaps & protocol.CapVideoCodecSelection) == 0) || len(f.Payload) > 40 {
			return nil
		}
		txt, err := protocol.DecodeTextPayload(f)
		if err != nil {
			return nil
		}
		cmd, _, prof, ok := protocol.DecodeCodecCommand(txt)
		if !ok || !containsCodecProfile(protocol.SessionCodecProfiles(c.localCaps, c.peerCaps), prof) {
			return nil
		}
		valid := false
		if c.cfg.Role == protocol.AuthRoleReceiver {
			valid = cmd == protocol.CodecCmdRequest
		} else {
			valid = cmd == protocol.CodecCmdApplied || cmd == protocol.CodecCmdError || cmd == protocol.CodecCmdBackend
		}
		if valid && c.cfg.Observer.OnVideoCodecMessage != nil {
			cb := c.cfg.Observer.OnVideoCodecMessage
			c.enqueueObserver(func() { cb(txt) })
		}

	case protocol.MsgScreenResolution:
		if c.state != StateReady || ((c.localCaps & c.peerCaps & protocol.CapScreenResolution) == 0) ||
			len(f.Payload) > protocol.MaxResolutionWireBytes {
			return nil
		}
		txt, err := protocol.DecodeTextPayload(f)
		if err != nil {
			return nil
		}
		rm, err := protocol.DecodeResolutionMessage(txt)
		if err != nil {
			return nil
		}
		valid := false
		if c.cfg.Role == protocol.AuthRoleReceiver {
			valid = c.canReceiveRemoteInputLocked() && (rm.Kind == protocol.ResMsgList || rm.Kind == protocol.ResMsgSet)
		} else {
			valid = c.canSendRemoteInputLocked() &&
				(rm.Kind == protocol.ResMsgCatalog || rm.Kind == protocol.ResMsgError || rm.Kind == protocol.ResMsgLayout)
		}
		if valid && c.cfg.Observer.OnScreenResolutionMessage != nil {
			cb := c.cfg.Observer.OnScreenResolutionMessage
			c.enqueueObserver(func() { cb(txt) })
		}

	case protocol.MsgVideoQuality:
		if c.state != StateReady || ((c.localCaps & c.peerCaps & protocol.CapVideoQuality) == 0) || len(f.Payload) > 16 {
			return nil
		}
		txt, err := protocol.DecodeTextPayload(f)
		if err == nil && validVideoQualityText(txt, c.cfg.Role == protocol.AuthRoleReceiver) &&
			c.cfg.Observer.OnVideoQualityMessage != nil {
			cb := c.cfg.Observer.OnVideoQualityMessage
			c.enqueueObserver(func() { cb(txt) })
		}

	case protocol.MsgDesktopWallpaper:
		if c.state != StateReady || ((c.localCaps & c.peerCaps & protocol.CapDesktopWallpaper) == 0) || len(f.Payload) > 16 {
			return nil
		}
		txt, err := protocol.DecodeTextPayload(f)
		if err != nil {
			return nil
		}
		valid := false
		if c.cfg.Role == protocol.AuthRoleReceiver {
			valid = c.canReceiveRemoteInputLocked() && (txt == "hide" || txt == "show")
		} else {
			valid = txt == "hidden" || txt == "visible" || txt == "error"
		}
		if valid && c.cfg.Observer.OnWallpaperMessage != nil {
			cb := c.cfg.Observer.OnWallpaperMessage
			c.enqueueObserver(func() { cb(txt) })
		}

	case protocol.MsgFileTransfer:
		// V2 uses the dedicated QUIC unidirectional file stream exclusively.
	}

	if c.state == StateNegotiating {
		c.tryStartAuthenticationLocked()
	}
	return nil
}

func validVideoQualityText(s string, isRequest bool) bool {
	if isRequest {
		return s == "quality" || s == "balanced" || s == "data-saver"
	}
	return s == "ok:quality" || s == "ok:balanced" || s == "ok:data-saver" || s == "error"
}

// GrantConsent approves a pending Assistant session consent request on Receiver.
func (c *Controller) GrantConsent() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateAwaitingConsent || !c.consentReqRecv {
		return errors.New("no authenticated consent request is pending")
	}
	c.grantConsentLocked()
	return nil
}

func (c *Controller) grantConsentLocked() {
	c.hb.reset()
	c.setStateLocked(StateReady, "Protocol negotiation, authentication, and local consent complete")
	if wire, err := protocol.EncodeTextMessage(protocol.MsgConsentGranted, ""); err == nil {
		c.sendAsyncLocked(wire)
	}
}

// DenyConsent rejects a pending consent request and closes the session.
func (c *Controller) DenyConsent(reason string) error {
	c.mu.Lock()
	if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateAwaitingConsent || !c.consentReqRecv {
		c.mu.Unlock()
		return errors.New("no authenticated consent request is pending")
	}
	c.setStateLocked(StateDisconnecting, "Local user rejected the session")
	c.mu.Unlock()
	wire, _ := protocol.EncodeTextMessage(protocol.MsgConsentDenied, reason)
	return c.transport.SendFinal(wire)
}

// RequestControl asks the Receiver to enable remote mouse/keyboard injection.
func (c *Controller) RequestControl() error {
	wire, err := protocol.EncodeTextMessage(protocol.MsgControlRequest, "")
	if err != nil {
		return err
	}
	c.mu.Lock()
	if c.cfg.Role != protocol.AuthRoleAssistant || c.state != StateReady || c.controlGranted || c.controlReqSent ||
		(c.localCaps&protocol.CapRemoteInputSend) == 0 || (c.peerCaps&protocol.CapRemoteInputReceive) == 0 {
		c.mu.Unlock()
		return errors.New("remote control is unavailable, already granted, or pending")
	}
	c.controlReqSent = true
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch
}

// GrantControl enables remote mouse/keyboard injection on the Receiver.
func (c *Controller) GrantControl() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateReady || !c.controlReqRecv || c.controlGranted || c.cfg.InputInjector == nil {
		return errors.New("no authenticated control request is pending")
	}
	c.grantControlLocked()
	return nil
}

func (c *Controller) grantControlLocked() {
	if !c.inputGeometryChanging {
		c.cfg.InputInjector.SetEnabled(true)
	}
	c.controlReqRecv = false
	c.controlGranted = true
	c.controlRevokedOrDenied = false
	if wire, err := protocol.EncodeTextMessage(protocol.MsgControlGranted, ""); err == nil {
		c.sendAsyncLocked(wire)
	}
}

// DenyControl rejects a pending remote control request on the Receiver without closing the session.
func (c *Controller) DenyControl(reason string) error {
	c.mu.Lock()
	if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateReady || !c.controlReqRecv || c.controlGranted {
		c.mu.Unlock()
		return errors.New("no authenticated control request is pending")
	}
	reason = strings.TrimSpace(reason)
	c.controlReqRecv = false
	c.remoteControlSuspended = false
	c.controlRevokedOrDenied = true
	c.disableInjectorLocked()
	c.notifyMsgLocked(protocol.MsgControlDenied, reason)
	wire, err := protocol.EncodeTextMessage(protocol.MsgControlDenied, reason)
	if err == nil {
		c.sendAsyncLocked(wire)
	}
	c.mu.Unlock()
	return err
}

// ToggleRemoteControlSuspension pauses or resumes local injection, returning
// the new suspended state and whether there was an active control grant.
func (c *Controller) ToggleRemoteControlSuspension() (paused, changed bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.isRemoteControlSuspendedLocked() {
		if !c.inputGeometryChanging {
			c.cfg.InputInjector.SetEnabled(true)
		}
		c.remoteControlSuspended = false
		return false, true
	}
	return c.suspendRemoteControlLocked()
}

// SuspendRemoteControl suspends injection without resuming an already paused session.
func (c *Controller) SuspendRemoteControl() (paused, changed bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.suspendRemoteControlLocked()
}

func (c *Controller) suspendRemoteControlLocked() (paused, changed bool) {
	if !c.canReceiveRemoteInputLocked() {
		return c.isRemoteControlSuspendedLocked(), false
	}
	c.remoteControlSuspended = true
	c.disableInjectorLocked()
	return true, true
}

// WithInputPausedForDisplay releases held inputs before a geometry change.
// Input messages received during the change are validated and consumed as usual.
func (c *Controller) WithInputPausedForDisplay(change func() bool) {
	c.mu.Lock()
	c.inputGeometryChanging = true
	c.disableInjectorLocked()
	c.mu.Unlock()

	captureReady := false
	panicked := true
	defer func() {
		c.mu.Lock()
		defer c.mu.Unlock()
		if panicked || captureReady {
			c.inputGeometryChanging = false
			if !panicked && c.cfg.InputInjector != nil && c.canReceiveRemoteInputLocked() {
				c.cfg.InputInjector.SetEnabled(true)
			}
		}
	}()
	captureReady = change()
	panicked = false
}

// RevokeControl disables active remote control and notifies the peer.
func (c *Controller) RevokeControl(reason string) error {
	wire, err := protocol.EncodeTextMessage(protocol.MsgControlRevoked, reason)
	if err != nil {
		return err
	}
	c.mu.Lock()
	if c.state != StateReady || !c.controlGranted {
		c.mu.Unlock()
		return errors.New("remote control is not active")
	}
	c.controlGranted = false
	c.remoteControlSuspended = false
	c.controlReqRecv = false
	c.controlReqSent = false
	c.controlRevokedOrDenied = true
	c.disableInjectorLocked()
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch
}

// SendRemoteInput assigns the next monotonic sequence number and transmits a 32-byte LAI1 input event.
func (c *Controller) SendRemoteInput(ev protocol.RemoteInputEvent) error {
	c.mu.Lock()
	if !c.canSendRemoteInputLocked() {
		c.mu.Unlock()
		return errors.New("remote control permission is not active")
	}
	ev.Sequence = c.nextInputSeq
	wire, err := protocol.EncodeRemoteInputFrame(ev)
	if err != nil {
		c.mu.Unlock()
		return err
	}
	c.nextInputSeq++
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch
}

// SendClipboardText transmits validated UTF-8 clipboard text (`<= 16 KiB`).
func (c *Controller) SendClipboardText(text string) error {
	wire, err := protocol.EncodeClipboardTextFrame(text)
	if err != nil {
		return err
	}
	c.mu.Lock()
	if !c.canExchangeClipboardLocked() {
		c.mu.Unlock()
		return errors.New("clipboard exchange is not active")
	}
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch
}

// SendRemoteCursorState transmits LAC2 v2/v3 cursor state, eliding duplicate BGRA pixels when ImageID matches!
func (c *Controller) SendRemoteCursorState(cur protocol.RemoteCursorState) error {
	c.mu.Lock()
	if c.cfg.Role != protocol.AuthRoleReceiver || c.state != StateReady ||
		(c.localCaps&protocol.CapRemoteCursorSend) == 0 || (c.peerCaps&protocol.CapRemoteCursorReceive) == 0 {
		c.mu.Unlock()
		return errors.New("remote cursor state is not negotiated")
	}
	allowImages := (c.localCaps & c.peerCaps & protocol.CapCursorImages) != 0
	var sentImageID uint64
	if allowImages && cur.ImageID != 0 {
		if cur.ImageID == c.lastSentCursorImageID {
			cur.ImageBGRA = nil
			sentImageID = cur.ImageID
		} else if len(cur.ImageBGRA) > 0 {
			sentImageID = cur.ImageID
		} else {
			// Uncached cursor ID without pixels: fall back cleanly to v2 standard cursor state.
			cur.ImageID = 0
			cur.ImageWidth = 0
			cur.ImageHeight = 0
			cur.ImageHotX = 0
			cur.ImageHotY = 0
		}
	} else if !allowImages {
		cur.ImageID = 0
		cur.ImageWidth = 0
		cur.ImageHeight = 0
		cur.ImageHotX = 0
		cur.ImageHotY = 0
		cur.ImageBGRA = nil
	}
	payload, err := protocol.EncodeRemoteCursorState(cur, allowImages)
	if err != nil {
		c.mu.Unlock()
		return err
	}
	wire, err := protocol.EncodeFrame(protocol.MsgRemoteCursorState, payload)
	if err != nil {
		c.mu.Unlock()
		return err
	}
	c.lastSentCursorImageID = sentImageID
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch
}

// AnnounceVideoReceiveReady signals MsgVideoReceiveReady from Assistant to Receiver.
func (c *Controller) AnnounceVideoReceiveReady() error {
	wire, err := protocol.EncodeFrame(protocol.MsgVideoReceiveReady, nil)
	if err != nil {
		return err
	}
	c.mu.Lock()
	if c.state != StateReady || c.cfg.Role != protocol.AuthRoleAssistant || c.localVideoReady {
		c.mu.Unlock()
		return errors.New("cannot announce video receive readiness")
	}
	c.localVideoReady = true
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch
}

// RequestVideoKeyFrame asks the Receiver for an immediate IDR keyframe.
func (c *Controller) RequestVideoKeyFrame() error {
	wire, err := protocol.EncodeFrame(protocol.MsgVideoKeyFrameRequest, nil)
	if err != nil {
		return err
	}
	c.mu.Lock()
	if c.state != StateReady || c.cfg.Role != protocol.AuthRoleAssistant || !c.localVideoReady {
		c.mu.Unlock()
		return errors.New("video receiver is not active")
	}
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch
}

// SendVideoReceiverFeedback sends receiver decode/display/CPU telemetry to the sender.
func (c *Controller) SendVideoReceiverFeedback(fb protocol.VideoReceiverFeedback) error {
	wire, err := protocol.EncodeVideoReceiverFeedbackFrame(fb)
	if err != nil {
		return err
	}
	c.mu.Lock()
	if c.state != StateReady || c.cfg.Role != protocol.AuthRoleAssistant || !c.localVideoReady ||
		((c.localCaps & protocol.CapVideoFeedbackSend) == 0) || ((c.peerCaps & protocol.CapVideoFeedbackRecv) == 0) {
		c.mu.Unlock()
		return errors.New("video receiver feedback not negotiated")
	}
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch
}

// SendVideoSenderActivity sends sender capture idle/active status to the viewer.
func (c *Controller) SendVideoSenderActivity(act protocol.VideoSenderActivity) error {
	wire, err := protocol.EncodeVideoSenderActivityFrame(act)
	if err != nil {
		return err
	}
	c.mu.Lock()
	if !c.canSendVideoLocked() || ((c.localCaps & c.peerCaps & protocol.CapVideoSenderActivity) == 0) {
		c.mu.Unlock()
		return errors.New("video sender activity not negotiated")
	}
	ch := c.enqueueSyncLocked(wire)
	c.mu.Unlock()
	return <-ch
}

// SendFileMessage transmits a JSON file-transfer message (`<= 60000`B) on the dedicated unidirectional stream.
func (c *Controller) SendFileMessage(ctx context.Context, msg string, chunk bool) bool {
	if len(msg) == 0 || len(msg) > quic.MaxFileFramePayload {
		return false
	}
	c.mu.Lock()
	ok := c.state == StateReady && ((c.localCaps & c.peerCaps & protocol.CapFileTransferShared) != 0)
	c.mu.Unlock()
	if !ok {
		return false
	}
	wire, err := protocol.EncodeTextMessage(protocol.MsgFileTransfer, msg)
	if err != nil {
		return false
	}
	return c.transport.SendFile(ctx, wire, chunk)
}

// SetFileForeground adjusts QUIC scheduler priority between foreground and background file transfers.
func (c *Controller) SetFileForeground(foreground bool) {
	c.transport.SetFileForeground(foreground)
}

// SendLogLines transmits a low-priority batch of diagnostic log lines when idle.
func (c *Controller) SendLogLines(lines string) bool {
	c.mu.Lock()
	ok := ((c.localCaps & c.peerCaps & protocol.CapLogArchive) != 0) &&
		(c.state == StateReady || c.state == StateDisconnecting) && !c.hb.pending
	c.mu.Unlock()
	if !ok || lines == "" {
		return false
	}
	wire, err := protocol.EncodeLogLinesFrame(lines)
	if err != nil {
		return false
	}
	return c.transport.TrySendDiagnostic(wire)
}

// Tick checks authentication and heartbeat deadlines and sends periodic 5s PING frames when ready.
func (c *Controller) Tick(now time.Time) {
	c.mu.Lock()
	st := c.state
	if st == StateNegotiating || st == StateAwaitingPassword || st == StateAuthenticating {
		if !c.authDeadline.IsZero() && now.After(c.authDeadline) {
			c.recordIncompleteReceiverAuthLocked()
			c.cleanupSecretsLocked()
			c.setStateLocked(StateDisconnecting, "Authentication timeout: peer did not complete OPAQUE")
			c.mu.Unlock()
			_ = c.transport.Close()
			return
		}
		if c.authDeadline.IsZero() && !c.pwWaitDeadline.IsZero() && now.After(c.pwWaitDeadline) {
			c.recordIncompleteReceiverAuthLocked()
			c.cleanupSecretsLocked()
			c.setStateLocked(StateDisconnecting, "Authentication timeout: temporary password wait expired")
			c.mu.Unlock()
			_ = c.transport.Close()
			return
		}
	}
	if st == StateReady {
		if c.hb.timedOut(now) {
			c.setStateLocked(StateDisconnecting, "Heartbeat timeout: peer did not respond")
			c.mu.Unlock()
			_ = c.transport.Close()
			return
		}
		if !c.hb.pending {
			var rnd [8]byte
			_, _ = rand.Read(rnd[:])
			nonce := uint64(rnd[0])<<56 | uint64(rnd[1])<<48 | uint64(rnd[2])<<40 | uint64(rnd[3])<<32 |
				uint64(rnd[4])<<24 | uint64(rnd[5])<<16 | uint64(rnd[6])<<8 | uint64(rnd[7])
			if c.hb.startPing(nonce, now) {
				if wire, err := protocol.EncodeNonceMessage(protocol.MsgPing, nonce); err == nil {
					c.sendAsyncLocked(wire)
				}
			}
		}
	}
	c.mu.Unlock()
}

// Disconnect sends a graceful MsgDisconnect frame and closes the underlying transport.
func (c *Controller) Disconnect(reason string) error {
	c.mu.Lock()
	st := c.state
	if st == StateIdle || st == StateListening || st == StateDisconnecting {
		c.mu.Unlock()
		return nil
	}
	c.setStateLocked(StateDisconnecting, reason)
	c.mu.Unlock()

	if st == StateNegotiating || st == StateAuthenticating || st == StateAwaitingConsent || st == StateReady ||
		(st == StateAwaitingPassword && c.cfg.Role == protocol.AuthRoleReceiver) {
		if wire, err := protocol.EncodeTextMessage(protocol.MsgDisconnect, reason); err == nil {
			_ = c.transport.SendFinal(wire)
		}
	}
	c.mu.Lock()
	c.cleanupSecretsLocked()
	c.mu.Unlock()
	return c.transport.Close()
}

func (c *Controller) canSendVideoLocked() bool {
	return c.state == StateReady && c.cfg.Role == protocol.AuthRoleReceiver && c.peerVideoReady &&
		((c.localCaps & protocol.CapScreenCapture) != 0) && ((c.peerCaps & protocol.CapScreenView) != 0)
}

func (c *Controller) canReceiveRemoteInputLocked() bool {
	return c.cfg.Role == protocol.AuthRoleReceiver && c.state == StateReady &&
		c.controlGranted && !c.remoteControlSuspended &&
		((c.localCaps & protocol.CapRemoteInputReceive) != 0) && ((c.peerCaps & protocol.CapRemoteInputSend) != 0)
}

func (c *Controller) isRemoteControlSuspendedLocked() bool {
	return c.cfg.Role == protocol.AuthRoleReceiver && c.state == StateReady &&
		c.controlGranted && c.remoteControlSuspended
}

func (c *Controller) canSendRemoteInputLocked() bool {
	return c.cfg.Role == protocol.AuthRoleAssistant && c.state == StateReady && c.controlGranted &&
		((c.localCaps & protocol.CapRemoteInputSend) != 0) && ((c.peerCaps & protocol.CapRemoteInputReceive) != 0)
}

func (c *Controller) canExchangeClipboardLocked() bool {
	return c.state == StateReady && ((c.localCaps & c.peerCaps & protocol.CapClipboardText) != 0)
}

func (c *Controller) disableInjectorLocked() {
	if c.cfg.InputInjector != nil {
		c.cfg.InputInjector.SetEnabled(false)
	}
}

func (c *Controller) recordIncompleteReceiverAuthLocked() {
	if c.cfg.Role != protocol.AuthRoleReceiver || c.rxAuthDone || c.rxAttemptLogged {
		return
	}
	c.cfg.Throttle.RecordFailure(time.Now())
	c.rxAttemptLogged = true
}

func (c *Controller) authFailedLocked(detail string) {
	c.recordIncompleteReceiverAuthLocked()
	c.cleanupSecretsLocked()
	c.setStateLocked(StateFailed, detail)
	go func() { _ = c.transport.Close() }()
}

func (c *Controller) cleanupSecretsLocked() {
	if c.clientLogin != nil {
		c.clientLogin.Close()
		c.clientLogin = nil
	}
	if c.serverLogin != nil {
		c.serverLogin.Close()
		c.serverLogin = nil
	}
	if c.server != nil {
		c.server.Close()
		c.server = nil
	}
	clear(c.tempPassword)
	c.tempPassword = nil
	clear(c.sessionKey)
	c.sessionKey = nil
	clear(c.authCtx)
	c.authCtx = nil
}

func (c *Controller) setStateLocked(st State, detail string) {
	if c.state == StateReady && st != StateReady {
		c.hb.reset()
		c.controlGranted = false
		c.controlReqRecv = false
		c.controlReqSent = false
		c.disableInjectorLocked()
	}
	c.state = st
	if cb := c.cfg.Observer.OnStateChanged; cb != nil {
		c.enqueueObserver(func() { cb(st, detail) })
	}
}

func (c *Controller) notifyMsgLocked(mt protocol.MessageType, detail string) {
	if cb := c.cfg.Observer.OnMessage; cb != nil {
		c.enqueueObserver(func() { cb(mt, detail) })
	}
}

func (c *Controller) sendAsyncLocked(wire []byte) {
	c.enqueueSendJobLocked(wire, nil)
}

func (c *Controller) enqueueSyncLocked(wire []byte) <-chan error {
	ch := make(chan error, 1)
	c.enqueueSendJobLocked(wire, ch)
	return ch
}

func (c *Controller) enqueueSendJobLocked(wire []byte, done chan error) {
	cp := append([]byte(nil), wire...)
	c.asyncMu.Lock()
	c.sendQ = append(c.sendQ, sendJob{wire: cp, done: done})
	start := !c.sendRunning
	if start {
		c.sendRunning = true
	}
	c.asyncMu.Unlock()
	if start {
		go c.drainSendQueue()
	}
}

func (c *Controller) enqueueObserver(fn func()) {
	if fn == nil {
		return
	}
	c.asyncMu.Lock()
	c.obsQ = append(c.obsQ, fn)
	start := !c.obsRunning
	if start {
		c.obsRunning = true
	}
	c.asyncMu.Unlock()
	if start {
		go c.drainObserverQueue()
	}
}

func (c *Controller) drainObserverQueue() {
	for {
		c.asyncMu.Lock()
		if len(c.obsQ) == 0 {
			c.obsRunning = false
			c.asyncMu.Unlock()
			return
		}
		fn := c.obsQ[0]
		c.obsQ[0] = nil
		c.obsQ = c.obsQ[1:]
		if len(c.obsQ) == 0 {
			c.obsQ = nil
		}
		c.asyncMu.Unlock()
		fn()
	}
}

func (c *Controller) drainSendQueue() {
	tr := c.transport
	for {
		c.asyncMu.Lock()
		if len(c.sendQ) == 0 {
			c.sendRunning = false
			c.asyncMu.Unlock()
			return
		}
		job := c.sendQ[0]
		c.sendQ[0] = sendJob{}
		c.sendQ = c.sendQ[1:]
		if len(c.sendQ) == 0 {
			c.sendQ = nil
		}
		c.asyncMu.Unlock()
		err := tr.SendControl(job.wire)
		if job.done != nil {
			job.done <- err
		}
	}
}
