package settings

import (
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
	OnSave                 func(updated config.AppSettings) error
	OnSaveProxy            func(updated config.AppSettings) error
	OnSaveRelays           func(updated config.AppSettings) error
	OnBack                 func()
	OnSelectCaptureMonitor func(index int)
	GetMonitors            func() []media.MonitorInfo
	GetSelectedMonitor     func() int
	OnOpenDiagnostics      func()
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
// Proxy with sticky Save footer, Nostr Relays, Diagnostics, and Permissions on macOS).
type Panel struct {
	root fyne.CanvasObject
	cfg  config.AppSettings
	cb   Callbacks

	sidebar    *widgets.SidebarMenu
	pageHolder *fyne.Container
	pages      []fyne.CanvasObject
	permPageID int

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

func (p *Panel) saveImmediate() {
	if p.cb.OnSave != nil {
		_ = p.cb.OnSave(p.cfg)
	}
}

func (p *Panel) buildUI() {
	menuLabels := []string{
		i18n.T("General"),
		i18n.T("Network"),
		i18n.T("Proxy"),
		i18n.T("Nostr Relays"),
		i18n.T("Diagnostics"),
	}
	p.pages = []fyne.CanvasObject{
		p.buildGeneralPage(),
		p.buildNetworkPage(),
		p.buildProxyPage(),
		p.buildNostrPage(),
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
		fallback := i18n.Tf("Monitor %d - %dx%d%s", 1, 1920, 1080, i18n.T(" (primary)"))
		monOpts = []string{fallback}
		selMonOpt = fallback
		idxByOpt[fallback] = 0
	}

	monSel := widgets.NewPopupSelect(monOpts, selMonOpt, 220, func(sel string) {
		if idx, ok := idxByOpt[sel]; ok && p.cb.OnSelectCaptureMonitor != nil {
			p.cb.OnSelectCaptureMonitor(idx)
		}
	})

	displayItems := []fyne.CanvasObject{
		sectionTitle(i18n.T("Screen sharing")),
		fixedSpacer(1, 2),
		fieldCaption(i18n.T("Screen to share")),
		monSel,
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
	selThemeIdx := 2
	switch p.cfg.Theme {
	case config.ThemeSystem:
		selThemeIdx = 0
	case config.ThemeLight:
		selThemeIdx = 1
	default:
		selThemeIdx = 2
	}
	themeRadios := widgets.NewRadioStack(themeLabels, selThemeIdx, func(idx int, _ string) {
		switch idx {
		case 0:
			p.cfg.Theme = config.ThemeSystem
		case 1:
			p.cfg.Theme = config.ThemeLight
		default:
			p.cfg.Theme = config.ThemeDark
		}
		p.saveImmediate()
		if p.root != nil {
			p.root.Refresh()
		}
	})
	themeCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Theme")),
		themeRadios,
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
		p.saveImmediate()
		i18n.SetLanguage(code)
	})
	updatingLang = false

	langCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Interface language")),
		container.NewHBox(langSel),
	))

	// 4. Connection card (UDP listening port + Save port)
	connDesc := bodyText(i18n.T(
		"Local ID connections use LAN discovery first. Otherwise, rendezvous uses Nostr with ntfy as a backup. Proxy connections use public rendezvous.",
	))

	portEntry := widget.NewEntry()
	portEntry.SetText(strconv.Itoa(int(p.cfg.ListeningPort)))

	portStatus := bodyText(i18n.T("Changes take effect the next time you start LetsAssist."))

	savePortBtn := widgets.NewActionButton(i18n.T("Save port"), 140, 34, func() {
		v, err := strconv.Atoi(strings.TrimSpace(portEntry.Text))
		if err != nil || v < 1 || v > 65535 {
			portStatus.SetText(i18n.T("Enter a port from 1 to 65535."))
			return
		}
		p.cfg.ListeningPort = uint16(v)
		if p.cb.OnSave != nil {
			if err := p.cb.OnSave(p.cfg); err != nil {
				portStatus.SetText(i18n.Tf("Could not save the port: %s", err.Error()))
				return
			}
		}
		portStatus.SetText(i18n.T("Port saved. Restart LetsAssist to use it."))
	})

	connCard := widgets.NewSectionCard(container.NewVBox(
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
	transportSel.Disable()

	introText := i18n.T(
		"Tailcat is an open source library from Tailscale for connecting two or more machines across different networks. " +
			"It gives you point-to-point WireGuard®-encrypted tunnels between two machines with DERP as the NAT-hole-punching communication side channel and the ultimate relay-of-last-resort if NAT traversal fails. " +
			"You don't need a Tailscale account, root/admin access on the machine or IP address.",
	)
	if proxy.CurrentConfig().Configured() {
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

	// Preserve manual draft fields when switching temporarily to Direct/System
	manualHost := p.cfg.Proxy.Host
	manualPort := p.cfg.Proxy.Port
	manualUser := p.cfg.Proxy.Username
	manualType := formatProxyTypeLabel(p.cfg.Proxy.Type)

	typeSel := widgets.NewPopupSelect([]string{"Http", "Https", "Socks5"}, manualType, 96, nil)

	hostEntry := widget.NewEntry()
	hostEntry.SetPlaceHolder(i18n.T("proxy.example.com or 192.168.1.10"))

	portEntry := widget.NewEntry()
	portEntry.SetPlaceHolder(defaultPortPlaceholder(manualType))

	userEntry := widget.NewEntry()
	passEntry := widget.NewPasswordEntry()

	verifyChk := widgets.NewLabeledCheck(
		i18n.T("Verify proxy TLS certificate"),
		p.cfg.Proxy.VerifyCertificate != "0",
		func(v bool) {
			if v {
				p.cfg.Proxy.VerifyCertificate = "1"
			} else {
				p.cfg.Proxy.VerifyCertificate = "0"
			}
		},
	)

	updatingFields := false
	refreshModeUI := func(modeIdx int) {
		updatingFields = true
		defer func() { updatingFields = false }()

		switch modeIdx {
		case 0: // Direct connection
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
			userEntry.SetText(p.cfg.Proxy.SystemUsername)
			userEntry.Enable()
			passEntry.SetText("")
			if p.cfg.Proxy.SystemPasswordProtected != "" {
				passEntry.SetPlaceHolder("••••••••")
			} else {
				passEntry.SetPlaceHolder("")
			}
			passEntry.Enable()
		default: // Manual proxy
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
			if p.cfg.Proxy.PasswordProtected != "" {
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
		p.cfg.Proxy.Type = strings.ToLower(sel)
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
		} else if selModeIdx == 1 {
			p.cfg.Proxy.SystemUsername = strings.TrimSpace(s)
		}
	}
	passEntry.OnChanged = func(s string) {
		if updatingFields || s == "" {
			return
		}
		if sealed, err := proxy.ProtectPassword(s); err == nil && sealed != "" {
			if selModeIdx == 1 {
				p.cfg.Proxy.SystemPasswordProtected = sealed
			} else if selModeIdx == 2 {
				p.cfg.Proxy.PasswordProtected = sealed
			}
		}
	}

	modeRadios := widgets.NewRadioStack(modeLabels, selModeIdx, func(idx int, _ string) {
		selModeIdx = idx
		switch idx {
		case 1:
			p.cfg.Proxy.Mode = config.ProxyModeSystem
		case 2:
			p.cfg.Proxy.Mode = config.ProxyModeManual
		default:
			p.cfg.Proxy.Mode = config.ProxyModeNone
		}
		refreshModeUI(idx)
	})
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
		container.NewStack(fixedSpacer(1, 32), pageScroll.wrap(passEntry)),
		fixedSpacer(1, 4),
		verifyChk,
	))

	helpLbl := bodyText(i18n.T(
		`Direct mode shows empty fields and default options; saved Manual settings reappear when Manual is selected. Click Save to apply changes without restarting LetsAssist. Disconnect any active session first. System mode detects the proxy for the rendezvous and displays its address in read-only fields. Reopen this page to refresh detection. Optional credentials are stored separately and used only for that proxy address and port. PAC/WPAD may select different routes for other destinations. Manual mode supports HTTP, HTTPS, and SOCKS5 proxies. Leave both credential fields blank if authentication is not required. Clear "Verify proxy TLS certificate" to allow an untrusted or self-signed HTTPS proxy certificate.`,
	))
	helpWrap := container.NewBorder(nil, nil, fixedSpacer(4, 1), fixedSpacer(4, 1), helpLbl)

	scrollArea := pageScroll.wrapPage("", modeCard, serverCard, helpWrap)

	// Sticky bottom ProxyFooter with top 1dp rule, status text on left, blue Save button on right
	proxyStatus := bodyText("")

	saveProxyBtn := widgets.NewActionButton(i18n.T("Save"), 125, 34, func() {
		if selModeIdx == 2 {
			p.cfg.Proxy.Type = strings.ToLower(manualType)
			p.cfg.Proxy.Host = strings.TrimSpace(manualHost)
			p.cfg.Proxy.Port = strings.TrimSpace(manualPort)
			p.cfg.Proxy.Username = strings.TrimSpace(manualUser)
			if p.cfg.Proxy.Username != "" {
				p.cfg.Proxy.Authenticate = "1"
			} else {
				p.cfg.Proxy.Authenticate = "0"
			}
			if p.cfg.Proxy.Host == "" {
				proxyStatus.SetText(i18n.T("Apply valid proxy settings first."))
				return
			}
		}
		var err error
		if p.cb.OnSaveProxy != nil {
			err = p.cb.OnSaveProxy(p.cfg)
		} else if p.cb.OnSave != nil {
			err = p.cb.OnSave(p.cfg)
		}
		if err != nil {
			proxyStatus.SetText(i18n.Tf("Proxy settings saved, but could not be applied: %s", err.Error()))
			return
		}
		proxyStatus.SetText(i18n.T("Proxy settings applied."))
	})

	footerRule := widgets.NewThemedBox("divider", fyne.NewSize(10, 1), nil)
	footerInner := container.NewBorder(
		nil, nil,
		fixedSpacer(20, 1),
		container.NewHBox(container.NewCenter(saveProxyBtn), fixedSpacer(20, 1)),
		container.NewVBox(layout.NewSpacer(), proxyStatus, layout.NewSpacer()),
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

func (p *Panel) buildNostrPage() fyne.CanvasObject {
	var pageScroll inputPageScroll
	projEntry := widget.NewMultiLineEntry()
	projEntry.SetText(strings.Join(config.DefaultNostrRelays, "\n"))
	projEntry.Wrapping = fyne.TextWrapOff
	projEntry.Disable()

	projCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Project relays")),
		fixedSpacer(1, 2),
		container.NewStack(fixedSpacer(1, 118), pageScroll.wrap(projEntry)),
	))

	customEntry := widget.NewMultiLineEntry()
	customEntry.Wrapping = fyne.TextWrapOff
	customEntry.SetPlaceHolder("wss://relay.example.com")
	if len(p.cfg.CustomNostrRelays) > 0 {
		customEntry.SetText(strings.Join(p.cfg.CustomNostrRelays, "\n"))
	}

	hintLbl := bodyText(i18n.T(
		"Enter up to five relay URLs, one per line. Leave blank to use project relays. Both computers need at least one relay in common. Custom relays replace the project list; public ntfy service remains the backup. Use wss:// for encrypted connections. Save when no session is active.",
	))

	relayStatus := bodyText("")

	saveRelaysBtn := widgets.NewActionButton(i18n.T("Save"), 105, 34, func() {
		rawLines := strings.Split(strings.ReplaceAll(customEntry.Text, "\r\n", "\n"), "\n")
		var list []string
		for _, ln := range rawLines {
			u := strings.TrimSpace(ln)
			if u == "" {
				continue
			}
			if !strings.HasPrefix(strings.ToLower(u), "wss://") && !strings.HasPrefix(strings.ToLower(u), "ws://") {
				relayStatus.SetText(i18n.Tf("Invalid relay URL: %s", u))
				return
			}
			list = append(list, u)
		}
		if len(list) > config.MaxCustomNostrRelays {
			list = list[:config.MaxCustomNostrRelays]
		}
		p.cfg.CustomNostrRelays = list
		var err error
		if p.cb.OnSaveRelays != nil {
			err = p.cb.OnSaveRelays(p.cfg)
		} else if p.cb.OnSave != nil {
			err = p.cb.OnSave(p.cfg)
		}
		if err != nil {
			relayStatus.SetText(i18n.Tf("Unable to save settings: %s", err.Error()))
			return
		}
		relayStatus.SetText(i18n.T("Relay settings saved."))
	})

	customCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Custom relays")),
		fixedSpacer(1, 2),
		container.NewStack(fixedSpacer(1, 118), pageScroll.wrap(customEntry)),
		fixedSpacer(1, 2),
		hintLbl,
		fixedSpacer(1, 4),
		container.NewBorder(nil, nil, nil, saveRelaysBtn, relayStatus),
	))

	return pageScroll.wrapPage("", projCard, customCard)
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

	shareChk := widgets.NewLabeledCheck(
		i18n.T("Send diagnostic logs to the technician"),
		p.cfg.DiagnosticLogSharing,
		func(v bool) {
			p.cfg.DiagnosticLogSharing = v
			p.saveImmediate()
		},
	)
	shareNote := bodyText(i18n.T(
		"Applies only when someone connects to this computer. Choose before starting a session. Saved automatically. Local logs are always kept.",
	))

	sharingCard := widgets.NewSectionCard(container.NewVBox(
		sectionTitle(i18n.T("Diagnostic sharing")),
		fixedSpacer(1, 4),
		shareChk,
		shareNote,
	))

	return wrapPageScroll(i18n.T("View session logs and troubleshooting tools."), logsCard, sharingCard)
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
	p.screenRow, screenCard = makeCard(
		i18n.T("Screen & System Audio Recording"),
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
