package settings

import (
	"errors"
	"image/color"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/layout"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/internal/config"
	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	uitheme "github.com/LetsAssistProject/letsassist/internal/ui/theme"
	"github.com/LetsAssistProject/letsassist/internal/ui/widgets"
	"github.com/LetsAssistProject/letsassist/pkg/proxy"
)

// PermissionsState describes macOS TCC permissions status shown in the Permissions page.
type PermissionsState struct {
	ScreenRecording       bool
	Accessibility         bool
	FullDiskAccess        bool
	LegacyScreenTitle     bool
	UseDeviceControlTitle bool
}

// AccessibilityPermissionTitle returns "Device Control and Data Access" on macOS 27+
// and "Accessibility" on earlier macOS versions, matching MacPermissionsPanel.pas.
func AccessibilityPermissionTitle(st PermissionsState) string {
	if st.UseDeviceControlTitle {
		return i18n.T("Device Control and Data Access")
	}
	return i18n.T("Accessibility")
}

// Callbacks connects SettingsPanel actions to live app services.
type Callbacks struct {
	ScreenChosenByPortal   bool
	OnSave                 func(updated config.AppSettings) error
	OnSaveProxy            func(updated config.AppSettings) error
	OnSaveRelays           func(updated config.AppSettings) error
	OnBack                 func()
	OnSelectCaptureMonitor func(index int)
	GetMonitors            func() []media.MonitorInfo
	GetSelectedMonitor     func() int
	OnOpenDiagnostics      func()
	OnSaveError            func(error)
	OnOpenLogFolder        func()
	OnRelaunchApp          func()
	GetOverlayStatus       func() string
	GetPermissions         func() PermissionsState
	OpenPermissionPane     func(kind string) // "screen", "accessibility", "fulldisk"
}

type permRowUI struct {
	led    *widgets.StatusLED
	status *widgets.CompactText
}

// Panel renders the LetsAssist Settings screen matching the original two-pane layout:
// left owner-drawn SidebarMenu + 1dp vertical rule + right page content (General, Network,
// Proxy with sticky Save footer, Relays [Nostr + MQTT], Diagnostics, and Permissions on macOS).
type Panel struct {
	saved config.AppSettings
	root  fyne.CanvasObject
	cfg   config.AppSettings
	cb    Callbacks

	sidebar      *widgets.SidebarMenu
	pageHolder   *fyne.Container
	pages        []fyne.CanvasObject
	permPageID   int
	refreshProxy func()

	permMu    sync.Mutex
	permStop  chan struct{}
	screenRow *permRowUI
	accessRow *permRowUI
	diskRow   *permRowUI
	prevPerms PermissionsState
	hasPrev   bool
}

func NewPanel(initial config.AppSettings, cb Callbacks) *Panel {
	p := &Panel{
		cfg:        initial,
		saved:      initial,
		cb:         cb,
		permPageID: -1,
	}
	p.buildUI()
	return p
}

func (p *Panel) Root() fyne.CanvasObject { return p.root }

func (p *Panel) SelectedPageIndex() int {
	if p.sidebar == nil {
		return 0
	}
	return p.sidebar.Selected()
}

func (p *Panel) SelectPageIndex(idx int) {
	if p.sidebar != nil {
		p.sidebar.Select(idx)
	}
}

// SelectPermissionsTab focuses the macOS Permissions page when present.
func (p *Panel) SelectPermissionsTab() {
	if p.sidebar != nil && p.permPageID >= 0 {
		p.sidebar.Select(p.permPageID)
	}
}

// Close stops any background permission polling associated with this Settings panel.
func (p *Panel) Close() {
	p.permMu.Lock()
	if p.permStop != nil {
		close(p.permStop)
		p.permStop = nil
	}
	p.permMu.Unlock()
}

func (p *Panel) saveImmediate() bool {
	if p.cb.OnSave != nil {
		if err := p.cb.OnSave(p.cfg); err != nil {
			p.cfg = p.saved
			if p.cb.OnSaveError != nil {
				p.cb.OnSaveError(err)
			}
			if p.pageHolder != nil {
				idx := p.SelectedPageIndex()
				if idx == 0 {
					p.pages[idx] = p.buildGeneralPage()
				} else if idx == 4 {
					p.pages[idx] = p.buildDiagnosticsPage()
				}
				p.pageHolder.Objects = []fyne.CanvasObject{p.pages[idx]}
				p.pageHolder.Refresh()
			}
			return false
		}
	}
	p.saved = p.cfg
	return true
}

func (p *Panel) buildUI() {
	menuLabels := []string{
		i18n.T("General"),
		i18n.T("Network"),
		i18n.T("Proxy"),
		i18n.T("Relays"),
		i18n.T("Diagnostics"),
	}
	p.pages = []fyne.CanvasObject{
		p.buildGeneralPage(),
		p.buildNetworkPage(),
		p.buildProxyPage(),
		p.buildRelaysPage(),
		p.buildDiagnosticsPage(),
	}
	if runtime.GOOS == "darwin" {
		p.permPageID = len(p.pages)
		menuLabels = append(menuLabels, i18n.T("Permissions"))
		p.pages = append(p.pages, p.buildPermissionsPage())
		p.startPermissionsPoll()
	}

	p.pageHolder = container.NewStack(p.pages[0])
	p.sidebar = widgets.NewSidebarMenu(menuLabels, 0, func(idx int) {
		if idx >= 0 && idx < len(p.pages) {
			if idx == 2 && p.refreshProxy != nil {
				p.refreshProxy()
			}
			if idx == 1 {
				p.pages[1] = p.buildNetworkPage()
			}
			p.pageHolder.Objects = []fyne.CanvasObject{p.pages[idx]}
			p.pageHolder.Refresh()
		}
	})

	// 1dp vertical divider inset 14dp from top & bottom
	vRule := widgets.NewThemedBox("divider", fyne.NewSize(1, 10), nil)
	dividerCol := container.NewBorder(
		fixedSpacer(1, 14),
		fixedSpacer(1, 14),
		nil, nil,
		vRule,
	)

	leftRail := container.NewHBox(p.sidebar, dividerCol)
	content := container.NewBorder(nil, nil, leftRail, nil, p.pageHolder)
	p.root = widgets.NewThemedBox("surface", fyne.NewSize(100, 100), content)
}

func fixedSpacer(w, h float32) fyne.CanvasObject {
	return container.NewGridWrap(fyne.NewSize(w, h), layout.NewSpacer())
}

func wrapPageScroll(introText string, cards ...fyne.CanvasObject) *container.Scroll {
	var rows []fyne.CanvasObject
	rows = append(rows, fixedSpacer(1, 10))
	if introText != "" {
		intro := bodyText(introText)
		rows = append(rows, container.NewBorder(nil, nil, fixedSpacer(4, 1), fixedSpacer(10, 1), intro))
		rows = append(rows, fixedSpacer(1, 4))
	}
	for i, c := range cards {
		if i > 0 {
			rows = append(rows, fixedSpacer(1, 6))
		}
		rows = append(rows, c)
	}
	rows = append(rows, fixedSpacer(1, 12))

	padded := container.NewBorder(
		nil, nil,
		fixedSpacer(18, 1),
		fixedSpacer(18, 1),
		container.NewVBox(rows...),
	)
	return container.NewVScroll(padded)
}

func formatMonitorOption(idx int, m media.MonitorInfo) string {
	suffix := ""
	if m.Primary {
		suffix = i18n.T(" (primary)")
	}
	if m.Width > 0 && m.Height > 0 {
		return i18n.Tf("Monitor %d - %dx%d%s", idx+1, m.Width, m.Height, suffix)
	}
	if m.Name != "" {
		return m.Name + suffix
	}
	return i18n.Tf("Monitor %d%s", idx+1, suffix)
}

func (p *Panel) buildGeneralPage() fyne.CanvasObject {
	var pageScroll inputPageScroll
	// 1. Screen sharing card
	var mons []media.MonitorInfo
	if p.cb.GetMonitors != nil {
		mons = p.cb.GetMonitors()
	}
	var monOpts []string
	idxByOpt := make(map[string]int)
	selMonOpt := ""
	curMonIdx := 0
	if p.cb.GetSelectedMonitor != nil {
		curMonIdx = p.cb.GetSelectedMonitor()
	}
	if len(mons) > 0 {
		for i, m := range mons {
			opt := formatMonitorOption(i, m)
			monOpts = append(monOpts, opt)
			idxByOpt[opt] = m.Index
			if m.Index == curMonIdx || (selMonOpt == "" && m.Primary) {
				selMonOpt = opt
			}
		}
		if selMonOpt == "" {
			selMonOpt = monOpts[0]
		}
	} else {
		fallback := "—"
		monOpts = []string{fallback}
		selMonOpt = fallback
		idxByOpt[fallback] = 0
	}

	monSel := widgets.NewPopupSelect(monOpts, selMonOpt, 220, func(sel string) {
		if idx, ok := idxByOpt[sel]; ok && p.cb.OnSelectCaptureMonitor != nil {
			for _, m := range mons {
				if m.Index == idx {
					p.cfg.DisplaySelection = m.Preference()
					if !p.saveImmediate() {
						return
					}
					break
				}
			}
			p.cb.OnSelectCaptureMonitor(idx)
		}
	})

	if len(mons) == 0 {
		monSel.Disable()
	}
	displayItems := []fyne.CanvasObject{
		sectionTitle(i18n.T("Screen sharing")),
		fixedSpacer(1, 2),
		fieldCaption(i18n.T("Screen to share")),
		monSel,
	}
	if p.cb.ScreenChosenByPortal {
		displayItems[len(displayItems)-1] = bodyText(i18n.T("Choose the screen in the desktop sharing prompt."))
	}
	if runtime.GOOS == "windows" {
		fontChk := widgets.NewLabeledCheck(
			i18n.T("Use grayscale font smoothing during screen sharing"),
			p.cfg.GrayscaleFontSmoothing,
			func(v bool) {
				p.cfg.GrayscaleFontSmoothing = v
				p.saveImmediate()
			},
		)
		fontNote := bodyText(i18n.T(
			"Temporarily reduces colored text edges when sharing this Windows desktop. Restores your original setting when sharing ends. Some apps may need to be reopened. Choose before starting a session. Saved automatically.",
		))
		displayItems = append(displayItems, fixedSpacer(1, 6), fontChk, fontNote)
	}
	displayCard := widgets.NewSectionCard(container.NewVBox(displayItems...))

	// 2. Theme card (System / Light / Dark)
	themeLabels := []string{
		i18n.T("System"),
		i18n.T("Light"),
		i18n.T("Dark"),
	}
	themeByLabel := map[string]config.ThemeMode{
		themeLabels[0]: config.ThemeSystem,
		themeLabels[1]: config.ThemeLight,
		themeLabels[2]: config.ThemeDark,
	}
	selectedThemeLabel := themeLabels[2]
	switch p.cfg.Theme {
	case config.ThemeSystem:
		selectedThemeLabel = themeLabels[0]
	case config.ThemeLight:
		selectedThemeLabel = themeLabels[1]
	default:
		selectedThemeLabel = themeLabels[2]
	}
	updatingTheme := true
	themeSel := widgets.NewPopupSelect(themeLabels, selectedThemeLabel, 115, func(sel string) {
		if updatingTheme {
			return
		}
		if mode, ok := themeByLabel[sel]; ok {
			p.cfg.Theme = mode
		} else {
			p.cfg.Theme = config.ThemeDark
		}
		p.saveImmediate()
		if p.root != nil {
			p.root.Refresh()
		}
	})
	updatingTheme = false
	themeCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Theme")),
		container.NewHBox(themeSel),
	))

	// 3. Interface language card
	langLabels := make([]string, len(i18n.SupportedLanguages))
	codeByLabel := make(map[string]string, len(i18n.SupportedLanguages))
	curCode := strings.ToLower(strings.TrimSpace(p.cfg.Language))
	if curCode == "" {
		curCode = "system"
	}
	selectedLangLabel := ""
	for i, opt := range i18n.SupportedLanguages {
		lbl := opt.Label
		if opt.Code == "system" {
			lbl = themeLabels[0]
		}
		langLabels[i] = lbl
		codeByLabel[lbl] = opt.Code
		if opt.Code == curCode {
			selectedLangLabel = lbl
		}
	}
	if selectedLangLabel == "" {
		selectedLangLabel = langLabels[0]
	}

	updatingLang := true
	langSel := widgets.NewPopupSelect(langLabels, selectedLangLabel, 115, func(sel string) {
		if updatingLang {
			return
		}
		code := codeByLabel[sel]
		if code == "system" {
			p.cfg.Language = ""
		} else {
			p.cfg.Language = code
		}
		if !p.saveImmediate() {
			return
		}
		i18n.SetLanguage(code)
	})
	updatingLang = false

	langCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Interface language")),
		container.NewHBox(langSel),
	))

	// 4. Connection card (UDP listening port + Save port)
	connDesc := bodyText(i18n.T(
		"Local ID connections use LAN discovery first. Otherwise, rendezvous uses Nostr with MQTT as a backup. Proxy connections use public rendezvous.",
	))

	portEntry := widget.NewEntry()
	portEntry.SetText(strconv.Itoa(int(p.cfg.ListeningPort)))

	portStatus := bodyText(i18n.T("Changes take effect the next time you start LetsAssist."))
	var connCard *widgets.SectionCard
	setPortStatus := func(msg string) {
		portStatus.SetText(msg)
		if connCard != nil {
			connCard.Refresh()
		}
		if pageScroll.page != nil {
			pageScroll.page.Refresh()
		}
	}

	savePortBtn := widgets.NewActionButton(i18n.T("Save port"), 140, 34, func() {
		v, err := strconv.Atoi(strings.TrimSpace(portEntry.Text))
		if err != nil || v < 1 || v > 65535 {
			setPortStatus(i18n.T("Enter a port from 1 to 65535."))
			return
		}
		candidate := p.cfg
		candidate.ListeningPort = uint16(v)
		if p.cb.OnSave != nil {
			if err := p.cb.OnSave(candidate); err != nil {
				setPortStatus(i18n.Tf("Could not save the port: %s", err.Error()))
				return
			}
		}
		p.cfg = candidate
		p.saved = candidate
		setPortStatus(i18n.T("Port saved. Restart LetsAssist to use it."))
	})

	connCard = widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Connection")),
		connDesc,
		fixedSpacer(1, 4),
		fieldCaption(i18n.T("Listening port (UDP)")),
		container.NewHBox(container.NewGridWrap(fyne.NewSize(140, 32), pageScroll.wrap(portEntry))),
		fixedSpacer(1, 2),
		container.NewHBox(savePortBtn),
		portStatus,
	))

	cards := []fyne.CanvasObject{displayCard, themeCard, langCard, connCard}

	// 5. Administrator privileges card (Windows only)
	if runtime.GOOS == "windows" {
		elevChk := widgets.NewLabeledCheck(
			i18n.T("Always open LetsAssist with administrator privileges"),
			p.cfg.AlwaysElevateWindows,
			func(v bool) {
				p.cfg.AlwaysElevateWindows = v
				p.saveImmediate()
			},
		)
		elevNote := bodyText(i18n.T(
			"Applies the next time you open LetsAssist. Windows will ask for permission, and the yellow banner will disappear after restarting as administrator.",
		))
		cards = append(cards, widgets.NewSectionCard(container.NewVBox(
			sectionTitle(i18n.T("Administrator privileges")),
			elevChk,
			elevNote,
		)))
	}

	return pageScroll.wrapPage(i18n.T("Choose what to share and how this computer handles connections."), cards...)
}

func (p *Panel) buildNetworkPage() fyne.CanvasObject {
	transportSel := widgets.NewPopupSelect([]string{"Tailcat"}, "Tailcat", 125, nil)

	introText := i18n.T(
		"Tailcat is an open-source library from Tailscale that connects two computers over the internet through an encrypted WireGuard® tunnel. " +
			"It tries a direct peer-to-peer connection first and automatically falls back to an encrypted DERP relay when routers or firewalls prevent a direct route. " +
			"You do not need a Tailscale account, administrator privileges, port forwarding, or an IP address.",
	)
	if proxy.CurrentConfig().RequiresRelay() {
		introText += "\n\n" + i18n.T("Tailcat uses a DERP relay through the configured proxy. A refused proxy connection ends the attempt.")
	}
	introLbl := bodyText(introText)

	routeText := i18n.T("Tailcat Direct P2P / Peer-Relay / DERP (UDP 45820 + HTTPS 443)")
	if p.cb.GetOverlayStatus != nil {
		if s := p.cb.GetOverlayStatus(); s != "" {
			routeText = s
		}
	}
	routeLbl := bodyText(routeText)

	transportCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Internet transport")),
		container.NewHBox(transportSel),
		fixedSpacer(1, 2),
		introLbl,
	))

	statusCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Status")),
		routeLbl,
	))

	return wrapPageScroll("", transportCard, statusCard)
}

func (p *Panel) buildProxyPage() fyne.CanvasObject {
	var pageScroll inputPageScroll
	// Connection mode radios matching screenshot #3: Direct connection / Use system proxy / Manual proxy
	modeLabels := []string{
		i18n.T("Direct connection"),
		i18n.T("Use system proxy"),
		i18n.T("Manual proxy"),
	}
	selModeIdx := 0
	switch p.cfg.Proxy.Mode {
	case config.ProxyModeSystem, config.ProxyModePAC:
		selModeIdx = 1
	case config.ProxyModeManual:
		selModeIdx = 2
	default:
		selModeIdx = 0
	}

	draft := p.cfg.Proxy
	// Preserve manual draft fields when switching temporarily to Direct/System
	manualHost := draft.Host
	manualPort := draft.Port
	manualUser := draft.Username
	manualType := formatProxyTypeLabel(draft.Type)
	manualVerify := draft.VerifyCertificate != "0" && !strings.EqualFold(draft.VerifyCertificate, "false")

	typeSel := widgets.NewPopupSelect([]string{"Http", "Https", "Socks5"}, manualType, 96, nil)

	hostEntry := widget.NewEntry()
	hostEntry.SetPlaceHolder(i18n.T("proxy.example.com or 192.168.1.10"))

	portEntry := widget.NewEntry()
	portEntry.SetPlaceHolder(defaultPortPlaceholder(manualType))

	userEntry := widget.NewEntry()
	passEntry := widget.NewPasswordEntry()

	verifyChk := widgets.NewLabeledCheck(
		i18n.T("Verify proxy TLS certificate"),
		selModeIdx == 2 && manualType == "Https" && manualVerify,
		func(v bool) {
			manualVerify = v
			if v {
				draft.VerifyCertificate = "1"
			} else {
				draft.VerifyCertificate = "0"
			}
		},
	)
	syncVerifyCheck := func(modeIdx int) {
		httpsManual := modeIdx == 2 && manualType == "Https"
		verifyChk.SetDisabled(!httpsManual)
		verifyChk.SetChecked(httpsManual && manualVerify)
	}

	var detectGeneration int
	var detectionPending bool
	var detected string
	proxyStatus := bodyText("")
	var statusBox *fyne.Container
	setProxyStatus := func(msg string) {
		proxyStatus.SetText(msg)
		if statusBox != nil {
			statusBox.Refresh()
		}
	}
	updatingFields := false
	refreshModeUI := func(modeIdx int) {
		updatingFields = true
		defer func() { updatingFields = false }()

		detectGeneration++
		detectionPending = false
		syncVerifyCheck(modeIdx)
		switch modeIdx {
		case 0: // Direct connection
			setProxyStatus("")
			typeSel.Selected = "Http"
			typeSel.Disable()
			hostEntry.SetText("")
			hostEntry.Disable()
			portEntry.SetPlaceHolder("80")
			portEntry.SetText("")
			portEntry.Disable()
			userEntry.SetText("")
			userEntry.Disable()
			passEntry.SetText("")
			passEntry.SetPlaceHolder("")
			passEntry.Disable()
		case 1: // Use system proxy (includes automatic OS PAC / WPAD)
			typeSel.Selected = "Http"
			typeSel.Disable()
			hostEntry.SetText("")
			hostEntry.Disable()
			portEntry.SetPlaceHolder("80")
			portEntry.SetText("")
			portEntry.Disable()
			userEntry.SetText("")
			passEntry.SetText("")
			passEntry.SetPlaceHolder("")
			userEntry.Disable()
			passEntry.Disable()
			generation := detectGeneration
			detectionPending = true
			detected = ""
			setProxyStatus(i18n.T("Detecting system proxy for the rendezvous..."))
			go func() {
				address, err := proxy.ResolveSystemProxy("https://nostr.mom")
				fyne.Do(func() {
					if generation != detectGeneration {
						return
					}
					detectionPending = false
					if err != nil {
						setProxyStatus(i18n.T("System proxy detection failed: ") + err.Error())
						return
					}
					detected = address
					setProxyStatus(address)
					if address == "" {
						setProxyStatus(i18n.T("Direct connection"))
						return
					}
					u, err := proxy.Parse(address)
					if err != nil || u == nil {
						return
					}
					updatingFields = true
					defer func() { updatingFields = false }()
					hostEntry.SetText(u.Hostname())
					portEntry.SetText(u.Port())
					typeSel.Selected = formatProxyTypeLabel(u.Scheme)
					typeSel.Refresh()
					userEntry.Enable()
					passEntry.Enable()
					if strings.EqualFold(address, draft.SystemCredentialProxy) {
						userEntry.SetText(draft.SystemUsername)
						if draft.SystemPasswordProtected != "" {
							passEntry.SetPlaceHolder("••••••••")
						}
					}
				})
			}()
		default: // Manual proxy
			setProxyStatus("")
			typeSel.Enable()
			typeSel.Selected = manualType
			hostEntry.Enable()
			hostEntry.SetText(manualHost)
			portEntry.Enable()
			portEntry.SetPlaceHolder(defaultPortPlaceholder(manualType))
			portEntry.SetText(manualPort)
			userEntry.Enable()
			userEntry.SetText(manualUser)
			passEntry.Enable()
			passEntry.SetText("")
			if draft.PasswordProtected != "" {
				passEntry.SetPlaceHolder("••••••••")
			} else {
				passEntry.SetPlaceHolder("")
			}
		}
		typeSel.Refresh()
	}

	typeSel.OnChanged = func(sel string) {
		if updatingFields {
			return
		}
		manualType = sel
		syncVerifyCheck(selModeIdx)
		draft.Type = strings.ToLower(sel)
		portEntry.SetPlaceHolder(defaultPortPlaceholder(sel))
	}
	hostEntry.OnChanged = func(s string) {
		if !updatingFields && selModeIdx == 2 {
			manualHost = strings.TrimSpace(s)
		}
	}
	portEntry.OnChanged = func(s string) {
		if !updatingFields && selModeIdx == 2 {
			manualPort = strings.TrimSpace(s)
		}
	}
	userEntry.OnChanged = func(s string) {
		if updatingFields {
			return
		}
		if selModeIdx == 2 {
			manualUser = strings.TrimSpace(s)
		}
	}
	passwordEdited := false
	clearCredentials := widgets.NewUnderlineLink(i18n.T("Clear"), func() {
		if passEntry.Disabled() {
			return
		}
		userEntry.SetText("")
		passEntry.SetText("")
		passEntry.SetPlaceHolder("")
		passwordEdited = true
	})
	passEntry.OnChanged = func(string) {
		if !updatingFields {
			passwordEdited = true
		}
	}
	modeRadios := widgets.NewRadioStack(modeLabels, selModeIdx, func(idx int, _ string) {
		passwordEdited = false
		selModeIdx = idx
		switch idx {
		case 1:
			draft.PACURL = ""
			draft.Mode = config.ProxyModeSystem
		case 2:
			draft.Mode = config.ProxyModeManual
		default:
			draft.Mode = config.ProxyModeNone
		}
		refreshModeUI(idx)
	})
	p.refreshProxy = func() {
		if selModeIdx == 1 && !passwordEdited && userEntry.Text == draft.SystemUsername {
			refreshModeUI(1)
		}
	}
	refreshModeUI(selModeIdx)

	modeCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Connection mode")),
		modeRadios,
	))

	serverCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Proxy server")),
		fixedSpacer(1, 2),
		fieldCaption(i18n.T("Proxy type")),
		container.NewHBox(typeSel),
		fixedSpacer(1, 2),
		fieldCaption(i18n.T("Server address")),
		container.NewStack(fixedSpacer(1, 32), pageScroll.wrap(hostEntry)),
		fixedSpacer(1, 2),
		fieldCaption(i18n.T("Port")),
		container.NewHBox(container.NewGridWrap(fyne.NewSize(130, 32), pageScroll.wrap(portEntry))),
		fixedSpacer(1, 2),
		fieldCaption(i18n.T("Username")),
		container.NewStack(fixedSpacer(1, 32), pageScroll.wrap(userEntry)),
		fixedSpacer(1, 2),
		fieldCaption(i18n.T("Password")),
		container.NewBorder(nil, nil, nil, clearCredentials, container.NewStack(fixedSpacer(1, 32), pageScroll.wrap(passEntry))),
		fixedSpacer(1, 4),
		verifyChk,
	))

	helpLbl := bodyText(i18n.T(
		`Direct mode shows empty fields and default options; saved Manual settings reappear when Manual is selected. Click Save to apply changes without restarting LetsAssist. Disconnect any active session first. System mode detects the proxy for the rendezvous and displays its address in read-only fields. Reopen this page to refresh detection. Optional credentials are stored separately and used only for that proxy address and port. PAC/WPAD may select different routes for other destinations. Manual mode supports HTTP, HTTPS, and SOCKS5 proxies. Leave both credential fields blank if authentication is not required. Clear "Verify proxy TLS certificate" to allow an untrusted or self-signed HTTPS proxy certificate.`,
	))
	helpWrap := container.NewBorder(nil, nil, fixedSpacer(4, 1), fixedSpacer(4, 1), helpLbl)

	scrollArea := pageScroll.wrapPage("", modeCard, serverCard, helpWrap)

	// Sticky bottom ProxyFooter with top 1dp rule, status text on left, blue Save button on right

	saveProxyBtn := widgets.NewActionButton(i18n.T("Save"), 125, 34, func() {
		if selModeIdx == 2 {
			manualHost = strings.TrimSpace(hostEntry.Text)
			manualPort = strings.TrimSpace(portEntry.Text)
			manualUser = strings.TrimSpace(userEntry.Text)
			normHost, herr := proxy.ValidateHost(manualHost)
			if herr != nil {
				if errors.Is(herr, proxy.ErrEmptyProxyHost) {
					setProxyStatus(i18n.T("Enter a proxy server address."))
				} else {
					setProxyStatus(i18n.T("Enter a valid proxy server address (hostname or IP address)."))
				}
				return
			}
			portNum, perr := proxy.ValidatePort(manualPort)
			if perr != nil {
				setProxyStatus(i18n.T("Enter a port from 1 to 65535."))
				return
			}
			normPort := strconv.Itoa(portNum)
			draft.Type = strings.ToLower(manualType)
			draft.Host = normHost
			draft.Port = normPort
			draft.Username = strings.TrimSpace(manualUser)
			if draft.Username != "" {
				draft.Authenticate = "1"
			} else {
				draft.Authenticate = "0"
			}
			manualHost = normHost
			manualPort = normPort
		}
		if detectionPending {
			setProxyStatus(i18n.T("Detecting system proxy for the rendezvous..."))
			return
		}
		candidate := p.cfg
		candidate.Proxy = draft
		if selModeIdx == 1 && detected != "" {
			if !strings.EqualFold(detected, candidate.Proxy.SystemCredentialProxy) {
				candidate.Proxy.SystemPasswordProtected = ""
			}
			candidate.Proxy.SystemCredentialProxy = detected
			candidate.Proxy.SystemUsername = strings.TrimSpace(userEntry.Text)
		}
		if selModeIdx == 2 && draft.Username == "" && passEntry.Text != "" {
			setProxyStatus(i18n.T("Enter a proxy username to save a password."))
			return
		}
		if selModeIdx == 2 && draft.Username == "" || selModeIdx == 1 && candidate.Proxy.SystemUsername == "" {
			if selModeIdx == 2 {
				candidate.Proxy.PasswordProtected = ""
			} else {
				candidate.Proxy.SystemPasswordProtected = ""
			}
		} else if passwordEdited {
			sealed := ""
			if passEntry.Text != "" {
				var err error
				sealed, err = proxy.ProtectPassword(passEntry.Text)
				if err != nil {
					setProxyStatus(err.Error())
					return
				}
			}
			if selModeIdx == 2 {
				candidate.Proxy.PasswordProtected = sealed
			} else if selModeIdx == 1 {
				candidate.Proxy.SystemPasswordProtected = sealed
			}
		}
		var err error
		if p.cb.OnSaveProxy != nil {
			err = p.cb.OnSaveProxy(candidate)
		} else if p.cb.OnSave != nil {
			err = p.cb.OnSave(candidate)
		}
		if err != nil {
			setProxyStatus(i18n.Tf("Unable to save settings: %s", err.Error()))
			return
		}
		draft = candidate.Proxy
		updatingFields = true
		if selModeIdx == 2 {
			hostEntry.SetText(draft.Host)
			portEntry.SetText(draft.Port)
		}
		passEntry.SetText("")
		if selModeIdx == 2 && draft.PasswordProtected != "" || selModeIdx == 1 && draft.SystemPasswordProtected != "" {
			passEntry.SetPlaceHolder("••••••••")
		} else {
			passEntry.SetPlaceHolder("")
		}
		updatingFields = false
		p.cfg.Proxy = draft
		p.saved = p.cfg
		passwordEdited = false
		setProxyStatus(i18n.T("Proxy settings applied."))
	})

	statusBox = container.NewVBox(layout.NewSpacer(), proxyStatus, layout.NewSpacer())
	footerRule := widgets.NewThemedBox("divider", fyne.NewSize(10, 1), nil)
	footerInner := container.NewBorder(
		nil, nil,
		fixedSpacer(20, 1),
		container.NewHBox(fixedSpacer(12, 1), container.NewCenter(saveProxyBtn), fixedSpacer(20, 1)),
		statusBox,
	)
	footer := container.NewBorder(
		footerRule, nil, nil, nil,
		widgets.NewThemedBox("surface", fyne.NewSize(10, 68), footerInner),
	)

	return container.NewBorder(nil, footer, nil, nil, scrollArea)
}

func formatProxyTypeLabel(t string) string {
	switch strings.ToLower(strings.TrimSpace(t)) {
	case "https":
		return "Https"
	case "socks5":
		return "Socks5"
	default:
		return "Http"
	}
}

func defaultPortPlaceholder(typeLabel string) string {
	switch typeLabel {
	case "Https":
		return "443"
	case "Socks5":
		return "1080"
	default:
		return "80"
	}
}

func (p *Panel) buildRelaysPage() fyne.CanvasObject {
	var pageScroll inputPageScroll

	// --- Nostr Relays section ---
	nostrProjEntry := widget.NewMultiLineEntry()
	nostrProjEntry.SetText(strings.Join(config.DefaultNostrRelays, "\n"))
	nostrProjEntry.Wrapping = fyne.TextWrapOff
	nostrProjEntry.Disable()

	nostrProjCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Project relays")),
		fixedSpacer(1, 2),
		container.NewStack(fixedSpacer(1, 118), pageScroll.wrap(nostrProjEntry)),
	))

	nostrCustomEntry := widget.NewMultiLineEntry()
	nostrCustomEntry.Wrapping = fyne.TextWrapOff
	nostrCustomEntry.SetPlaceHolder("wss://relay.example.com")
	if len(p.cfg.CustomNostrRelays) > 0 {
		nostrCustomEntry.SetText(strings.Join(p.cfg.CustomNostrRelays, "\n"))
	}

	nostrHintLbl := bodyText(i18n.T(
		"Enter up to five relay URLs, one per line. Leave blank to use project relays. Both computers need at least one relay in common. Custom relays replace the project list; MQTT relays remain the backup. Use wss:// for encrypted connections. Save when no session is active.",
	))

	nostrStatus := bodyText("")
	var nostrCustomCard *widgets.SectionCard
	setNostrStatus := func(msg string) {
		nostrStatus.SetText(msg)
		if nostrCustomCard != nil {
			nostrCustomCard.Refresh()
		}
		if pageScroll.page != nil {
			pageScroll.page.Refresh()
		}
	}

	saveNostrBtn := widgets.NewActionButton(i18n.T("Save"), 105, 34, func() {
		list, err := config.ValidateCustomNostrRelays(strings.Split(nostrCustomEntry.Text, "\n"))
		if err != nil {
			setNostrStatus(err.Error())
			return
		}
		candidate := p.cfg
		candidate.CustomNostrRelays = list

		if p.cb.OnSaveRelays != nil {
			err = p.cb.OnSaveRelays(candidate)
		} else if p.cb.OnSave != nil {
			err = p.cb.OnSave(candidate)
		}
		if err != nil {
			setNostrStatus(i18n.Tf("Unable to save settings: %s", err.Error()))
			return
		}
		p.cfg.CustomNostrRelays = list
		p.saved.CustomNostrRelays = list
		nostrCustomEntry.SetText(strings.Join(list, "\n"))
		setNostrStatus(i18n.T("Relay settings saved."))
	})

	nostrCustomCard = widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Custom relays")),
		fixedSpacer(1, 2),
		container.NewStack(fixedSpacer(1, 118), pageScroll.wrap(nostrCustomEntry)),
		fixedSpacer(1, 2),
		nostrHintLbl,
		fixedSpacer(1, 4),
		container.NewBorder(nil, nil, nil, saveNostrBtn, nostrStatus),
	))

	nostrHeader := container.NewBorder(
		nil, nil, fixedSpacer(4, 1), fixedSpacer(10, 1),
		container.NewVBox(
			pageGroupTitle(i18n.T("Nostr Relays")),
			fixedSpacer(1, 2),
			bodyText(i18n.T(
				"Nostr relays are the primary channel LetsAssist uses to help both computers find each other over the internet when starting a connection. They only carry encrypted startup messages: screen video, input, clipboard, and files never pass through these servers. Most users do not need to change these settings.",
			)),
		),
	)

	// Horizontal divider visually separating Nostr Relays and MQTT Relays
	sectionDivider := container.NewVBox(
		fixedSpacer(1, 8),
		widgets.NewThemedBox("divider", fyne.NewSize(10, 1), nil),
		fixedSpacer(1, 8),
	)

	// --- MQTT Relays section ---
	mqttProjEntry := widget.NewMultiLineEntry()
	mqttProjEntry.SetText(strings.Join(config.DefaultMQTTRelayURLs(), "\n"))
	mqttProjEntry.Wrapping = fyne.TextWrapOff
	mqttProjEntry.Disable()

	mqttProjCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Project relays")),
		fixedSpacer(1, 2),
		container.NewStack(fixedSpacer(1, 118), pageScroll.wrap(mqttProjEntry)),
	))

	mqttCustomEntry := widget.NewMultiLineEntry()
	mqttCustomEntry.Wrapping = fyne.TextWrapOff
	mqttCustomEntry.SetPlaceHolder("wss://mqtt.example.com/mqtt")
	if len(p.cfg.CustomMQTTRelays) > 0 {
		mqttCustomEntry.SetText(strings.Join(p.cfg.CustomMQTTRelays, "\n"))
	}

	mqttHintLbl := bodyText(i18n.T(
		"Enter up to five MQTT over WebSocket relay URLs, one per line. Leave blank to use project relays. Both computers need at least one relay in common. Custom relays replace the project list. Use wss:// for encrypted connections. Save when no session is active.",
	))

	mqttStatus := bodyText("")
	var mqttCustomCard *widgets.SectionCard
	setMQTTStatus := func(msg string) {
		mqttStatus.SetText(msg)
		if mqttCustomCard != nil {
			mqttCustomCard.Refresh()
		}
		if pageScroll.page != nil {
			pageScroll.page.Refresh()
		}
	}

	saveMQTTBtn := widgets.NewActionButton(i18n.T("Save"), 105, 34, func() {
		list, err := config.ValidateCustomMQTTRelays(strings.Split(mqttCustomEntry.Text, "\n"))
		if err != nil {
			setMQTTStatus(err.Error())
			return
		}
		candidate := p.cfg
		candidate.CustomMQTTRelays = list

		if p.cb.OnSaveRelays != nil {
			err = p.cb.OnSaveRelays(candidate)
		} else if p.cb.OnSave != nil {
			err = p.cb.OnSave(candidate)
		}
		if err != nil {
			setMQTTStatus(i18n.Tf("Unable to save settings: %s", err.Error()))
			return
		}
		p.cfg.CustomMQTTRelays = list
		p.saved.CustomMQTTRelays = list
		mqttCustomEntry.SetText(strings.Join(list, "\n"))
		setMQTTStatus(i18n.T("Relay settings saved."))
	})

	mqttCustomCard = widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Custom relays")),
		fixedSpacer(1, 2),
		container.NewStack(fixedSpacer(1, 118), pageScroll.wrap(mqttCustomEntry)),
		fixedSpacer(1, 2),
		mqttHintLbl,
		fixedSpacer(1, 4),
		container.NewBorder(nil, nil, nil, saveMQTTBtn, mqttStatus),
	))

	mqttHeader := container.NewBorder(
		nil, nil, fixedSpacer(4, 1), fixedSpacer(10, 1),
		container.NewVBox(
			pageGroupTitle(i18n.T("MQTT Relays")),
			fixedSpacer(1, 2),
			bodyText(i18n.T(
				"MQTT relays are a backup channel LetsAssist uses automatically if Nostr relays are unreachable or blocked by the network. They only carry encrypted startup messages: screen video, input, clipboard, and files never pass through these servers. Most users do not need to change these settings.",
			)),
		),
	)

	return pageScroll.wrapPage(
		"",
		nostrHeader,
		nostrProjCard,
		nostrCustomCard,
		sectionDivider,
		mqttHeader,
		mqttProjCard,
		mqttCustomCard,
	)
}

func (p *Panel) buildDiagnosticsPage() fyne.CanvasObject {
	openBtn := widgets.NewActionButton(i18n.T("Open log window"), 225, 34, func() {
		if p.cb.OnOpenDiagnostics != nil {
			p.cb.OnOpenDiagnostics()
		}
	})

	logsCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Log console")),
		fixedSpacer(1, 4),
		container.NewHBox(openBtn),
	))

	saveLogs := widgets.NewLabeledCheck(
		i18n.T("Save local diagnostic logs to files"),
		p.cfg.SaveLocalDiagnosticLogs,
		func(v bool) {
			p.cfg.SaveLocalDiagnosticLogs = v
			p.saveImmediate()
		},
	)
	logNote := bodyText(i18n.T(
		"Creates an application log and a separate log for each connection attempt. Only new entries are saved.",
	))
	openFolderLink := widgets.NewUnderlineLink(i18n.T("Open log folder"), func() {
		if p.cb.OnOpenLogFolder != nil {
			p.cb.OnOpenLogFolder()
		}
	})

	localLogsCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Local diagnostic logs")),
		fixedSpacer(1, 4),
		saveLogs,
		logNote,
		container.NewHBox(openFolderLink),
	))

	return wrapPageScroll(i18n.T("View session logs and troubleshooting tools."), logsCard, localLogsCard)
}

func permVisual(granted bool) (color.NRGBA, string) {
	pal := uitheme.CurrentPalette()
	if granted {
		return pal.LEDGreen, i18n.T("Enabled")
	}
	return pal.LEDRed, i18n.T("Not enabled")
}

func (p *Panel) buildPermissionsPage() fyne.CanvasObject {
	var st PermissionsState
	if p.cb.GetPermissions != nil {
		st = p.cb.GetPermissions()
	}
	p.prevPerms = st
	p.hasPrev = true

	makeCard := func(title, desc string, granted bool, kind string) (*permRowUI, fyne.CanvasObject) {
		col, statusText := permVisual(granted)
		led := widgets.NewStatusLED(col, 10, nil)
		led.SetState(col, statusText)

		titleLbl := sectionTitle(title)
		headerRow := container.NewHBox(container.NewCenter(led), titleLbl)

		descLbl := bodyText(desc)

		statusLbl := fieldCaption(statusText)
		openBtn := widgets.NewActionButton(i18n.T("Open System Settings"), 190, 32, func() {
			if p.cb.OpenPermissionPane != nil {
				p.cb.OpenPermissionPane(kind)
			}
		})

		bottomRow := container.NewBorder(
			nil, nil,
			statusLbl,
			openBtn,
			layout.NewSpacer(),
		)

		ui := &permRowUI{led: led, status: statusLbl}
		card := widgets.NewSectionCard(container.NewVBox(
			headerRow,
			descLbl,
			bottomRow,
		))
		return ui, card
	}

	// Exact order from screenshot #1:
	// 1. Device Control and Data Access / Accessibility
	// 2. Screen & System Audio Recording
	// 3. Full Disk Access
	var accessCard, screenCard, diskCard fyne.CanvasObject
	p.accessRow, accessCard = makeCard(
		AccessibilityPermissionTitle(st),
		i18n.T("Allow LetsAssist to control the mouse and keyboard."),
		st.Accessibility,
		"accessibility",
	)
	screenTitle := i18n.T("Screen & System Audio Recording")
	if st.LegacyScreenTitle {
		screenTitle = i18n.T("Screen Recording")
	}
	p.screenRow, screenCard = makeCard(
		screenTitle,
		i18n.T("Allow LetsAssist to share the contents of your screen."),
		st.ScreenRecording,
		"screen",
	)
	p.diskRow, diskCard = makeCard(
		i18n.T("Full Disk Access"),
		i18n.T("Allow file transfers to access protected folders."),
		st.FullDiskAccess,
		"fulldisk",
	)

	helpLbl := bodyText(i18n.T(
		"Enable LetsAssist in each System Settings page. If it is not listed under Full Disk Access, add this app with the + button. Quit and reopen LetsAssist if macOS asks.",
	))
	helpWrap := container.NewBorder(nil, nil, fixedSpacer(4, 1), fixedSpacer(4, 1), helpLbl)

	return wrapPageScroll(
		i18n.T("Enable these permissions to receive remote assistance on this Mac."),
		accessCard,
		screenCard,
		diskCard,
		helpWrap,
	)
}

func pageGroupTitle(text string) *widgets.CompactText {
	t := widgets.NewCompactText(text, true, false, false)
	t.TextSize = 16
	return t
}

func sectionTitle(text string) *widgets.CompactText {
	return widgets.NewCompactText(text, true, false, false)
}

func fieldCaption(text string) *widgets.CompactText {
	return widgets.NewCompactText(text, false, false, false)
}

func bodyText(text string) *widgets.CompactText {
	return widgets.NewCompactText(text, false, false, true)
}

func (p *Panel) startPermissionsPoll() {
	if p.cb.GetPermissions == nil {
		return
	}
	p.permMu.Lock()
	if p.permStop != nil {
		p.permMu.Unlock()
		return
	}
	stopCh := make(chan struct{})
	p.permStop = stopCh
	p.permMu.Unlock()

	go func() {
		ticker := time.NewTicker(time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-stopCh:
				return
			case <-ticker.C:
				st := p.cb.GetPermissions()
				p.permMu.Lock()
				if p.permStop != stopCh {
					p.permMu.Unlock()
					return
				}
				changed := !p.hasPrev || p.prevPerms != st
				p.prevPerms = st
				p.hasPrev = true
				sRow, aRow, dRow := p.screenRow, p.accessRow, p.diskRow
				p.permMu.Unlock()

				if !changed {
					continue
				}
				fyne.Do(func() {
					applyRow := func(r *permRowUI, granted bool) {
						if r == nil {
							return
						}
						col, badge := permVisual(granted)
						r.led.SetState(col, badge)
						r.status.SetText(badge)
					}
					applyRow(sRow, st.ScreenRecording)
					applyRow(aRow, st.Accessibility)
					applyRow(dRow, st.FullDiskAccess)
				})
			}
		}
	}()
}
