package main

import (
	"context"
	"crypto/ed25519"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/app"
	"fyne.io/fyne/v2/dialog"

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
	"github.com/LetsAssistProject/letsassist/internal/update"
	"github.com/LetsAssistProject/letsassist/pkg/proxy"
)

type letsAssistApp struct {
	fyneApp       fyne.App
	plat          platform.Provider
	store         *config.Store
	fontSmoothing platform.FontSmoothingController
	auditLog      *audit.SecurityAuditLog
	throttle      *audit.AuthenticationThrottle

	tlsCert    tls.Certificate
	tlsBinding [32]byte
	identity   config.StoredDeviceIdentity
	privKey    ed25519.PrivateKey
	localName  string

	mu                  sync.Mutex
	cfg                 config.AppSettings
	tempPassword        string
	selectedMonitor     int
	activeListenPort    uint16
	dialing             bool
	statusHoldUntil     time.Time
	incomingBusy        bool
	incomingState       session.State
	incomingCtrl        *session.Controller
	activeAssistantCtrl *session.Controller
	rendezvousRestartMu sync.Mutex

	clip      *session.SessionClipboard
	mainWin   *mainwin.MainWindow
	fileWin   *dialogs.FileTransferWindow // owned by the Fyne thread
	diagWin   *dialogs.DiagnosticsWindow
	diagLog   *audit.DiagnosticLogger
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
	privileges := plat.Privileges()
	privileges.WaitForElevationRestart(os.Args[1:])

	store, err := config.NewStore("")
	if err != nil {
		return err
	}
	cfg, err := config.LoadAppSettings(store)
	if err != nil {
		return err
	}

	// Auto-elevate on Windows if configured and not already relaunched via --elevation-restart.
	if runtime.GOOS == "windows" && cfg.AlwaysElevateWindows &&
		!hasArg(platform.ElevationRestartFlag) && privileges.NeedsElevationBanner() {
		if err := privileges.RestartElevated(nil); err == nil || errors.Is(err, syscall.Errno(1223)) {
			// Exit cleanly both on elevation handoff and when the user cancels UAC.
			return nil
		}
	}
	diagnosticLog := audit.NewDiagnosticLogger(config.LogsDir(store.Dir()), cfg.SaveLocalDiagnosticLogs)
	_ = diagnosticLog.Log(audit.DiagnosticInfo, "application", "LetsAssist started")
	defer func() { _ = diagnosticLog.Log(audit.DiagnosticInfo, "application", "LetsAssist stopped") }()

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
	pCfg, proxyErr := cfg.Proxy.ToProxyConfig()
	if proxyErr == nil {
		proxyErr = proxy.SetConfig(pCfg)
	}
	if proxyErr != nil {
		proxy.ApplyPrepared(proxy.Config{Error: proxyErr.Error()})
		_ = diagnosticLog.Log(audit.DiagnosticWarning, "proxy", proxyErr.Error())
	}

	if cfg.Language != "" {
		i18n.SetLanguage(cfg.Language)
	} else {
		i18n.SetLanguage("system")
	}

	appID := "org.letsassist.LetsAssist.go"
	if runtime.GOOS == "linux" || runtime.GOOS == "darwin" {
		appID = "org.letsassist.LetsAssist"
	}
	if runtime.GOOS == "linux" {
		_ = os.Setenv("RESOURCE_NAME", appID)
	}
	fyneApp := app.NewWithID(appID)
	fyneApp.SetIcon(assets.AppIconResource)
	thm := uitheme.New(uitheme.ParseMode(string(cfg.Theme)))
	fyneApp.Settings().SetTheme(thm)
	uitheme.ApplyNativeAppearance(thm.Mode())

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
		diagLog:      diagnosticLog,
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
	if wp := plat.Wallpaper(); wp != nil && wp.Supported() {
		if err := wp.Restore(); err != nil {
			a.appendDiagnostic(nil, audit.DiagnosticWarning, "wallpaper", err.Error())
		}
	}
	if desktop, ok := plat.(interface {
		NewFontSmoothing(*config.Store) (platform.FontSmoothingController, error)
	}); ok {
		a.fontSmoothing, err = desktop.NewFontSmoothing(store)
		if err != nil {
			a.appendDiagnostic(nil, audit.DiagnosticWarning, "font smoothing", err.Error())
		} else {
			defer a.fontSmoothing.Close()
			if err := a.fontSmoothing.Restore(); err != nil {
				a.appendDiagnostic(nil, audit.DiagnosticWarning, "font smoothing", err.Error())
			}
		}
	}
	a.clip = session.NewSessionClipboard(plat.NewClipboard(fyneApp), a.sendActiveClipboardText)

	var relaunchFn func()
	if runtime.GOOS == "darwin" {
		relaunchFn = a.relaunchMacApp
	}

	desktopConsent, _ := plat.(interface{ RequiresDesktopConsent() bool })
	usesPortal := desktopConsent != nil && desktopConsent.RequiresDesktopConsent()
	a.mainWin = mainwin.NewMainWindow(
		fyneApp,
		thm,
		cfg,
		devID.DeviceID,
		tempPW,
		mainwin.Actions{
			OnClosed: func() {
				cancel()
				a.closeFileBrowser()
			},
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
			ScreenChosenByPortal: usesPortal,
			OnSaveSettings:       a.saveSettings,
			OnSaveProxy:          func(updated config.AppSettings) error { return a.saveNetworkSettings(updated, true) },
			OnSaveRelays:         func(updated config.AppSettings) error { return a.saveNetworkSettings(updated, false) },
			OnOpenDiagnostics:    func() { a.diagWin.Show() },
			OnOpenLogFolder:      func() { go a.openLogFolder() },
			OnElevateWindows:     a.restartElevated,
			OnRelaunchApp:        relaunchFn,
			OnOpenReleasePage:    a.openReleasePage,
			OnDisconnectIncoming: func() {
				a.mu.Lock()
				ic := a.incomingCtrl
				a.mu.Unlock()
				if ic != nil {
					go func() { _ = ic.Disconnect("Disconnected by local user") }()
				}
			},
			GetOverlayStatus: func() string {
				if proxy.CurrentConfig().RequiresRelay() {
					return i18n.T("Tailcat (DERP via proxy)")
				}
				return i18n.T("Tailcat Direct P2P / Peer-Relay / DERP (UDP 45820 + HTTPS 443)")
			},
			GetPermissions:     plat.Permissions().State,
			OpenPermissionPane: plat.Permissions().OpenSystemPane,
		},
	)

	a.mainWin.SetElevationBannerVisible(privileges.NeedsElevationBanner())
	a.mainWin.SetPermissionsBannerVisible(plat.Permissions().NeedsBanner())
	if !usesPortal {
		if capProbe, err := plat.NewCapturer(); err == nil && capProbe != nil {
			if mons, merr := capProbe.Monitors(); merr == nil {
				a.selectedMonitor = media.RememberedMonitor(mons, cfg.DisplaySelection)
				a.mainWin.SetMonitors(mons)
			}
			_ = capProbe.Close()
		}
	}

	go a.startBackgroundServices()
	go a.housekeepingLoop()
	go func() {
		_ = audit.PruneDiagnosticLogs(config.LogsDir(store.Dir()), 14*24*time.Hour, 50)
	}()
	go func() {
		if ver := update.CheckLatestRelease(a.ctx); ver != "" {
			a.mainWin.SetUpdateAvailable(ver)
		}
	}()

	configurePlatformWindowClass(appID)
	a.mainWin.ShowAndRun()
	cancel()
	a.diagWin.Close()
	a.clip.Close()

	a.mu.Lock()
	ic := a.incomingCtrl
	ac := a.activeAssistantCtrl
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
		var closing sync.WaitGroup
		for _, ctrl := range []*session.Controller{ic, ac} {
			if ctrl != nil {
				closing.Go(func() { _ = ctrl.Disconnect("Application closing") })
			}
		}
		closing.Wait()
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
	case <-time.After(3 * time.Second):
	}
	if a.auditLog != nil {
		_ = a.auditLog.Record("app_stopped")
	}
	return nil
}

func (a *letsAssistApp) closeFileBrowser() {
	if a.fileWin != nil {
		a.fileWin.Close()
		a.fileWin = nil
	}
}

func (a *letsAssistApp) restartElevated() {
	if err := a.plat.Privileges().RestartElevated(nil); err == nil {
		a.fyneApp.Quit()
	}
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
	a.mu.Lock()
	prevPort := a.cfg.ListeningPort
	activeSession := a.dialing || a.incomingBusy || a.activeAssistantCtrl != nil
	canRebind := a.quicLocal != nil && len(a.tlsCert.Certificate) > 0
	if updated.ListeningPort != prevPort && canRebind {
		if activeSession {
			a.mu.Unlock()
			return errors.New(i18n.T("LetsAssist session active"))
		}
		a.mu.Unlock()

		newLn, err := quic.Listen(quic.ListenOptions{
			ListenAddr:  net.JoinHostPort("", strconv.Itoa(int(updated.ListeningPort))),
			Certificate: a.tlsCert,
		})
		if err != nil {
			return fmt.Errorf("UDP port %d: %w", updated.ListeningPort, err)
		}
		boundPort := uint16(newLn.Addr().(*net.UDPAddr).Port)

		a.mu.Lock()
		if a.dialing || a.incomingBusy || a.activeAssistantCtrl != nil {
			a.mu.Unlock()
			_ = newLn.Close()
			return errors.New(i18n.T("LetsAssist session active"))
		}
		updated.Proxy = a.cfg.Proxy
		updated.CustomNostrRelays = a.cfg.CustomNostrRelays
		updated.CustomMQTTRelays = a.cfg.CustomMQTTRelays
		if err := a.saveSettingsLocked(updated, nil); err != nil {
			a.mu.Unlock()
			_ = newLn.Close()
			return err
		}
		oldLn := a.quicLocal
		a.quicLocal = newLn
		a.activeListenPort = boundPort
		lanSvc := a.lanSvc
		a.mu.Unlock()

		if oldLn != nil {
			_ = oldLn.Close()
		}
		if lanSvc != nil {
			lanSvc.SetQUICPort(boundPort)
		}
		go a.acceptQUICLoop(newLn)
		a.refreshShellNetworkStatus(time.Now())
		go a.restartRendezvousReceiver()
		return nil
	}
	defer a.mu.Unlock()
	updated.Proxy = a.cfg.Proxy
	updated.CustomNostrRelays = a.cfg.CustomNostrRelays
	updated.CustomMQTTRelays = a.cfg.CustomMQTTRelays
	return a.saveSettingsLocked(updated, nil)
}
func (a *letsAssistApp) saveSettingsLocked(updated config.AppSettings, prepared *proxy.Config) error {
	updated.RecentTargets = a.cfg.RecentTargets
	updated.QualityMonitorEnabled = a.cfg.QualityMonitorEnabled
	if err := config.SaveChangedAppSettings(a.store, a.cfg, updated); err != nil {
		return err
	}
	if prepared != nil {
		proxy.ApplyPrepared(*prepared)
	}
	a.cfg = updated
	loggingEnabled := a.diagLog != nil && a.diagLog.SetEnabled(updated.SaveLocalDiagnosticLogs) && updated.SaveLocalDiagnosticLogs
	if loggingEnabled {
		_ = a.diagLog.Log(audit.DiagnosticInfo, "application", "Local diagnostic logging enabled")
	}
	return nil
}

func (a *letsAssistApp) openReleasePage() {
	u, err := url.Parse(update.LatestReleasePage)
	if err == nil {
		err = a.fyneApp.OpenURL(u)
	}
	if err != nil {
		a.appendDiagnostic(nil, audit.DiagnosticWarning, "update", err.Error())
		a.setTransientStatus(i18n.Tf("Could not open the latest release. Open %s in your browser.", update.LatestReleasePage), 8*time.Second)
	}
}

func (a *letsAssistApp) openLogFolder() {
	folder := config.LogsDir(a.store.Dir())
	err := os.MkdirAll(folder, 0o700)
	if err == nil {
		switch runtime.GOOS {
		case "windows":
			cmd := exec.Command("explorer.exe", folder)
			err = cmd.Start()
			if err == nil {
				// Explorer can hand the request off to an existing process.
				_ = cmd.Wait()
			}
		case "darwin":
			err = exec.Command("/usr/bin/open", folder).Run()
		default:
			err = exec.Command("xdg-open", folder).Run()
		}
	}
	if err != nil {
		a.appendDiagnostic(nil, audit.DiagnosticWarning, "application", err.Error())
		fyne.Do(func() {
			dialog.ShowInformation(i18n.T("Local diagnostic logs"), i18n.T("Could not open the log folder."), a.mainWin.Window())
		})
	}
}

func (a *letsAssistApp) appendDiagnostic(log *audit.DiagnosticSession, level audit.DiagnosticLevel, prefix, block string) {
	if log != nil {
		_ = log.Log(level, prefix, block)
	} else if a.diagLog != nil {
		_ = a.diagLog.Log(level, prefix, block)
	}
	if a.diagWin != nil {
		a.diagWin.AppendLines(prefix, block)
	}
}

func (a *letsAssistApp) saveNetworkSettings(updated config.AppSettings, applyProxy bool) error {
	a.mu.Lock()
	if a.dialing || a.incomingBusy || a.activeAssistantCtrl != nil {
		a.mu.Unlock()
		return errors.New(i18n.T("LetsAssist session active"))
	}
	a.mu.Unlock()

	var prepared *proxy.Config
	if applyProxy {
		cfg, err := updated.Proxy.ToProxyConfig()
		if err != nil {
			return err
		}
		cfg, err = cfg.Prepare()
		if err != nil {
			return err
		}
		prepared = &cfg
	}

	a.mu.Lock()
	if a.dialing || a.incomingBusy || a.activeAssistantCtrl != nil {
		a.mu.Unlock()
		return errors.New(i18n.T("LetsAssist session active"))
	}
	next := a.cfg
	if applyProxy {
		next.Proxy = updated.Proxy
	} else {
		next.CustomNostrRelays = updated.CustomNostrRelays
		next.CustomMQTTRelays = updated.CustomMQTTRelays
	}
	if err := a.saveSettingsLocked(next, prepared); err != nil {
		a.mu.Unlock()
		return err
	}
	a.mu.Unlock()
	if applyProxy {
		if err := proxy.AuthorizeForURL("https://nostr.mom"); err != nil {
			a.appendDiagnostic(nil, audit.DiagnosticWarning, "proxy", err.Error())
		}
	}
	go a.restartRendezvousReceiver()
	return nil
}

func listeningStatusText(port uint16) string {
	if port == 0 {
		return i18n.T("Starting...")
	}
	return fmt.Sprintf("%s - %s", i18n.T("Listening"), i18n.Tf("UDP port %s", strconv.Itoa(int(port))))
}

func (a *letsAssistApp) setTransientStatus(msg string, hold time.Duration) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if hold > 0 {
		a.statusHoldUntil = time.Now().Add(hold)
	} else {
		a.statusHoldUntil = time.Time{}
	}
	a.mainWin.SetStatusMessage(msg)
}

// shellStatusText is called with a.mu held. An empty result preserves the
// status of an outbound connection or a transient message.
func (a *letsAssistApp) shellStatusText(now time.Time) string {
	if a.dialing || now.Before(a.statusHoldUntil) {
		return ""
	}
	if a.incomingState != session.StateIdle {
		return i18n.T(a.incomingState.String())
	}
	return listeningStatusText(a.activeListenPort)
}

func (a *letsAssistApp) refreshShellNetworkStatus(now time.Time) {
	a.mu.Lock()
	rvz := a.rvzRecv
	lanSvc := a.lanSvc
	a.mu.Unlock()

	rvzReady := rvz != nil && rvz.Ready()
	lanAvail := !proxy.CurrentConfig().RequiresRelay() && lanSvc != nil && lanSvc.Available()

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

	a.mu.Lock()
	defer a.mu.Unlock()
	a.mainWin.SetNetworkStatus(rvzLED, rvzHint, lanLED, lanHint, a.shellStatusText(now))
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
	ln, err := quic.Listen(quic.ListenOptions{
		ListenAddr:  net.JoinHostPort("", strconv.Itoa(int(port))),
		Certificate: a.tlsCert,
	})
	if err == nil {
		port = uint16(ln.Addr().(*net.UDPAddr).Port)
		a.mu.Lock()
		if a.ctx.Err() != nil {
			a.mu.Unlock()
			_ = ln.Close()
			return
		}
		a.quicLocal = ln
		a.activeListenPort = port
		a.mu.Unlock()
		a.refreshShellNetworkStatus(time.Now())
		go a.acceptQUICLoop(ln)
	} else {
		port = 0
		a.appendDiagnostic(nil, audit.DiagnosticError, "quic", err.Error())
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

	// 3. Public Rendezvous Receiver (Nostr WSS + MQTT-over-WSS fallback over pkg/httpws)
	a.restartRendezvousReceiver()
}

func resolveEffectiveMQTTBrokers(custom []string) []config.MQTTBroker {
	if raw := strings.TrimSpace(os.Getenv("LETSASSIST_RENDEZVOUS_MQTT_BROKERS")); raw != "" {
		raw = strings.ReplaceAll(raw, ",", "\n")
		if brokers, err := config.ResolveMQTTBrokers([]string{raw}); err == nil && len(brokers) > 0 {
			return brokers
		}
	}
	brokers, err := config.ResolveMQTTBrokers(custom)
	if err != nil {
		return config.DefaultMQTTBrokers
	}
	return brokers
}

func (a *letsAssistApp) restartRendezvousReceiver() {
	a.rendezvousRestartMu.Lock()
	defer a.rendezvousRestartMu.Unlock()
	if a.ctx.Err() != nil {
		return
	}
	a.mu.Lock()
	oldRvz := a.rvzRecv
	a.rvzRecv = nil
	port := a.activeListenPort
	relays := append([]string(nil), a.cfg.CustomNostrRelays...)
	mqttRelays := append([]string(nil), a.cfg.CustomMQTTRelays...)
	a.mu.Unlock()

	if oldRvz != nil {
		oldRvz.Close()
	}
	if len(relays) == 0 {
		relays = config.DefaultNostrRelays
	}
	mqttBrokers := resolveEffectiveMQTTBrokers(mqttRelays)

	rvz, err := rendezvous.StartReceiver(a.ctx, rendezvous.ReceiverConfig{
		ID:             a.identity.RawDigits,
		LocalName:      a.localName,
		LocalAddress:   firstLocalIPv4(),
		ListenPort:     port,
		Proxied:        proxy.CurrentConfig().RequiresRelay(),
		Password:       a.currentPassword,
		PrivKey:        a.privKey,
		Throttle:       a.throttle,
		Relays:         relays,
		MQTTBrokers:    mqttBrokers,
		OnStartTailcat: a.startEphemeralTailcatReceiver,
	})
	if err == nil {
		a.mu.Lock()
		if a.ctx.Err() != nil {
			a.mu.Unlock()
			rvz.Close()
			return
		}
		a.rvzRecv = rvz
		a.mu.Unlock()
		a.refreshShellNetworkStatus(time.Now())
	} else {
		a.appendDiagnostic(nil, audit.DiagnosticWarning, "rendezvous", err.Error())
	}
}

func (a *letsAssistApp) startEphemeralTailcatReceiver(ctx context.Context) (string, error) {
	acceptCtx, cancel := context.WithTimeout(ctx, 45*time.Second)
	ep, err := tailcat.Listen(acceptCtx, nil)
	if err != nil {
		cancel()
		return "", err
	}
	go func() {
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
			return
		}
		sess, err := ln.Accept(acceptCtx, quic.SessionCallbacks{})
		if err != nil {
			_ = ln.Close()
			_ = pconn.Close()
			return
		}
		cancel()
		a.handleIncomingQUICSession(sess, ep.Route(), func() {
			_ = ln.Close()
			_ = pconn.Close()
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
		go a.handleIncomingQUICSession(sess, "LAN", nil)
	}
}

func (a *letsAssistApp) handleIncomingQUICSession(sess *quic.Session, route string, onDone func()) {
	a.mu.Lock()
	if a.incomingBusy || a.ctx.Err() != nil {
		a.mu.Unlock()
		_ = sess.Close()
		if onDone != nil {
			onDone()
		}
		return
	}
	a.incomingBusy = true
	a.incomingState = session.StateConnecting
	a.mainWin.SetStatusMessage(a.shellStatusText(time.Now()))
	cfgSnap := a.cfg
	monIdx := a.selectedMonitor
	pw := a.tempPassword
	a.mu.Unlock()
	diagnosticSession := a.diagLog.BeginSession()
	report := func(level audit.DiagnosticLevel, prefix, block string) {
		a.appendDiagnostic(diagnosticSession, level, prefix, block)
	}
	report(audit.DiagnosticInfo, "receiver", "Incoming connection started")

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

	sessionCtx, stopSession := context.WithCancel(a.ctx)
	stopTransportWatch := context.AfterFunc(sess.Context(), stopSession)
	var receiverClipboard session.ClipboardSync
	if desktop, ok := a.plat.(interface{ ReceiverClipboard() session.ClipboardSync }); ok {
		receiverClipboard = desktop.ReceiverClipboard()
	}
	indicator := a.plat.Indicator()
	hideIndicator := indicator.Hide
	cleanupOnce := sync.Once{}
	cleanup := func() {
		cleanupOnce.Do(func() {
			stopTransportWatch()
			stopSession()
			hideIndicator()
			if a.ctx.Err() == nil {
				fyne.Do(func() {
					if a.ctx.Err() == nil {
						a.closeFileBrowser()
					}
				})
			}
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
			if cfgSnap.WallpaperRestore {
				_ = a.plat.Wallpaper().Restore()
			}
			a.plat.DisplayModes().Restore()
			if a.fontSmoothing != nil {
				if err := a.fontSmoothing.Restore(); err != nil && a.ctx.Err() == nil {
					report(audit.DiagnosticWarning, "font smoothing", err.Error())
				}
			}
			if desktop, ok := a.plat.(interface{ EndDesktopSession() }); ok {
				desktop.EndDesktopSession()
			}
			a.mainWin.SetIncomingSessionActive(false)
			password := a.rotateTemporaryPassword()
			if onDone != nil {
				onDone()
			}
			// Drop the selected rendezvous attempt after the session, even
			// if the assistant detached its signaling connection at startup.
			a.restartRendezvousReceiver()
			if receiverClipboard != nil {
				a.clip.SetSyncClipboard(nil)
			}
			a.mu.Lock()
			a.incomingCtrl = nil
			a.incomingBusy = false
			a.incomingState = session.StateIdle
			a.mainWin.SetStatusMessage(a.shellStatusText(time.Now()))
			a.mu.Unlock()
			a.mainWin.SetCredentials(a.identity.DeviceID, password)
			diagnosticSession.Close()
		})
	}

	notifyBackendFallback := func(newProf protocol.VideoCodecProfile, cause error) {
		if cause != nil {
			report(audit.DiagnosticWarning, "encoder", fmt.Sprintf("fallback to %s: %v", protocol.CodecProfileName(newProf), cause))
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
		Role:               protocol.AuthRoleReceiver,
		LocalName:          a.localName,
		TemporaryPassword:  pw,
		Proxied:            proxy.CurrentConfig().RequiresRelay(),
		AutoGrantConsent:   true,
		HasVideo:           len(encProfiles) > 0,
		HevcEncode:         containsProfile(encProfiles, protocol.CodecProfileHEVCHardware),
		PreferH264:         preferH264ForLocalPlatform(),
		EncodeProfiles:     encProfiles,
		WallpaperSupported: a.plat.Wallpaper().Supported(),
		ScreenResSupported: a.plat.DisplayModes().Supported(),
		InputInjector:      injector,
		Throttle:           a.throttle,
		Observer: session.Observer{
			OnStateChanged: func(st session.State, detail string) {
				level := audit.DiagnosticInfo
				if st == session.StateFailed {
					level = audit.DiagnosticError
				}
				report(level, "receiver", fmt.Sprintf("%s: %s", st, detail))
				if st == session.StateIdle {
					cleanup()
					return
				}
				a.mu.Lock()
				a.incomingState = st
				a.mainWin.SetStatusMessage(a.shellStatusText(time.Now()))
				a.mu.Unlock()
				switch st {
				case session.StateReady:
					wantCursorMetadata := ctrl.PeerCapabilities()&protocol.CapRemoteCursorReceive != 0 &&
						ctrl.PeerCapabilities()&protocol.CapCursorImages != 0
					if desktop, ok := a.plat.(interface {
						PrepareDesktopSessionWithCursor(context.Context, fyne.Window, bool) error
					}); ok {
						if err := desktop.PrepareDesktopSessionWithCursor(sessionCtx, a.mainWin.Window(), wantCursorMetadata); err != nil {
							if sessionCtx.Err() == nil {
								report(audit.DiagnosticError, "capture", err.Error())
								_ = ctrl.Disconnect("Desktop sharing was not authorized or could not start")
							}
							return
						}
					} else if desktop, ok := a.plat.(interface {
						PrepareDesktopSession(context.Context, fyne.Window) error
					}); ok {
						if err := desktop.PrepareDesktopSession(sessionCtx, a.mainWin.Window()); err != nil {
							if sessionCtx.Err() == nil {
								report(audit.DiagnosticError, "capture", err.Error())
								_ = ctrl.Disconnect("Desktop sharing was not authorized or could not start")
							}
							return
						}
					}
					if sessionCtx.Err() != nil {
						return
					}
					a.clip.ClearCopiedPassword(false, time.Now())
					if receiverClipboard != nil {
						a.clip.SetSyncClipboard(receiverClipboard)
						a.clip.SetActive(true)
					}
					a.mu.Lock()
					rvz := a.rvzRecv
					a.mu.Unlock()
					if rvz != nil {
						rvz.MarkSessionUnderway(true)
					}
					a.mainWin.SetIncomingSessionActive(true)
					if err := indicator.Show(func() {
						go func() {
							if sessionCtx.Err() == nil {
								_ = ctrl.Disconnect("Disconnected by local user")
							}
						}()
					}); err != nil {
						report(audit.DiagnosticWarning, "indicator", err.Error())
					}
				case session.StateDisconnecting, session.StateFailed:
					hideIndicator()
				}
			},
			OnMessage: func(mt protocol.MessageType, detail string) {
				if mt == protocol.MsgControlRequest {
					if runtime.GOOS == "darwin" && a.plat != nil && a.plat.Permissions() != nil && !a.plat.Permissions().State().Accessibility {
						const reason = "Accessibility permission is required in macOS System Settings"
						report(audit.DiagnosticWarning, "input", reason)
						_ = ctrl.DenyControl(reason)
						return
					}
					if guard, ok := injector.(interface{ CanGrantRemoteControl() (bool, string) }); ok {
						if allowed, reason := guard.CanGrantRemoteControl(); !allowed {
							report(audit.DiagnosticWarning, "input", reason)
							_ = ctrl.DenyControl(reason)
							return
						}
					}
					_ = ctrl.GrantControl()
				}
			},
			OnClipboardText: func(txt string) {
				_ = a.clip.ApplyRemote(sessionCtx.Err() == nil && ctrl.State() == session.StateReady, txt)
			},
			OnVideoReceiveReady: func() {
				if sessionCtx.Err() != nil {
					return
				}
				pipeMu.Lock()
				alreadyStarted := pipe != nil
				pipeMu.Unlock()
				if alreadyStarted {
					return
				}
				capDev, cerr := a.plat.NewCapturer()
				if cerr != nil {
					report(audit.DiagnosticError, "capture", cerr.Error())
					_ = ctrl.Disconnect("Screen video startup failed")
					return
				}
				if displays, err := capDev.Monitors(); err == nil {
					a.mainWin.SetMonitors(displays)
					monIdx = media.RememberedMonitor(displays, cfgSnap.DisplaySelection)
					if ms, ok := injector.(interface{ SelectMonitor(int) }); ok {
						ms.SelectMonitor(monIdx)
					}
				}
				selectErr := capDev.SelectMonitor(monIdx)
				if modes, ok := a.plat.DisplayModes().(interface{ SelectMonitor(int) error }); ok && selectErr == nil {
					selectErr = modes.SelectMonitor(monIdx)
				}
				if selectErr != nil {
					_ = capDev.Close()
					report(audit.DiagnosticWarning, "capture", selectErr.Error())
					_ = ctrl.Disconnect("Screen video startup failed")
					return
				}
				if layoutProv, ok := a.plat.DisplayModes().(interface{ DesktopLayout() (uint32, uint32) }); ok &&
					ctrl.PeerCapabilities()&protocol.CapScreenResolution != 0 {
					if lh, linset := layoutProv.DesktopLayout(); lh > 0 {
						if lw, err := protocol.EncodeResolutionMessage(protocol.ResolutionMessage{
							Kind: protocol.ResMsgLayout, Sequence: 1, Height: lh, TopInset: linset,
						}); err == nil {
							ctrl.SendScreenResolutionMessage(lw)
						}
					}
				}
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
				if a.fontSmoothing != nil && cfgSnap.GrayscaleFontSmoothing {
					if err := a.fontSmoothing.Apply(sessionCtx); err != nil && sessionCtx.Err() == nil {
						report(audit.DiagnosticWarning, "font smoothing", err.Error())
					}
				}
				if oerr := sess.OpenVideoSend(sessionCtx); oerr != nil {
					_ = fbEnc.Close()
					_ = capDev.Close()
					_ = ctrl.Disconnect("Screen video startup failed")
					return
				}
				preset := media.QualityHigh
				newPipe := media.NewSenderPipeline(capDev, fbEnc, wireCodec, preset, initW, initH, media.SenderPipelineHooks{
					SendVideo:                  sess.SendVideo,
					PendingVideoBytes:          sess.PendingVideoBytes,
					VideoQueueProgress:         sess.VideoQueueProgress(),
					SendCursor:                 ctrl.SendRemoteCursorState,
					SendActivity:               ctrl.SendVideoSenderActivity,
					EmbeddedCursor:             ctrl.PeerCapabilities()&protocol.CapRemoteCursorReceive == 0,
					ConstrainedRelay:           strings.HasPrefix(route, "derp"),
					LiveEncoderOutput:          runtime.GOOS == "darwin" && route == "LAN",
					KeepEncoderOnBitrateChange: runtime.GOOS == "windows" && route == "LAN",
					ResizeInEncoder:            runtime.GOOS == "linux" || runtime.GOOS == "windows",
					UsePascalResolutionLimits:  true,
					CPUPercentTenths:           newProcessCPUSampler(),
					TransportSample: func() media.SenderTransportSample {
						stats := sess.VideoStats()
						return media.SenderTransportSample{
							SubmittedBytes: stats.SubmittedBytes, CompletedBytes: stats.CompletedBytes,
							CanceledSends: stats.CanceledSends, PendingBytes: stats.PendingBytes,
						}
					},
					OnError: func(err error) {
						report(audit.DiagnosticError, "capture", err.Error())
						_ = ctrl.Disconnect("Screen video failed")
					},
				})
				pipeMu.Lock()
				if sessionCtx.Err() != nil {
					pipeMu.Unlock()
					_ = newPipe.Close()
					return
				}
				pipe = newPipe
				captureW = initW
				captureH = initH
				pipeMu.Unlock()
				newPipe.Start(sessionCtx)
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
				if err := activePipe.SwitchEncoder(enc, wireCodec); err != nil {
					report(audit.DiagnosticWarning, "codec", fmt.Sprintf("codec switch to %v failed: %v", prof, err))
					if errTxt, e := protocol.EncodeCodecCommand(protocol.CodecCmdError, rev, prof); e == nil {
						ctrl.SendVideoCodecMessage(errTxt)
					}
					return
				}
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
				rm, err := protocol.DecodeResolutionMessage(msg)
				if err != nil {
					return
				}
				var response string
				apply := func() error {
					var err error
					response, err = a.plat.DisplayModes().ApplyWire(msg)
					return err
				}
				if rm.Kind == protocol.ResMsgSet && (runtime.GOOS == "darwin" || runtime.GOOS == "windows" || runtime.GOOS == "linux") {
					pipeMu.Lock()
					activePipe := pipe
					pipeMu.Unlock()
					if activePipe == nil {
						err = errors.New("screen video is unavailable")
					} else {
						captureReady := false
						ctrl.WithInputPausedForDisplay(func() bool {
							captureReady, err = activePipe.ChangeDisplayMode(apply)
							return captureReady
						})
						if !captureReady {
							if err != nil {
								report(audit.DiagnosticError, "capture", err.Error())
							}
							_ = ctrl.Disconnect("Screen video restart failed")
							return
						}
					}
				} else {
					err = apply()
				}
				if err != nil || response == "" {
					if err != nil && runtime.GOOS == "linux" {
						report(audit.DiagnosticWarning, "display", err.Error())
					}
					response, _ = protocol.EncodeResolutionMessage(protocol.ResolutionMessage{
						Kind: protocol.ResMsgError, Sequence: rm.Sequence,
					})
				} else if rm.Kind == protocol.ResMsgSet {
					if applied, decErr := protocol.DecodeResolutionMessage(response); decErr == nil &&
						applied.Kind == protocol.ResMsgCatalog && applied.Selected > 0 && int(applied.Selected) <= len(applied.Modes) {
						mode := applied.Modes[applied.Selected-1]
						if mode.Width > 0 && mode.Height > 0 {
							pipeMu.Lock()
							captureW = int(mode.Width)
							captureH = int(mode.Height)
							pipeMu.Unlock()
						}
					}
				}
				if response != "" {
					ctrl.SendScreenResolutionMessage(response)
				}
				if err == nil && (rm.Kind == protocol.ResMsgList || rm.Kind == protocol.ResMsgSet) {
					if layoutProv, ok := a.plat.DisplayModes().(interface{ DesktopLayout() (uint32, uint32) }); ok {
						if lh, linset := layoutProv.DesktopLayout(); lh > 0 {
							seq := rm.Sequence
							if seq == 0 {
								seq = 1
							}
							if lw, lerr := protocol.EncodeResolutionMessage(protocol.ResolutionMessage{
								Kind: protocol.ResMsgLayout, Sequence: seq, Height: lh, TopInset: linset,
							}); lerr == nil {
								ctrl.SendScreenResolutionMessage(lw)
							}
						}
					}
				}
			},
			OnWallpaperMessage: func(msg string) {
				switch msg {
				case "hide":
					if err := a.plat.Wallpaper().Hide(); err == nil {
						ctrl.SendWallpaperMessage("hidden")
					} else {
						report(audit.DiagnosticWarning, "wallpaper", err.Error())
						ctrl.SendWallpaperMessage("error")
					}
				case "show":
					if err := a.plat.Wallpaper().Restore(); err == nil {
						ctrl.SendWallpaperMessage("visible")
					} else {
						report(audit.DiagnosticWarning, "wallpaper", err.Error())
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
		report(audit.DiagnosticError, "receiver", err.Error())
		diagnosticSession.Close()
		stopTransportWatch()
		stopSession()
		_ = sess.Close()
		if cl, ok := injector.(io.Closer); ok {
			_ = cl.Close()
		}
		if onDone != nil {
			onDone()
		}
		a.mu.Lock()
		a.incomingBusy = false
		a.incomingState = session.StateIdle
		a.mainWin.SetStatusMessage(a.shellStatusText(time.Now()))
		a.mu.Unlock()
		return
	}

	fm = session.NewFileTransferManager(ctrl, session.FileTransferObserver{
		OnOpenBrowserRequested: func() {
			fyne.Do(func() {
				if sessionCtx.Err() != nil || ctrl.State() != session.StateReady {
					return
				}
				if a.fileWin == nil {
					a.fileWin = dialogs.NewFileTransferWindow(sessionCtx, a.fyneApp, fm, a.localName, ctrl.PeerName())
				}
				a.fileWin.Show()
			})
		},
		OnProgress: func(p session.TransferProgress) {
			fyne.Do(func() {
				if sessionCtx.Err() == nil && a.fileWin != nil && ctrl.State() == session.StateReady {
					a.fileWin.OnProgress(p)
				}
			})
		},
	})

	a.mu.Lock()
	a.incomingCtrl = ctrl
	a.mu.Unlock()

	if err := ctrl.Start(); err != nil {
		report(audit.DiagnosticError, "quic", err.Error())
		_ = sess.Close()
		ctrl.OnTransportClosed(err)
		return
	}
	sess.BindCallbacks(quic.SessionCallbacks{
		OnControlData: ctrl.OnControlData,
		OnFilePacket:  ctrl.OnFilePacket,
		OnClosed: func(cerr error) {
			ctrl.OnTransportClosed(cerr)
		},
	})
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
	mqttRelays := append([]string(nil), a.cfg.CustomMQTTRelays...)
	showHUD := a.cfg.QualityMonitorEnabled
	a.mu.Unlock()
	diagnosticSession := a.diagLog.BeginSession()
	a.appendDiagnostic(diagnosticSession, audit.DiagnosticInfo, "assistant", "Outgoing connection started")
	handedOff := false
	defer func() {
		if !handedOff {
			diagnosticSession.Close()
		}
	}()
	launch := func(sess *quic.Session, password string, pathSummary func() string, route string, onClose func()) {
		handedOff = true
		a.launchAssistantSession(sess, target, password, pathSummary, route, showHUD, diagnosticSession, onClose)
	}
	staticPath := func(label string) func() string {
		return func() string { return label }
	}
	connectionFailed := func(detail string) {
		a.appendDiagnostic(diagnosticSession, audit.DiagnosticError, "assistant", detail)
		a.setTransientStatus(i18n.Tf("Connection failed: %s", i18n.T(detail)), 6*time.Second)
	}
	defer func() {
		a.mu.Lock()
		a.dialing = false
		a.mu.Unlock()
		a.refreshShellNetworkStatus(time.Now())
	}()

	if err := config.SaveRecentTargets(a.store, recents); err != nil {
		a.appendDiagnostic(diagnosticSession, audit.DiagnosticWarning, "settings", err.Error())
	}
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
			connectionFailed(err.Error())
			return
		}
		dialCtx, dialCancel := context.WithTimeout(ctx, 10*time.Second)
		qSess, err := quic.Dial(dialCtx, udpAddr, quic.DialOptions{})
		dialCancel()
		if err != nil {
			cancel()
			connectionFailed(err.Error())
			return
		}
		cancel()
		route := ""
		if udpAddr.IP.IsPrivate() || udpAddr.IP.IsLoopback() || udpAddr.IP.IsLinkLocalUnicast() {
			route = "LAN"
		}
		launch(qSess, "", staticPath("Not used"), route, nil)
		return
	}

	// Case 2: 12-digit Device ID — try LAN LA-ID1 fast path first when unproxied!
	digits := rendezvous.DigitsOnly(target)
	a.mu.Lock()
	lanSvc := a.lanSvc
	a.mu.Unlock()
	if len(digits) == 12 && !proxy.CurrentConfig().RequiresRelay() && lanSvc != nil {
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
				launch(qSess, "", staticPath("Not used"), "LAN", nil)
				return
			}
		}
	}

	// Case 3: Public Rendezvous (Nostr WSS + MQTT-over-WSS fallback) -> OPAQUE Admission -> LAN offer or Tailcat!
	a.mainWin.SetStatusMessage(i18n.Tf("Connecting to %s...", target))
	dial, err := rendezvous.StartDial(ctx, rendezvous.DialConfig{
		TargetID:    digits,
		LocalName:   a.localName,
		PrivKey:     a.privKey,
		Relays:      relays,
		MQTTBrokers: resolveEffectiveMQTTBrokers(mqttRelays),
	})
	if err != nil {
		cancel()
		connectionFailed(err.Error())
		return
	}

	var suppliedPW string
	prompted := false
	for {
		snap := dial.Snapshot()
		if snap.State == rendezvous.DialFailed || snap.State == rendezvous.DialCancelled {
			dial.Close()
			cancel()
			connectionFailed(snap.Detail)
			return
		}
		if snap.State == rendezvous.DialAwaitingPassword && (!prompted || snap.Detail == "Invalid password format") {
			prompted = true
			a.mainWin.SetStatusMessage(i18n.T("Enter the One-time password shown on the remote machine"))
			pwRes := make(chan string, 1)
			dismissCh := make(chan func(), 1)
			fyne.Do(func() {
				dismiss := dialogs.ShowPasswordPrompt(
					a.mainWin.Window(),
					snap.PeerName,
					func(pw string) { pwRes <- pw },
					func() { pwRes <- "" },
				)
				dismissCh <- dismiss
			})
			var dismiss func()
			select {
			case dismiss = <-dismissCh:
			case <-ctx.Done():
				dial.Close()
				cancel()
				connectionFailed(i18n.T("Connection timed out"))
				return
			}
			var pw string
			select {
			case pw = <-pwRes:
			case <-ctx.Done():
				if dismiss != nil {
					dismiss()
				}
				dial.Close()
				cancel()
				connectionFailed(i18n.T("Connection timed out"))
				return
			}
			if pw == "" {
				dial.Close()
				cancel()
				a.appendDiagnostic(diagnosticSession, audit.DiagnosticInfo, "assistant", "Connection cancelled")
				return
			}
			suppliedPW = pw
			a.mainWin.SetStatusMessage(i18n.T("Verifying password..."))
			dial.SupplyPassword(pw)
		}
		if snap.State == rendezvous.DialGranted {
			break
		}
		select {
		case <-ctx.Done():
			dial.Close()
			cancel()
			connectionFailed(i18n.T("Connection timed out"))
			return
		case <-time.After(40 * time.Millisecond):
		}
	}

	// Request Tailcat immediately after DialGranted; keep any unproxied LAN address strictly as fallback
	// (matching LetsAssistInternetSession.pas).
	if proxy.CurrentConfig().RequiresRelay() {
		a.mainWin.SetStatusMessage(i18n.T("Preparing connection through proxy..."))
	} else {
		a.mainWin.SetStatusMessage(i18n.T("Connecting through the private network..."))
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
		launch(qSess, suppliedPW, staticPath("Not used"), dial.Snapshot().Route, nil)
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
				connectionFailed("Peer closed rendezvous transport negotiation")
				return
			}
			if strings.HasPrefix(offer, "address ") && !proxy.CurrentConfig().RequiresRelay() {
				parts := strings.Fields(offer)
				if len(parts) == 3 {
					ip := net.ParseIP(parts[1])
					if pNum, perr := strconv.Atoi(parts[2]); perr == nil && ip != nil && pNum > 0 && pNum <= 65535 {
						fallbackAddr = &net.UDPAddr{IP: ip, Port: pNum}
					}
				}
			} else if strings.HasPrefix(offer, "tailcat ") {
				tcAddr := strings.TrimSpace(strings.TrimPrefix(offer, "tailcat "))
				tcSetupCtx, tcSetupCancel := context.WithTimeout(ctx, 25*time.Second)
				tcEp, terr := tailcat.Dial(tcSetupCtx, tcAddr, nil)
				tcSetupCancel()
				if terr != nil {
					if tryFallbackAddr(fallbackAddr) {
						return
					}
					dial.Close()
					cancel()
					connectionFailed(terr.Error())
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
					connectionFailed(qerr.Error())
					return
				}
				dial.Close()
				cancel()
				if host := tcEp.DERPNodeHost(); host != "" {
					a.appendDiagnostic(diagnosticSession, audit.DiagnosticInfo, "transport",
						fmt.Sprintf("Tailcat bootstrap DERP relay: %s (initial path: %s)", host, tcEp.PathSummary()))
				} else {
					a.appendDiagnostic(diagnosticSession, audit.DiagnosticInfo, "transport",
						fmt.Sprintf("Tailcat connected (initial path: %s)", tcEp.PathSummary()))
				}
				launch(qSess, suppliedPW, tcEp.PathSummary, dial.Snapshot().Route, func() {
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
			connectionFailed("Timed out waiting for peer transport")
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
	pathSummary func() string,
	rendezvousRoute string,
	showHUD bool,
	diagnosticSession *audit.DiagnosticSession,
	onCloseExtra func(),
) {
	report := func(level audit.DiagnosticLevel, prefix, block string) {
		a.appendDiagnostic(diagnosticSession, level, prefix, block)
	}
	var (
		ctrl            *session.Controller
		fm              *session.FileTransferManager
		stateMu         sync.Mutex
		rWin            *viewer.RemoteSessionWindow
		asyncD          *media.AsyncVideoDecoder
		controlGranted  bool
		cleaned         bool
		readyOnce       sync.Once
		codecReqRev     atomic.Uint32
		dismissPassword func() // owned by the Fyne thread
	)

	// Keep the connection attempt active through the QUIC password exchange.
	startupDone := make(chan struct{})
	finishStartup := sync.OnceFunc(func() { close(startupDone) })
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
		defer finishStartup()
		defer diagnosticSession.Close()
		d := asyncD
		asyncD = nil
		rawDec := decBackend
		decBackend = nil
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
		} else if rawDec != nil {
			_ = rawDec.Close()
		}
		if f != nil {
			f.Close()
		}
		if a.ctx.Err() == nil {
			fyne.Do(func() {
				if dismissPassword != nil {
					dismissPassword()
					dismissPassword = nil
				}
				if closeWin && w != nil {
					w.Close()
				}
			})
		}
		_ = qSess.Close()
		if onCloseExtra != nil {
			onCloseExtra()
		}
	}

	currentViewer := func() *viewer.RemoteSessionWindow {
		stateMu.Lock()
		defer stateMu.Unlock()
		return rWin
	}

	var err error
	ctrl, err = session.NewController(session.NewQUICTransportAdapter(a.ctx, qSess), session.Config{
		Role:              protocol.AuthRoleAssistant,
		LocalName:         a.localName,
		TemporaryPassword: upfrontPassword,
		Proxied:           proxy.CurrentConfig().RequiresRelay(),
		HasVideo:          decBackend != nil,
		HevcDecode:        containsProfile(decProfiles, protocol.CodecProfileHEVCHardware),
		PreferH264:        preferH264ForLocalPlatform(),
		DecodeProfiles:    decProfiles,
		Observer: session.Observer{
			OnStateChanged: func(st session.State, detail string) {
				level := audit.DiagnosticInfo
				if st == session.StateFailed {
					level = audit.DiagnosticError
				}
				report(level, "assistant", fmt.Sprintf("%s: %s", st, detail))
				switch st {
				case session.StateAwaitingPassword:
					peerName := ctrl.PeerName()
					if peerName == "" {
						peerName = peerLabel
					}
					a.mainWin.SetStatusMessage(i18n.T("Enter the One-time password shown on the remote machine"))
					fyne.Do(func() {
						if ctrl.State() != session.StateAwaitingPassword {
							return
						}
						dismissPassword = dialogs.ShowPasswordPrompt(
							a.mainWin.Window(),
							peerName,
							func(pw string) {
								dismissPassword = nil
								a.mainWin.SetStatusMessage(i18n.T("Verifying password..."))
								go func() {
									if serr := ctrl.SupplyTemporaryPassword(pw); serr != nil {
										a.setTransientStatus(serr.Error(), 6*time.Second)
										_ = ctrl.Disconnect("Invalid password")
										cleanupSession(false)
									}
								}()
							},
							func() {
								dismissPassword = nil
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
								OnScreenResolution: ctrl.SendScreenResolutionMessage,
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
								OnToggleMonitor: func(enabled bool) error {
									if err := config.SaveQualityMonitorEnabled(a.store, enabled); err != nil {
										return err
									}
									a.mu.Lock()
									a.cfg.QualityMonitorEnabled = enabled
									a.mu.Unlock()
									return nil
								},
								OnOpenFiles: func() {
									go func() {
										ctx, cancel := context.WithTimeout(qSess.Context(), 5*time.Second)
										defer cancel()
										if err := fm.RequestOpenBrowser(ctx); err != nil && ctrl.State() == session.StateReady {
											report(audit.DiagnosticWarning, "file", err.Error())
											fyne.Do(func() {
												if ctrl.State() == session.StateReady {
													newWin.ShowFileTransferError(err)
												}
											})
										}
									}()
								},
								OnDisconnect: func() {
									go func() {
										_ = ctrl.Disconnect("Viewer closed")
										cleanupSession(false)
									}()
								},
							})
							newWin.SetToolbarCapabilities(ctrl.LocalCapabilities()&ctrl.PeerCapabilities(),
								ctrl.AvailableCodecProfiles(), ctrl.ActiveCodecProfile())
							// Stage 2 zero-copy GPU presenter hook with automatic Stage 1 fallback:
							newWin.WrapPresenter(func(fb media.VideoPresenter) media.VideoPresenter {
								return a.plat.TryWrapZeroCopyPresenter(fb)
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
							workArea := viewer.WorkArea(a.mainWin.Window())
							if decBackend != nil && ctrl.PeerCapabilities()&protocol.CapScreenCapture != 0 {
								newWin.WaitForVideo(workArea)
							} else {
								newWin.ShowWithoutVideo(workArea)
							}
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

						if decBackend != nil {
							qSess.AllowVideoReceive(true)
							_ = ctrl.AnnounceVideoReceiveReady()
						}
						_ = ctrl.RequestControl()
						go a.viewerTelemetryLoop(ctrl, activeAsyncD, activeWin, pathSummary, rendezvousRoute, diagnosticSession)
						finishStartup()
					})
				case session.StateFailed, session.StateIdle:
					if st == session.StateFailed && detail != "" {
						a.setTransientStatus(detail, 6*time.Second)
					} else if reason := ctrl.PeerDisconnectReason(); reason != "" {
						a.setTransientStatus(i18n.T(reason), 6*time.Second)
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
						report(audit.DiagnosticWarning, "input", detail)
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
					if w := currentViewer(); w != nil {
						w.SetCodecProfile(prof)
					}
					report(audit.DiagnosticInfo, "codec", fmt.Sprintf("active codec profile: %s", protocol.CodecProfileName(prof)))
				case protocol.CodecCmdError:
					report(audit.DiagnosticWarning, "codec", fmt.Sprintf("peer rejected codec profile: %s", protocol.CodecProfileName(prof)))
				}
			},
			OnVideoQualityMessage: func(msg string) {
				report(audit.DiagnosticDebug, "quality", msg)
				if preset, ok := media.ParseQualityPreset(strings.TrimPrefix(msg, "ok:")); ok {
					if w := currentViewer(); w != nil {
						w.SetVideoQuality(preset)
					}
				}
			},
			OnScreenResolutionMessage: func(msg string) {
				report(audit.DiagnosticInfo, "display", msg)
				if resolution, err := protocol.DecodeResolutionMessage(msg); err == nil {
					if w := currentViewer(); w != nil {
						w.HandleScreenResolution(resolution)
					}
				}
			},
			OnWallpaperMessage: func(msg string) {
				report(audit.DiagnosticInfo, "wallpaper", msg)
				if msg == "hidden" || msg == "visible" {
					if w := currentViewer(); w != nil {
						w.SetWallpaperHidden(msg == "hidden")
					}
				}
			},
			OnClipboardText: func(txt string) {
				_ = a.clip.ApplyRemote(true, txt)
			},
			OnFilePacket: func(pkt string) {
				if fm != nil {
					fm.HandlePacket(pkt)
				}
			},
		},
	})
	if err != nil {
		report(audit.DiagnosticError, "assistant", err.Error())
		a.setTransientStatus(i18n.Tf("Connection failed: %s", i18n.T(err.Error())), 6*time.Second)
		cleanupSession(false)
		return
	}

	fm = session.NewFileTransferManager(ctrl, session.FileTransferObserver{})
	a.mu.Lock()
	a.activeAssistantCtrl = ctrl
	a.mu.Unlock()

	if err := ctrl.Start(); err != nil {
		report(audit.DiagnosticError, "assistant", err.Error())
		a.setTransientStatus(i18n.Tf("Connection failed: %s", i18n.T(err.Error())), 6*time.Second)
		ctrl.OnTransportClosed(err)
		cleanupSession(false)
		return
	}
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
		OnVideoClosed: func() {
			report(audit.DiagnosticWarning, "video", "remote video stream closed")
			if ctrl.State() == session.StateReady {
				_ = ctrl.RequestVideoKeyFrame()
			}
		},
		OnFilePacket: ctrl.OnFilePacket,
		OnClosed: func(cerr error) {
			ctrl.OnTransportClosed(cerr)
		},
	})
	select {
	case <-startupDone:
	case <-a.ctx.Done():
	}
}

func (a *letsAssistApp) viewerTelemetryLoop(
	ctrl *session.Controller,
	asyncD *media.AsyncVideoDecoder,
	rWin *viewer.RemoteSessionWindow,
	pathSummary func() string,
	rendezvousRoute string,
	diagnosticSession *audit.DiagnosticSession,
) {
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()
	var ticks int
	var lastTransport string
	sampleCPU := newProcessCPUSampler()

	routeLabel := "--"
	switch {
	case rendezvousRoute == "LAN":
		routeLabel = "LAN"
	case strings.Contains(rendezvousRoute, "Nostr"):
		routeLabel = "Nostr"
	case strings.Contains(rendezvousRoute, "MQTT"):
		routeLabel = "MQTT"
	}
	proxyLabel := func(caps protocol.Capabilities) string {
		if caps&protocol.CapProxyStatus == 0 {
			return "--"
		}
		if caps&protocol.CapProxyEnabled != 0 {
			return "YES"
		}
		return "NO"
	}
	assistedProxy := proxyLabel(ctrl.PeerCapabilities())
	technicianProxy := proxyLabel(ctrl.LocalCapabilities())

	for now := range ticker.C {
		if ctrl.State() != session.StateReady {
			return
		}
		ticks++
		if ticks%5 == 0 {
			ctrl.Tick(now)
		}
		if asyncD == nil {
			continue
		}
		_ = ctrl.SendVideoReceiverFeedback(asyncD.SnapshotFeedback(sampleCPU()))
		bytes, frames, decoder := asyncD.MonitorStats()
		transport := "Not used"
		if pathSummary != nil {
			transport = pathSummary()
		}
		if transport != lastTransport {
			if lastTransport != "" {
				a.appendDiagnostic(diagnosticSession, audit.DiagnosticInfo, "transport", "Transport path changed to "+transport)
			}
			lastTransport = transport
		}
		rWin.UpdateSessionMonitor(viewer.SessionMonitorSample{
			At: now, VideoBytes: bytes, FramesPresented: frames,
			Encoder: protocol.CodecMonitorName(ctrl.NegotiatedVideoCodec(), ctrl.ActiveCodecProfile()),
			Decoder: decoder, Transport: transport, Rendezvous: routeLabel,
			ProxyAssisted: assistedProxy, ProxyTechnician: technicianProxy,
		})
	}
}

func newProcessCPUSampler() func() uint16 {
	lastCPU, lastSample := processCPUTime(), time.Now()
	return func() uint16 {
		cpu, sampledAt := processCPUTime(), time.Now()
		var cpuTenths uint16
		if elapsed := sampledAt.Sub(lastSample); elapsed > 0 && cpu >= lastCPU && lastCPU > 0 {
			load := 1000 * float64(cpu-lastCPU) / (float64(elapsed) * float64(runtime.NumCPU()))
			cpuTenths = uint16(min(1000, load))
		}
		lastCPU, lastSample = cpu, sampledAt
		return cpuTenths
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
