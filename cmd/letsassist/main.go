package main

import (
	"context"
	"crypto/ed25519"
	"crypto/tls"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/app"

	"github.com/LetsAssistProject/letsassist/assets"
	"github.com/LetsAssistProject/letsassist/internal/audit"
	"github.com/LetsAssistProject/letsassist/internal/config"
	"github.com/LetsAssistProject/letsassist/internal/crypto"
	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/platform"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/session"
	"github.com/LetsAssistProject/letsassist/internal/transport/lan"
	"github.com/LetsAssistProject/letsassist/internal/transport/quic"
	"github.com/LetsAssistProject/letsassist/internal/transport/rendezvous"
	"github.com/LetsAssistProject/letsassist/internal/transport/tailcat"
	"github.com/LetsAssistProject/letsassist/internal/ui/dialogs"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	"github.com/LetsAssistProject/letsassist/internal/ui/mainwin"
	uitheme "github.com/LetsAssistProject/letsassist/internal/ui/theme"
	"github.com/LetsAssistProject/letsassist/internal/ui/viewer"
	"github.com/LetsAssistProject/letsassist/pkg/proxy"
)

type letsAssistApp struct {
	fyneApp  fyne.App
	plat     platform.Provider
	store    *config.Store
	auditLog *audit.SecurityAuditLog
	throttle *audit.AuthenticationThrottle

	tlsCert     tls.Certificate
	tlsBinding  [32]byte
	identity    config.StoredDeviceIdentity
	privKey     ed25519.PrivateKey
	localName   string

	mu               sync.Mutex
	cfg              config.AppSettings
	tempPassword     string
	selectedMonitor  int
	activeListenPort uint16
	dialing          bool
	statusHoldUntil     time.Time
	incomingCtrl        *session.Controller
	activeAssistantCtrl *session.Controller

	clip      *session.SessionClipboard
	mainWin   *mainwin.MainWindow
	diagWin   *dialogs.DiagnosticsWindow
	lanSvc    *lan.Service
	rvzRecv   *rendezvous.ReceiverSession
	quicLocal *quic.Listener

	ctx    context.Context
	cancel context.CancelFunc
}

func main() {
	if err := run(); err != nil {
		_, _ = fmt.Fprintf(os.Stderr, "LetsAssist error: %v\n", err)
		os.Exit(1)
	}
}

func run() error {
	plat := platform.New()
	defer plat.Close()

	store, err := config.NewStore("")
	if err != nil {
		return err
	}
	cfg, err := config.LoadAppSettings(store)
	if err != nil {
		cfg = config.DefaultAppSettings()
	}

	// Auto-elevate on Windows if configured and not already relaunched via --elevation-restart.
	if runtime.GOOS == "windows" && cfg.AlwaysElevateWindows &&
		!hasArg("--elevation-restart") && plat.Privileges().NeedsElevationBanner() {
		if err := plat.Privileges().RestartElevated([]string{"--elevation-restart"}); err == nil {
			return nil
		}
	}

	tlsCert, tlsBinding, err := crypto.EphemeralTLSCertificate()
	if err != nil {
		return err
	}
	devID, err := config.LoadOrCreateDeviceIdentity(store, tlsBinding)
	if err != nil {
		return err
	}
	defer devID.Clear()

	tempPW, err := crypto.GenerateTemporaryPassword()
	if err != nil {
		return err
	}

	auditLog := audit.NewSecurityAuditLog(config.SecurityAuditPath(store.Dir()), 0)
	_ = auditLog.Record("app_started")
	if pCfg, err := cfg.Proxy.ToProxyConfig(); err == nil {
		_ = proxy.SetConfig(pCfg)
	}

	if cfg.Language != "" {
		i18n.SetLanguage(cfg.Language)
	} else {
		i18n.SetLanguage("system")
	}

	fyneApp := app.NewWithID("org.letsassist.LetsAssist.go")
	fyneApp.SetIcon(assets.AppIconResource)
	thm := uitheme.New(uitheme.ParseMode(string(cfg.Theme)))
	fyneApp.Settings().SetTheme(thm)

	hostName, _ := os.Hostname()
	if strings.TrimSpace(hostName) == "" {
		hostName = "LetsAssist"
	}

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	a := &letsAssistApp{
		fyneApp:      fyneApp,
		plat:         plat,
		store:        store,
		auditLog:     auditLog,
		throttle:     audit.NewAuthenticationThrottle(),
		tlsCert:      tlsCert,
		tlsBinding:   tlsBinding,
		identity:     devID,
		privKey:      ed25519.NewKeyFromSeed(devID.Secret[:]),
		localName:    hostName,
		cfg:          cfg,
		tempPassword: tempPW,
		ctx:          ctx,
		cancel:       cancel,
	}

	a.diagWin = dialogs.NewDiagnosticsWindow(fyneApp)
	a.clip = session.NewSessionClipboard(plat.NewClipboard(fyneApp), a.sendActiveClipboardText)

	var relaunchFn func()
	if runtime.GOOS == "darwin" {
		relaunchFn = a.relaunchMacApp
	}

	a.mainWin = mainwin.NewMainWindow(
		fyneApp,
		thm,
		cfg,
		devID.DeviceID,
		tempPW,
		mainwin.Actions{
			OnConnectTarget: func(target string) {
				go a.connectToTarget(target)
			},
			OnRotatePassword: a.rotateTemporaryPassword,
			OnCopyID: func(id string) {
				if a.mainWin.Window().Clipboard() != nil {
					a.mainWin.Window().Clipboard().SetContent(id)
				}
			},
			OnCopyDetails: func(id, pw string) {
				a.clip.CopyConnectionDetails(id, pw, time.Now())
			},
			OnSelectCaptureMonitor: func(idx int) {
				a.mu.Lock()
				a.selectedMonitor = idx
				a.mu.Unlock()
			},
			OnSaveSettings:    a.saveSettings,
			OnSaveProxy:       a.saveSettingsAndReconnectRendezvous,
			OnSaveRelays:      a.saveSettingsAndReconnectRendezvous,
			OnOpenDiagnostics: func() { a.diagWin.Show() },
			OnElevateWindows:  func() { _ = plat.Privileges().RestartElevated([]string{"--elevation-restart"}) },
			OnRelaunchApp:     relaunchFn,
			OnTogglePauseIncoming: func() bool {
				a.mu.Lock()
				ic := a.incomingCtrl
				a.mu.Unlock()
				if ic != nil {
					return ic.ToggleRemoteControlSuspension()
				}
				return false
			},
			OnDisconnectIncoming: func() {
				a.mu.Lock()
				ic := a.incomingCtrl
				a.mu.Unlock()
				if ic != nil {
					_ = ic.Disconnect("Disconnected by local user")
				}
			},
			GetOverlayStatus: func() string {
				if proxy.CurrentConfig().Configured() {
					return "Tailcat DERP over Authenticated Proxy (HTTPS 443)"
				}
				return "Tailcat Direct P2P / Peer-Relay / DERP (UDP 45820 + HTTPS 443)"
			},
			GetPermissions:     plat.Permissions().State,
			OpenPermissionPane: plat.Permissions().OpenSystemPane,
		},
	)

	a.mainWin.SetElevationBannerVisible(plat.Privileges().NeedsElevationBanner())
	a.mainWin.SetPermissionsBannerVisible(plat.Permissions().NeedsBanner())
	if capProbe, err := plat.NewCapturer(); err == nil && capProbe != nil {
		if mons, merr := capProbe.Monitors(); merr == nil {
			a.mainWin.SetMonitors(mons)
		}
		_ = capProbe.Close()
	}

	go a.startBackgroundServices()
	go a.housekeepingLoop()

	a.mainWin.ShowAndRun()
	cancel()
	a.diagWin.Close()
	a.clip.Close()

	a.mu.Lock()
	ic := a.incomingCtrl
	rvz := a.rvzRecv
	lanSvc := a.lanSvc
	qLocal := a.quicLocal
	a.rvzRecv = nil
	a.lanSvc = nil
	a.quicLocal = nil
	a.mu.Unlock()

	stopped := make(chan struct{})
	go func() {
		defer close(stopped)
		if ic != nil {
			_ = ic.Disconnect("Application closing")
		}
		if qLocal != nil {
			_ = qLocal.Close()
		}
		if lanSvc != nil {
			_ = lanSvc.Close()
		}
		if rvz != nil {
			rvz.Close()
		}
	}()
	select {
	case <-stopped:
	case <-time.After(1500 * time.Millisecond):
	}
	if a.auditLog != nil {
		_ = a.auditLog.Record("app_stopped")
	}
	return nil
}

func (a *letsAssistApp) relaunchMacApp() {
	exe, err := os.Executable()
	if err != nil {
		return
	}
	if resolved, rerr := filepath.EvalSymlinks(exe); rerr == nil {
		exe = resolved
	}
	// Walk up from Contents/MacOS/LetsAssist to the enclosing .app bundle if bundled.
	target := exe
	dir := exe
	for i := 0; i < 4; i++ {
		dir = filepath.Dir(dir)
		if strings.HasSuffix(dir, ".app") {
			target = dir
			break
		}
	}
	if strings.HasSuffix(target, ".app") {
		_ = exec.Command("/bin/sh", "-c", `sleep 0.4; /usr/bin/open "$1"`, "relaunch", target).Start()
	} else {
		_ = exec.Command("/bin/sh", "-c", `sleep 0.4; "$1" >/dev/null 2>&1 &`, "relaunch", target).Start()
	}
	a.fyneApp.Quit()
}

func (a *letsAssistApp) currentPassword() string {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.tempPassword
}

func (a *letsAssistApp) rotateTemporaryPassword() string {
	a.mu.Lock()
	prev := a.tempPassword
	a.mu.Unlock()
	next, err := crypto.GenerateReplacementTemporaryPassword(prev)
	if err != nil {
		return prev
	}
	a.mu.Lock()
	a.tempPassword = next
	a.mu.Unlock()
	return next
}

func (a *letsAssistApp) saveSettings(updated config.AppSettings) error {
	if err := config.SaveAppSettings(a.store, updated); err != nil {
		return err
	}
	if pCfg, err := updated.Proxy.ToProxyConfig(); err == nil {
		_ = proxy.SetConfig(pCfg)
	}
	a.mu.Lock()
	a.cfg = updated
	a.mu.Unlock()
	return nil
}

func (a *letsAssistApp) saveSettingsAndReconnectRendezvous(updated config.AppSettings) error {
	if err := a.saveSettings(updated); err != nil {
		return err
	}
	go a.restartRendezvousReceiver()
	return nil
}

func (a *letsAssistApp) listeningStatusText() string {
	a.mu.Lock()
	port := a.activeListenPort
	a.mu.Unlock()
	if port == 0 {
		return i18n.T("Starting...")
	}
	return fmt.Sprintf("%s - %s", i18n.T("Listening"), i18n.Tf("UDP port %s", strconv.Itoa(int(port))))
}

func (a *letsAssistApp) setTransientStatus(msg string, hold time.Duration) {
	a.mu.Lock()
	if hold > 0 {
		a.statusHoldUntil = time.Now().Add(hold)
	} else {
		a.statusHoldUntil = time.Time{}
	}
	a.mu.Unlock()
	a.mainWin.SetStatusMessage(msg)
}

func (a *letsAssistApp) refreshShellNetworkStatus(now time.Time) {
	a.mu.Lock()
	rvz := a.rvzRecv
	lanSvc := a.lanSvc
	dialing := a.dialing
	holdUntil := a.statusHoldUntil
	a.mu.Unlock()

	rvzReady := rvz != nil && rvz.Ready()
	lanAvail := !proxy.CurrentConfig().Configured() && lanSvc != nil && lanSvc.Available()

	rvzLED := mainwin.LEDError
	rvzHint := i18n.T("Rendezvous: not reachable")
	if rvzReady {
		rvzLED = mainwin.LEDOnline
		rvzHint = i18n.T("Rendezvous: reachable")
	}

	lanLED := mainwin.LEDError
	lanHint := i18n.T("LAN: no other LetsAssist peer available")
	if lanAvail {
		lanLED = mainwin.LEDOnline
		lanHint = i18n.T("LAN: another LetsAssist peer is available")
	}

	msg := ""
	if !dialing && (holdUntil.IsZero() || now.After(holdUntil)) {
		msg = a.listeningStatusText()
	}
	a.mainWin.SetNetworkStatus(rvzLED, rvzHint, lanLED, lanHint, msg)
}

func (a *letsAssistApp) sendActiveClipboardText(txt string) error {
	a.mu.Lock()
	ic := a.incomingCtrl
	ac := a.activeAssistantCtrl
	a.mu.Unlock()
	if ic != nil && ic.State() == session.StateReady {
		return ic.SendClipboardText(txt)
	}
	if ac != nil && ac.State() == session.StateReady {
		return ac.SendClipboardText(txt)
	}
	return nil
}

func (a *letsAssistApp) housekeepingLoop() {
	unsubLang := i18n.OnLanguageChange(func(_ string) {
		a.refreshShellNetworkStatus(time.Now())
	})
	defer unsubLang()

	ticker := time.NewTicker(250 * time.Millisecond)
	defer ticker.Stop()
	var ticks int
	for {
		select {
		case <-a.ctx.Done():
			return
		case now := <-ticker.C:
			ticks++
			a.mu.Lock()
			ic := a.incomingCtrl
			ac := a.activeAssistantCtrl
			a.mu.Unlock()
			ready := (ic != nil && ic.State() == session.StateReady) ||
				(ac != nil && ac.State() == session.StateReady)
			a.clip.Poll(ready, now)
			if ticks%20 == 0 {
				if ic != nil {
					ic.Tick(now)
				}
				if ac != nil {
					ac.Tick(now)
				}
			}
			if ticks%4 == 0 && runtime.GOOS == "darwin" {
				a.mainWin.SetPermissionsBannerVisible(a.plat.Permissions().NeedsBanner())
			}
			if ticks%4 == 0 {
				a.refreshShellNetworkStatus(now)
			}
		}
	}
}

func (a *letsAssistApp) startBackgroundServices() {
	if a.ctx.Err() != nil {
		return
	}
	a.mu.Lock()
	port := a.cfg.ListeningPort
	a.mu.Unlock()

	// 1. Direct UDP QUIC listener for LAN sessions
	udpConn, err := net.ListenUDP("udp", &net.UDPAddr{Port: int(port)})
	if err == nil {
		actualPort := uint16(udpConn.LocalAddr().(*net.UDPAddr).Port)
		if ln, lerr := quic.Listen(quic.ListenOptions{
			PacketConn:  udpConn,
			Certificate: a.tlsCert,
		}); lerr == nil {
			if a.ctx.Err() != nil {
				_ = ln.Close()
				return
			}
			a.mu.Lock()
			a.quicLocal = ln
			a.activeListenPort = actualPort
			a.mu.Unlock()
			port = actualPort
			a.refreshShellNetworkStatus(time.Now())
			go a.acceptQUICLoop(ln)
		} else {
			_ = udpConn.Close()
		}
	}

	// 2. LAN discovery + LA-ID1 responder on UDP 45829
	if svc, err := lan.NewService(a.identity.DeviceKeyIdentity, a.tlsBinding, port, nil); err == nil {
		if a.ctx.Err() != nil {
			_ = svc.Close()
			return
		}
		_ = svc.Start(a.ctx)
		a.mu.Lock()
		a.lanSvc = svc
		a.mu.Unlock()
	}

	if a.ctx.Err() != nil {
		return
	}

	// 3. Public Rendezvous Receiver (Nostr WSS + ntfy fallback over pkg/httpws)
	a.restartRendezvousReceiver()
}

func (a *letsAssistApp) restartRendezvousReceiver() {
	if a.ctx.Err() != nil {
		return
	}
	a.mu.Lock()
	oldRvz := a.rvzRecv
	a.rvzRecv = nil
	port := a.activeListenPort
	if port == 0 {
		port = a.cfg.ListeningPort
	}
	relays := append([]string(nil), a.cfg.CustomNostrRelays...)
	a.mu.Unlock()

	if oldRvz != nil {
		oldRvz.Close()
	}
	if len(relays) == 0 {
		relays = config.DefaultNostrRelays
	}

	rvz, err := rendezvous.StartReceiver(a.ctx, rendezvous.ReceiverConfig{
		ID:           a.identity.RawDigits,
		LocalName:    a.localName,
		LocalAddress: firstLocalIPv4(),
		ListenPort:   port,
		Proxied:      proxy.CurrentConfig().Configured(),
		Password:     a.currentPassword,
		PrivKey:      a.privKey,
		Throttle:     a.throttle,
		Relays:       relays,
		OnStartTailcat: func(tctx context.Context) (string, error) {
			return a.startEphemeralTailcatReceiver(tctx)
		},
	})
	if err == nil {
		if a.ctx.Err() != nil {
			rvz.Close()
			return
		}
		a.mu.Lock()
		a.rvzRecv = rvz
		a.mu.Unlock()
		a.refreshShellNetworkStatus(time.Now())
	} else {
		a.diagWin.AppendLines("rendezvous", err.Error())
	}
}

func (a *letsAssistApp) startEphemeralTailcatReceiver(_ context.Context) (string, error) {
	ep, err := tailcat.Listen(a.ctx, nil)
	if err != nil {
		return "", err
	}
	go func() {
		acceptCtx, cancel := context.WithTimeout(a.ctx, 45*time.Second)
		defer cancel()
		pconn, err := ep.AcceptPacketConn(acceptCtx)
		if err != nil {
			_ = ep.Close()
			return
		}
		ln, err := quic.Listen(quic.ListenOptions{
			PacketConn:  pconn,
			Certificate: a.tlsCert,
			TunnelMTU:   true,
		})
		if err != nil {
			_ = pconn.Close()
			_ = ep.Close()
			return
		}
		sess, err := ln.Accept(acceptCtx, quic.SessionCallbacks{})
		if err != nil {
			_ = ln.Close()
			_ = ep.Close()
			return
		}
		a.handleIncomingQUICSession(sess, func() {
			_ = ln.Close()
			_ = ep.Close()
		})
	}()
	return ep.TailcatAddr(), nil
}

func (a *letsAssistApp) acceptQUICLoop(ln *quic.Listener) {
	for {
		sess, err := ln.Accept(a.ctx, quic.SessionCallbacks{})
		if err != nil {
			return
		}
		go a.handleIncomingQUICSession(sess, nil)
	}
}

func (a *letsAssistApp) handleIncomingQUICSession(sess *quic.Session, onDone func()) {
	a.mu.Lock()
	if a.incomingCtrl != nil {
		a.mu.Unlock()
		_ = sess.Close()
		if onDone != nil {
			onDone()
		}
		return
	}
	cfgSnap := a.cfg
	monIdx := a.selectedMonitor
	pw := a.tempPassword
	a.mu.Unlock()

	injector := a.plat.NewInputInjector()
	if ms, ok := injector.(interface{ SelectMonitor(int) }); ok {
		ms.SelectMonitor(monIdx)
	}
	var (
		fm         *session.FileTransferManager
		pipeMu     sync.Mutex
		pipe       *media.SenderPipeline
		captureW   = 1920
		captureH   = 1080
		backendRev atomic.Uint32
		ctrl       *session.Controller
	)

	cleanupOnce := sync.Once{}
	cleanup := func() {
		cleanupOnce.Do(func() {
			pipeMu.Lock()
			activePipe := pipe
			pipe = nil
			pipeMu.Unlock()
			if activePipe != nil {
				_ = activePipe.Close()
			}
			if fm != nil {
				fm.Close()
			}
			if cl, ok := injector.(io.Closer); ok {
				_ = cl.Close()
			}
			a.plat.Indicator().Hide()
			if cfgSnap.WallpaperRestore {
				_ = a.plat.Wallpaper().Restore()
			}
			a.plat.DisplayModes().Restore()
			a.mainWin.SetIncomingSessionActive(false, "")
			a.mu.Lock()
			rvz := a.rvzRecv
			if a.incomingCtrl == ctrl {
				a.incomingCtrl = nil
			}
			a.mu.Unlock()
			if rvz != nil {
				rvz.MarkSessionUnderway(false)
			}
			a.rotateTemporaryPassword()
			a.mainWin.SetCredentials(a.identity.DeviceID, a.currentPassword())
			if onDone != nil {
				onDone()
			}
		})
	}

	notifyBackendFallback := func(newProf protocol.VideoCodecProfile, cause error) {
		if cause != nil {
			a.diagWin.AppendLines("encoder", fmt.Sprintf("fallback to %s: %v", protocol.CodecProfileName(newProf), cause))
		}
		if ctrl == nil {
			return
		}
		ctrl.ConfirmCodecProfile(newProf)
		rev := backendRev.Add(1)
		if msg, err := protocol.EncodeCodecCommand(protocol.CodecCmdBackend, rev, newProf); err == nil {
			ctrl.SendVideoCodecMessage(msg)
		}
	}

	buildSessionEncoder := func(prof protocol.VideoCodecProfile, allowCodecChange bool) (media.VideoEncoder, protocol.VideoCodec) {
		wireCodec := protocol.VideoCodecH264
		if protocol.CodecProfileCodec(prof) == protocol.NegotiatedCodecHEVC {
			wireCodec = protocol.VideoCodecHEVC
		}
		primaryEnc, _ := a.plat.NewEncoder(prof)
		if prof == protocol.CodecProfileH264Software && primaryEnc != nil {
			return primaryEnc, wireCodec
		}
		var swFactory func() (media.VideoEncoder, error)
		switch prof {
		case protocol.CodecProfileHEVCHardware:
			if allowCodecChange {
				swFactory = func() (media.VideoEncoder, error) {
					h264hw, _ := a.plat.NewEncoder(protocol.CodecProfileH264Hardware)
					if h264hw != nil {
						inner := media.NewFallbackEncoder(h264hw, func() (media.VideoEncoder, error) {
							return a.plat.NewEncoder(protocol.CodecProfileH264Software)
						})
						inner.OnFallback = notifyBackendFallback
						return inner, nil
					}
					return a.plat.NewEncoder(protocol.CodecProfileH264Software)
				}
			}
		default:
			swFactory = func() (media.VideoEncoder, error) {
				return a.plat.NewEncoder(protocol.CodecProfileH264Software)
			}
		}
		fbEnc := media.NewFallbackEncoder(primaryEnc, swFactory)
		fbEnc.OnFallback = notifyBackendFallback
		return fbEnc, wireCodec
	}

	encProfiles := a.plat.SupportedEncodeProfiles()
	ctrl, err := session.NewController(session.NewQUICTransportAdapter(a.ctx, sess), session.Config{
		Role:                     protocol.AuthRoleReceiver,
		LocalName:                a.localName,
		TemporaryPassword:        pw,
		Proxied:                  proxy.CurrentConfig().Configured(),
		AutoGrantConsent:         true,
		HasVideo:                 len(encProfiles) > 0,
		HevcEncode:               containsProfile(encProfiles, protocol.CodecProfileHEVCHardware),
		EncodeProfiles:           encProfiles,
		WallpaperSupported:       a.plat.Wallpaper().Supported(),
		ScreenResSupported:       a.plat.DisplayModes().Supported(),
		DiagnosticSharingEnabled: cfgSnap.DiagnosticLogSharing,
		InputInjector:            injector,
		Throttle:                 a.throttle,
		Observer: session.Observer{
			OnStateChanged: func(st session.State, detail string) {
				a.diagWin.AppendLines("receiver", fmt.Sprintf("%s: %s", st, detail))
				if st == session.StateReady {
					a.mu.Lock()
					rvz := a.rvzRecv
					a.mu.Unlock()
					if rvz != nil {
						rvz.MarkSessionUnderway(true)
					}
					peer := ctrl.PeerName()
					a.mainWin.SetIncomingSessionActive(true, peer)
					_ = a.plat.Indicator().Show(
						peer,
						func() bool { return ctrl.ToggleRemoteControlSuspension() },
						func() { _ = ctrl.Disconnect("Disconnected by local user") },
					)
					a.plat.Indicator().SetOnLocalMouseOverride(func() {
						paused := ctrl.ToggleRemoteControlSuspension()
						a.plat.Indicator().SetPaused(paused)
					})
				} else if st == session.StateIdle || st == session.StateFailed {
					cleanup()
				}
			},
			OnMessage: func(mt protocol.MessageType, detail string) {
				if mt == protocol.MsgControlRequest {
					if runtime.GOOS == "darwin" && a.plat != nil && a.plat.Permissions() != nil && !a.plat.Permissions().State().Accessibility {
						const reason = "Accessibility permission is required in macOS System Settings"
						if a.diagWin != nil {
							a.diagWin.AppendLines("input", reason)
						}
						_ = ctrl.DenyControl(reason)
						return
					}
					_ = ctrl.GrantControl()
				}
			},
			OnClipboardText: func(txt string) {
				_ = a.clip.ApplyRemote(true, txt)
			},
			OnLogLines: func(lines string) {
				a.diagWin.AppendLines("peer", lines)
			},
			OnVideoReceiveReady: func() {
				pipeMu.Lock()
				alreadyStarted := pipe != nil
				pipeMu.Unlock()
				if alreadyStarted {
					return
				}
				capDev, cerr := a.plat.NewCapturer()
				if cerr != nil {
					a.diagWin.AppendLines("capture", cerr.Error())
					_ = ctrl.Disconnect("Screen video startup failed")
					return
				}
				_ = capDev.SelectMonitor(monIdx)
				initW, initH := 1920, 1080
				if mons, merr := capDev.Monitors(); merr == nil {
					for _, m := range mons {
						if m.Index == monIdx && m.Width > 0 && m.Height > 0 {
							initW, initH = m.Width, m.Height
							break
						}
					}
				}
				allowCodecChange := ctrl.CodecSelectionNegotiated()
				prof := ctrl.InitialCodecProfile()
				if prof == protocol.CodecProfileNone {
					if ctrl.NegotiatedVideoCodec() == protocol.NegotiatedCodecHEVC {
						prof = protocol.CodecProfileHEVCHardware
					} else {
						prof = protocol.CodecProfileH264Hardware
					}
				}
				ctrl.ConfirmCodecProfile(prof)
				fbEnc, wireCodec := buildSessionEncoder(prof, allowCodecChange)
				if oerr := sess.OpenVideoSend(a.ctx); oerr != nil {
					_ = fbEnc.Close()
					_ = capDev.Close()
					_ = ctrl.Disconnect("Screen video startup failed")
					return
				}
				newPipe := media.NewSenderPipeline(capDev, fbEnc, wireCodec, media.QualityBalanced, initW, initH, media.SenderPipelineHooks{
					SendVideo:         sess.SendVideo,
					PendingVideoBytes: sess.PendingVideoBytes,
					SendCursor:        ctrl.SendRemoteCursorState,
					SendActivity:      ctrl.SendVideoSenderActivity,
				})
				pipeMu.Lock()
				pipe = newPipe
				captureW = initW
				captureH = initH
				pipeMu.Unlock()
				newPipe.Start(a.ctx)
			},
			OnVideoKeyFrameRequest: func() {
				pipeMu.Lock()
				activePipe := pipe
				pipeMu.Unlock()
				if activePipe != nil {
					activePipe.RequestKeyFrame()
				}
			},
			OnVideoReceiverFeedback: func(fb protocol.VideoReceiverFeedback) {
				pipeMu.Lock()
				activePipe := pipe
				pipeMu.Unlock()
				if activePipe != nil {
					activePipe.OnReceiverFeedback(fb)
				}
			},
			OnVideoCodecMessage: func(msg string) {
				cmd, rev, prof, ok := protocol.DecodeCodecCommand(msg)
				if !ok || cmd != protocol.CodecCmdRequest {
					return
				}
				pipeMu.Lock()
				activePipe := pipe
				pipeMu.Unlock()
				if activePipe == nil || !containsProfile(ctrl.AvailableCodecProfiles(), prof) {
					if errTxt, err := protocol.EncodeCodecCommand(protocol.CodecCmdError, rev, prof); err == nil {
						ctrl.SendVideoCodecMessage(errTxt)
					}
					return
				}
				enc, wireCodec := buildSessionEncoder(prof, true)
				activePipe.SwitchEncoder(enc, wireCodec)
				ctrl.ConfirmCodecProfile(prof)
				if appTxt, err := protocol.EncodeCodecCommand(protocol.CodecCmdApplied, rev, prof); err == nil {
					ctrl.SendVideoCodecMessage(appTxt)
				}
			},
			OnVideoQualityMessage: func(msg string) {
				reply := "error"
				pipeMu.Lock()
				activePipe := pipe
				w, h := captureW, captureH
				pipeMu.Unlock()
				if preset, ok := media.ParseQualityPreset(msg); ok && activePipe != nil {
					activePipe.SetQualityPreset(preset, w, h)
					reply = "ok:" + msg
				}
				ctrl.SendVideoQualityMessage(reply)
			},
			OnScreenResolutionMessage: func(msg string) {
				if resp, rerr := a.plat.DisplayModes().ApplyWire(msg); rerr == nil && resp != "" {
					ctrl.SendScreenResolutionMessage(resp)
					return
				}
				if rm, derr := protocol.DecodeResolutionMessage(msg); derr == nil {
					if errTxt, eerr := protocol.EncodeResolutionMessage(protocol.ResolutionMessage{
						Kind:     protocol.ResMsgError,
						Sequence: rm.Sequence,
					}); eerr == nil {
						ctrl.SendScreenResolutionMessage(errTxt)
					}
				}
			},
			OnWallpaperMessage: func(msg string) {
				switch msg {
				case "hide":
					if err := a.plat.Wallpaper().Hide(); err == nil {
						ctrl.SendWallpaperMessage("hidden")
					} else {
						ctrl.SendWallpaperMessage("error")
					}
				case "show":
					if err := a.plat.Wallpaper().Restore(); err == nil {
						ctrl.SendWallpaperMessage("visible")
					} else {
						ctrl.SendWallpaperMessage("error")
					}
				}
			},
			OnFilePacket: func(pkt string) {
				if fm != nil {
					fm.HandlePacket(pkt)
				}
			},
		},
	})
	if err != nil {
		_ = sess.Close()
		if onDone != nil {
			onDone()
		}
		return
	}

	fm = session.NewFileTransferManager(ctrl, session.FileTransferObserver{
		OnOpenBrowserRequested: func() {
			fyne.Do(func() {
				ftw := dialogs.NewFileTransferWindow(a.fyneApp, fm)
				ftw.Show()
			})
		},
	})

	a.mu.Lock()
	a.incomingCtrl = ctrl
	a.mu.Unlock()

	sess.BindCallbacks(quic.SessionCallbacks{
		OnControlData: ctrl.OnControlData,
		OnFilePacket:  ctrl.OnFilePacket,
		OnClosed: func(cerr error) {
			ctrl.OnTransportClosed(cerr)
			cleanup()
		},
	})
	_ = ctrl.Start()
}

func (a *letsAssistApp) connectToTarget(rawTarget string) {
	target := strings.TrimSpace(rawTarget)
	if target == "" {
		return
	}

	// Save in MRU list
	a.mu.Lock()
	if a.dialing {
		a.mu.Unlock()
		return
	}
	a.dialing = true
	a.cfg.RecentTargets = config.RecordRecentTarget(a.cfg.RecentTargets, target)
	recents := append([]string(nil), a.cfg.RecentTargets...)
	relays := append([]string(nil), a.cfg.CustomNostrRelays...)
	showHUD := a.cfg.QualityMonitorEnabled
	a.mu.Unlock()
	defer func() {
		a.mu.Lock()
		a.dialing = false
		a.mu.Unlock()
		a.refreshShellNetworkStatus(time.Now())
	}()

	_ = config.SaveAppSettings(a.store, a.cfg)
	a.mainWin.UpdateRecentTargets(recents)

	if len(relays) == 0 {
		relays = config.DefaultNostrRelays
	}

	a.mainWin.SetStatusMessage(i18n.Tf("Connecting to %s...", target))

	ctx, cancel := context.WithTimeout(a.ctx, 90*time.Second)

	// Case 1: Direct host:port address
	if strings.Contains(target, ":") || strings.Contains(target, ".") {
		addrStr := target
		if !strings.Contains(addrStr, ":") {
			addrStr = fmt.Sprintf("%s:%d", addrStr, config.DefaultListeningPort)
		}
		udpAddr, err := net.ResolveUDPAddr("udp", addrStr)
		if err != nil {
			cancel()
			a.setTransientStatus(err.Error(), 6*time.Second)
			return
		}
		dialCtx, dialCancel := context.WithTimeout(ctx, 10*time.Second)
		qSess, err := quic.Dial(dialCtx, udpAddr, quic.DialOptions{})
		dialCancel()
		if err != nil {
			cancel()
			a.setTransientStatus(err.Error(), 6*time.Second)
			return
		}
		cancel()
		a.launchAssistantSession(qSess, target, "", "LAN Direct", showHUD, nil)
		return
	}

	// Case 2: 12-digit Device ID — try LAN LA-ID1 fast path first when unproxied!
	digits := rendezvous.DigitsOnly(target)
	a.mu.Lock()
	lanSvc := a.lanSvc
	a.mu.Unlock()
	if len(digits) == 12 && !proxy.CurrentConfig().Configured() && lanSvc != nil {
		lanCtx, lanCancel := context.WithTimeout(ctx, 1800*time.Millisecond)
		res, lerr := lanSvc.LookupDeviceID(lanCtx, digits)
		lanCancel()
		if lerr == nil && res.IP != nil && res.Port > 0 {
			pin := res.CertPinHash
			dialCtx, dialCancel := context.WithTimeout(ctx, 5*time.Second)
			qSess, qerr := quic.Dial(dialCtx, &net.UDPAddr{IP: res.IP, Port: int(res.Port)}, quic.DialOptions{
				ExpectedCertPin: &pin,
			})
			dialCancel()
			if qerr == nil {
				cancel()
				a.launchAssistantSession(qSess, target, "", "LAN Verified", showHUD, nil)
				return
			}
		}
	}

	// Case 3: Public Rendezvous (Nostr WSS + ntfy fallback) -> OPAQUE Admission -> LAN offer or Tailcat!
	a.mainWin.SetStatusMessage(i18n.Tf("Looking for %s...", target))
	dial, err := rendezvous.StartDial(ctx, rendezvous.DialConfig{
		TargetID:  digits,
		LocalName: a.localName,
		PrivKey:   a.privKey,
		Relays:    relays,
	})
	if err != nil {
		cancel()
		a.setTransientStatus(err.Error(), 6*time.Second)
		return
	}

	var suppliedPW string
	prompted := false
	for {
		snap := dial.Snapshot()
		if snap.State == rendezvous.DialFailed || snap.State == rendezvous.DialCancelled {
			dial.Close()
			cancel()
			a.setTransientStatus(snap.Detail, 6*time.Second)
			return
		}
		if snap.State == rendezvous.DialAwaitingPassword && !prompted {
			prompted = true
			a.mainWin.SetStatusMessage(i18n.T("Enter the One-time password shown on the remote machine"))
			pwRes := make(chan string, 1)
			fyne.Do(func() {
				dialogs.ShowPasswordPrompt(
					a.mainWin.Window(),
					snap.PeerName,
					func(pw string) { pwRes <- pw },
					func() { pwRes <- "" },
				)
			})
			pw := <-pwRes
			if pw == "" {
				dial.Close()
				cancel()
				return
			}
			suppliedPW = pw
			a.mainWin.SetStatusMessage(i18n.T("Checking password..."))
			dial.SupplyPassword(pw)
		}
		if snap.State == rendezvous.DialGranted {
			break
		}
		time.Sleep(40 * time.Millisecond)
	}

	// Request Tailcat immediately after DialGranted; keep any unproxied LAN address strictly as fallback
	// (matching LetsAssistInternetSession.pas).
	if proxy.CurrentConfig().Configured() {
		a.mainWin.SetStatusMessage(i18n.T("Preparing connection through proxy..."))
	} else {
		a.mainWin.SetStatusMessage(i18n.T("Preparing private network..."))
	}
	dial.RequestTailcat()

	tryFallbackAddr := func(addr *net.UDPAddr) bool {
		if addr == nil {
			return false
		}
		lanTryCtx, lanTryCancel := context.WithTimeout(ctx, 2500*time.Millisecond)
		qSess, qerr := quic.Dial(lanTryCtx, addr, quic.DialOptions{})
		lanTryCancel()
		if qerr != nil {
			return false
		}
		dial.Close()
		cancel()
		a.launchAssistantSession(qSess, target, suppliedPW, "LAN Direct", showHUD, nil)
		return true
	}

	var fallbackAddr *net.UDPAddr
	offerTimer := time.NewTimer(30 * time.Second)
	defer offerTimer.Stop()
	for {
		select {
		case offer, ok := <-dial.Offers():
			if !ok {
				if tryFallbackAddr(fallbackAddr) {
					return
				}
				dial.Close()
				cancel()
				a.setTransientStatus("Peer closed rendezvous transport negotiation", 6*time.Second)
				return
			}
			if strings.HasPrefix(offer, "address ") && !proxy.CurrentConfig().Configured() {
				parts := strings.Fields(offer)
				if len(parts) == 3 {
					ip := net.ParseIP(parts[1])
					if pNum, perr := strconv.Atoi(parts[2]); perr == nil && ip != nil && pNum > 0 && pNum <= 65535 {
						fallbackAddr = &net.UDPAddr{IP: ip, Port: pNum}
					}
				}
			} else if strings.HasPrefix(offer, "tailcat ") {
				tcAddr := strings.TrimSpace(strings.TrimPrefix(offer, "tailcat "))
				tcEp, terr := tailcat.Dial(a.ctx, tcAddr, nil)
				if terr != nil {
					if tryFallbackAddr(fallbackAddr) {
						return
					}
					dial.Close()
					cancel()
					a.setTransientStatus(terr.Error(), 6*time.Second)
					return
				}
				tcDialCtx, tcDialCancel := context.WithTimeout(ctx, 20*time.Second)
				qSess, qerr := quic.Dial(tcDialCtx, tcEp.RemoteAddr(), quic.DialOptions{
					PacketConn: tcEp.PacketConn(),
					TunnelMTU:  true,
				})
				tcDialCancel()
				if qerr != nil {
					_ = tcEp.Close()
					if tryFallbackAddr(fallbackAddr) {
						return
					}
					dial.Close()
					cancel()
					a.setTransientStatus(qerr.Error(), 6*time.Second)
					return
				}
				dial.Close()
				cancel()
				a.launchAssistantSession(qSess, target, suppliedPW, "Tailcat P2P/DERP", showHUD, func() {
					_ = tcEp.Close()
				})
				return
			}
		case <-offerTimer.C:
			if tryFallbackAddr(fallbackAddr) {
				return
			}
			dial.Close()
			cancel()
			a.setTransientStatus("Timed out waiting for peer transport", 6*time.Second)
			return
		case <-ctx.Done():
			dial.Close()
			cancel()
			return
		}
	}
}

func (a *letsAssistApp) launchAssistantSession(
	qSess *quic.Session,
	peerLabel string,
	upfrontPassword string,
	pathSummary string,
	showHUD bool,
	onCloseExtra func(),
) {
	var (
		ctrl           *session.Controller
		fm             *session.FileTransferManager
		ftWin          *dialogs.FileTransferWindow
		stateMu        sync.Mutex
		rWin           *viewer.RemoteSessionWindow
		asyncD         *media.AsyncVideoDecoder
		controlGranted bool
		cleaned        bool
		readyOnce      sync.Once
		codecReqRev    atomic.Uint32
	)

	qSess.AllowVideoReceive(false)
	decProfiles := a.plat.SupportedDecodeProfiles()
	decBackend, _ := a.plat.NewDecoder(protocol.CodecProfileH264Hardware)
	if decBackend == nil {
		decBackend, _ = a.plat.NewDecoder(protocol.CodecProfileH264Software)
	}

	cleanupSession := func(closeWin bool) {
		stateMu.Lock()
		if cleaned {
			stateMu.Unlock()
			return
		}
		cleaned = true
		d := asyncD
		asyncD = nil
		w := rWin
		f := fm
		stateMu.Unlock()

		a.mu.Lock()
		if a.activeAssistantCtrl == ctrl {
			a.activeAssistantCtrl = nil
		}
		a.mu.Unlock()

		if d != nil {
			_ = d.Close()
		}
		if f != nil {
			f.Close()
		}
		if closeWin && w != nil {
			fyne.Do(w.Close)
		}
		_ = qSess.Close()
		if onCloseExtra != nil {
			onCloseExtra()
		}
	}

	var err error
	ctrl, err = session.NewController(session.NewQUICTransportAdapter(a.ctx, qSess), session.Config{
		Role:              protocol.AuthRoleAssistant,
		LocalName:         a.localName,
		TemporaryPassword: upfrontPassword,
		Proxied:           proxy.CurrentConfig().Configured(),
		HasVideo:          decBackend != nil,
		HevcDecode:        containsProfile(decProfiles, protocol.CodecProfileHEVCHardware),
		DecodeProfiles:    decProfiles,
		Observer: session.Observer{
			OnStateChanged: func(st session.State, detail string) {
				a.diagWin.AppendLines("assistant", fmt.Sprintf("%s: %s", st, detail))
				switch st {
				case session.StateAwaitingPassword:
					peerName := ctrl.PeerName()
					if peerName == "" {
						peerName = peerLabel
					}
					a.mainWin.SetStatusMessage(i18n.T("Enter the One-time password shown on the remote machine"))
					fyne.Do(func() {
						dialogs.ShowPasswordPrompt(
							a.mainWin.Window(),
							peerName,
							func(pw string) {
								a.mainWin.SetStatusMessage(i18n.T("Checking password..."))
								go func() {
									if serr := ctrl.SupplyTemporaryPassword(pw); serr != nil {
										a.setTransientStatus(serr.Error(), 6*time.Second)
										_ = ctrl.Disconnect("Invalid password")
										cleanupSession(false)
									}
								}()
							},
							func() {
								go func() {
									_ = ctrl.Disconnect("Cancelled")
									cleanupSession(false)
								}()
							},
						)
					})
				case session.StateReady:
					readyOnce.Do(func() {
						stateMu.Lock()
						isCleaned := cleaned
						stateMu.Unlock()
						if isCleaned {
							return
						}
						a.mainWin.SetStatusMessage("")
						if initProf := ctrl.InitialCodecProfile(); initProf != protocol.CodecProfileNone {
							ctrl.ConfirmCodecProfile(initProf)
						}

						var newWin *viewer.RemoteSessionWindow
						var newAsyncD *media.AsyncVideoDecoder
						readyCh := make(chan struct{})
						fyne.Do(func() {
							newWin = viewer.NewRemoteSessionWindow(a.fyneApp, peerLabel, showHUD, viewer.RemoteSessionActions{
								OnSendInput: func(ev protocol.RemoteInputEvent) {
									if ctrl != nil {
										_ = ctrl.SendRemoteInput(ev)
									}
								},
								OnToggleControl: func(enable bool) {
									if ctrl == nil {
										return
									}
									if enable {
										_ = ctrl.RequestControl()
									} else {
										_ = ctrl.RevokeControl("Disabled by assistant")
										if newWin != nil {
											newWin.SetControlGranted(false)
										}
									}
								},
								OnSelectQuality: func(preset media.QualityPreset) {
									if ctrl != nil {
										ctrl.SendVideoQualityMessage(preset.WireName())
									}
								},
								OnSelectCodecProfile: func(profile protocol.VideoCodecProfile) {
									if ctrl == nil || !ctrl.CodecSelectionNegotiated() {
										return
									}
									rev := codecReqRev.Add(1)
									if cmdTxt, err := protocol.EncodeCodecCommand(protocol.CodecCmdRequest, rev, profile); err == nil {
										ctrl.SendVideoCodecMessage(cmdTxt)
									}
								},
								OnToggleWallpaper: func(hide bool) {
									if ctrl == nil {
										return
									}
									if hide {
										ctrl.SendWallpaperMessage("hide")
									} else {
										ctrl.SendWallpaperMessage("show")
									}
								},
								OnOpenFiles: func() {
									if fm == nil {
										return
									}
									if ftWin == nil {
										ftWin = dialogs.NewFileTransferWindow(a.fyneApp, fm)
									}
									ftWin.Show()
								},
								OnOpenDiagnostics: func() {
									a.diagWin.Show()
								},
								OnDisconnect: func() {
									if ctrl != nil {
										_ = ctrl.Disconnect("Viewer closed")
									}
									cleanupSession(false)
								},
							})
							// Stage 2 zero-copy GPU presenter hook with automatic Stage 1 fallback:
							newWin.WrapPresenter(func(fb media.VideoPresenter) media.VideoPresenter {
								return a.plat.TryWrapZeroCopyPresenter(newWin.Window(), fb)
							})

							stateMu.Lock()
							if cleaned {
								stateMu.Unlock()
								newWin.Close()
								close(readyCh)
								return
							}
							rWin = newWin
							if decBackend != nil {
								newAsyncD = media.NewAsyncVideoDecoder(decBackend, newWin.Presenter(), func() {
									if ctrl != nil {
										_ = ctrl.RequestVideoKeyFrame()
									}
								})
								asyncD = newAsyncD
							}
							granted := controlGranted
							stateMu.Unlock()

							if granted {
								newWin.SetControlGranted(true)
							}
							newWin.Show()
							close(readyCh)
						})

						select {
						case <-readyCh:
						case <-a.ctx.Done():
							return
						}

						stateMu.Lock()
						activeWin := rWin
						activeAsyncD := asyncD
						stateMu.Unlock()
						if activeWin == nil {
							return
						}

						a.mu.Lock()
						a.activeAssistantCtrl = ctrl
						a.mu.Unlock()

						if decBackend != nil {
							qSess.AllowVideoReceive(true)
							_ = ctrl.AnnounceVideoReceiveReady()
						}
						_ = ctrl.RequestControl()
						go a.viewerTelemetryLoop(qSess, ctrl, activeAsyncD, activeWin, pathSummary)
					})
				case session.StateFailed, session.StateIdle:
					if st == session.StateFailed && detail != "" {
						a.setTransientStatus(detail, 6*time.Second)
					} else if reason := ctrl.PeerDisconnectReason(); reason != "" {
						a.setTransientStatus(reason, 6*time.Second)
					}
					cleanupSession(true)
				}
			},
			OnMessage: func(mt protocol.MessageType, detail string) {
				if mt == protocol.MsgControlGranted {
					stateMu.Lock()
					controlGranted = true
					w := rWin
					stateMu.Unlock()
					if w != nil {
						w.SetControlGranted(true)
					}
				} else if mt == protocol.MsgControlRevoked || mt == protocol.MsgControlDenied {
					stateMu.Lock()
					controlGranted = false
					w := rWin
					stateMu.Unlock()
					if w != nil {
						w.SetControlGranted(false)
					}
					if detail != "" {
						if a.diagWin != nil {
							a.diagWin.AppendLines("input", detail)
						}
						a.setTransientStatus(detail, 5*time.Second)
					}
				}
			},
			OnRemoteCursor: func(cur protocol.RemoteCursorState) {
				stateMu.Lock()
				w := rWin
				stateMu.Unlock()
				if w != nil {
					w.VideoWidget().ApplyRemoteCursor(cur)
				}
			},
			OnVideoCodecMessage: func(msg string) {
				cmd, _, prof, ok := protocol.DecodeCodecCommand(msg)
				if !ok {
					return
				}
				switch cmd {
				case protocol.CodecCmdApplied, protocol.CodecCmdBackend:
					ctrl.ConfirmCodecProfile(prof)
					a.diagWin.AppendLines("codec", fmt.Sprintf("active codec profile: %s", protocol.CodecProfileName(prof)))
				case protocol.CodecCmdError:
					a.diagWin.AppendLines("codec", fmt.Sprintf("peer rejected codec profile: %s", protocol.CodecProfileName(prof)))
				}
			},
			OnVideoQualityMessage: func(msg string) {
				a.diagWin.AppendLines("quality", msg)
			},
			OnScreenResolutionMessage: func(msg string) {
				a.diagWin.AppendLines("display", msg)
			},
			OnWallpaperMessage: func(msg string) {
				a.diagWin.AppendLines("wallpaper", msg)
			},
			OnClipboardText: func(txt string) {
				_ = a.clip.ApplyRemote(true, txt)
			},
			OnLogLines: func(lines string) {
				a.diagWin.AppendLines("remote", lines)
			},
			OnFilePacket: func(pkt string) {
				if fm != nil {
					fm.HandlePacket(pkt)
				}
			},
		},
	})
	if err != nil {
		a.setTransientStatus(err.Error(), 6*time.Second)
		cleanupSession(false)
		return
	}

	fm = session.NewFileTransferManager(ctrl, session.FileTransferObserver{
		OnProgress: func(p session.TransferProgress) {
			if ftWin != nil {
				ftWin.OnProgress(p)
			}
		},
	})

	qSess.BindCallbacks(quic.SessionCallbacks{
		OnControlData: ctrl.OnControlData,
		OnVideoData: func(data []byte) {
			stateMu.Lock()
			d := asyncD
			stateMu.Unlock()
			if d != nil {
				_ = d.FeedStreamBytes(data)
			}
		},
		OnFilePacket: ctrl.OnFilePacket,
		OnClosed: func(cerr error) {
			ctrl.OnTransportClosed(cerr)
		},
	})
	_ = ctrl.Start()
}

func (a *letsAssistApp) viewerTelemetryLoop(
	qSess *quic.Session,
	ctrl *session.Controller,
	asyncD *media.AsyncVideoDecoder,
	rWin *viewer.RemoteSessionWindow,
	pathSummary string,
) {
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()
	var prevBytes uint64
	var prevAt = time.Now()
	var ticks int

	for range ticker.C {
		if ctrl.State() != session.StateReady {
			return
		}
		ticks++
		if ticks%5 == 0 {
			ctrl.Tick(time.Now())
		}
		var fb protocol.VideoReceiverFeedback
		if asyncD != nil {
			fb = asyncD.SnapshotFeedback(150)
			_ = ctrl.SendVideoReceiverFeedback(fb)
		}
		tel := qSess.Telemetry()
		now := time.Now()
		dt := now.Sub(prevAt).Seconds()
		var mbps float64
		if dt > 0 && tel.BytesReceived >= prevBytes {
			mbps = float64(tel.BytesReceived-prevBytes) * 8.0 / (dt * 1_000_000.0)
		}
		prevBytes = tel.BytesReceived
		prevAt = now

		var lossPct float64
		if tel.PacketsSent > 0 {
			lossPct = float64(tel.PacketsLost) * 100.0 / float64(tel.PacketsSent)
		}
		w, h := 1920, 1080
		if img := rWin.VideoWidget().VideoCanvas().Image; img != nil {
			b := img.Bounds()
			if b.Dx() > 16 {
				w, h = b.Dx(), b.Dy()
			}
		}
		rWin.UpdateHUD(viewer.HUDMetrics{
			CodecLabel:    protocol.CodecMonitorName(ctrl.NegotiatedVideoCodec(), ctrl.ActiveCodecProfile()),
			Width:         w,
			Height:        h,
			DecodedFPS:    float64(fb.DecodedFPSTenths) / 10.0,
			DisplayedFPS:  float64(fb.DisplayedFPSTenths) / 10.0,
			BitrateMbps:   mbps,
			RTT:           tel.SmoothedRTT,
			PacketLossPct: lossPct,
			PathSummary:   pathSummary,
		})
	}
}

func containsProfile(list []protocol.VideoCodecProfile, target protocol.VideoCodecProfile) bool {
	for _, p := range list {
		if p == target {
			return true
		}
	}
	return false
}

func hasArg(flag string) bool {
	for _, arg := range os.Args[1:] {
		if arg == flag {
			return true
		}
	}
	return false
}

func firstLocalIPv4() string {
	for _, s := range lan.ActivePhysicalSubnets() {
		ip := lan.Uint32ToIPv4(s.Address)
		if !ip.IsLinkLocalUnicast() {
			return ip.String()
		}
	}
	return ""
}
