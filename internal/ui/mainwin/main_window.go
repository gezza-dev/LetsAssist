package mainwin

import (
	"fmt"
	"image/color"
	"math"
	"strings"
	"sync"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/layout"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/assets"
	"github.com/LetsAssistProject/letsassist/internal/config"
	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	"github.com/LetsAssistProject/letsassist/internal/ui/settings"
	uitheme "github.com/LetsAssistProject/letsassist/internal/ui/theme"
	"github.com/LetsAssistProject/letsassist/internal/ui/widgets"
	"github.com/LetsAssistProject/letsassist/internal/version"
)

// LEDState indicates connectivity health on the bottom status strip.
type LEDState uint8

const (
	LEDOff LEDState = iota
	LEDConnecting
	LEDOnline
	LEDError
)

// Actions wires MainWindow user interactions to the application controller.
type Actions struct {
	ScreenChosenByPortal   bool
	OnClosed               func()
	OnConnectTarget        func(targetID string)
	OnRotatePassword       func() string
	OnCopyID               func(id string)
	OnCopyDetails          func(id, password string)
	OnSelectCaptureMonitor func(index int)
	OnSaveSettings         func(updated config.AppSettings) error
	OnSaveProxy            func(updated config.AppSettings) error
	OnSaveRelays           func(updated config.AppSettings) error
	OnOpenDiagnostics      func()
	OnOpenLogFolder        func()
	OnElevateWindows       func()
	OnRelaunchApp          func()
	OnOpenReleasePage      func()
	OnDisconnectIncoming   func()
	GetOverlayStatus       func() string
	GetPermissions         func() settings.PermissionsState
	OpenPermissionPane     func(kind string)
}

// MainWindow renders LetsAssist's primary shell matching LetsAssist 1.0.0:
// persistent top dark chrome bar with Gear/Home circle button, persistent bottom LED status strip,
// two-column Home view ("Get help" | "Provide support"), and embedded two-pane Settings view.
type MainWindow struct {
	app     fyne.App
	win     fyne.Window
	theme   *uitheme.Theme
	cfg     config.AppSettings
	actions Actions

	mu              sync.Mutex
	deviceID        string
	password        string
	monitors        []media.MonitorInfo
	selectedMonitor int
	permMissing     bool
	elevNeeded      bool
	updateVersion   string
	statusMsg       string

	headerBtn     *widgets.HeaderCircleButton
	centerHolder  *fyne.Container
	homeView      fyne.CanvasObject
	settingsPanel *settings.Panel
	inSettings    bool

	idField     *widgets.ProminentField
	pwField     *widgets.ProminentField
	idLbl       *canvas.Text
	pwLbl       *canvas.Text
	copyLink    *widgets.UnderlineLink
	permBox     *fyne.Container
	targetField *widgets.RemoteTargetField
	connectBtn  *widgets.ActionButton

	elevBanner      *fyne.Container
	updateBanner    *fyne.Container
	updateBannerBtn *clickableBanner
	incomingActive  bool
	minimizePending bool
	closed          bool

	rvzLED     *widgets.StatusLED
	lanLED     *widgets.StatusLED
	statusText *canvas.Text
	shellRoot  fyne.CanvasObject
	tooltip    *fyne.Container

	unsubLang func()
}

func NewMainWindow(
	app fyne.App,
	thm *uitheme.Theme,
	cfg config.AppSettings,
	deviceID string,
	initialPassword string,
	actions Actions,
) *MainWindow {
	win := app.NewWindow(fmt.Sprintf("LetsAssist %s", version.Version))
	win.SetMaster()
	win.SetPadded(false)
	win.SetIcon(assets.AppIconResource)
	win.Resize(fyne.NewSize(692, 545))

	mw := &MainWindow{
		app:       app,
		win:       win,
		theme:     thm,
		cfg:       cfg,
		actions:   actions,
		deviceID:  deviceID,
		password:  initialPassword,
		statusMsg: i18n.T("Starting..."),
	}
	mw.buildUI()
	mw.unsubLang = i18n.OnLanguageChange(func(_ string) {
		fyne.Do(mw.rebuildOnLanguageChange)
	})
	win.SetOnClosed(func() {
		mw.closed = true
		if mw.actions.OnClosed != nil {
			mw.actions.OnClosed()
		}
		if mw.settingsPanel != nil {
			mw.settingsPanel.Close()
			mw.settingsPanel = nil
		}
		if mw.unsubLang != nil {
			mw.unsubLang()
		}
	})
	return mw
}

func (mw *MainWindow) Window() fyne.Window { return mw.win }
func (mw *MainWindow) ShowAndRun() {
	mw.win.Show()
	uitheme.ConfigureNativeWindow(mw.win)
	centerMainWindow(mw.win)
	mw.app.Run()
}

func (mw *MainWindow) SetCredentials(deviceID, password string) {
	mw.mu.Lock()
	mw.deviceID = deviceID
	mw.password = password
	mw.mu.Unlock()
	fyne.Do(func() {
		if mw.idField != nil {
			mw.idField.SetValue(deviceID)
		}
		if mw.pwField != nil {
			mw.pwField.SetValue(password)
		}
	})
}

func (mw *MainWindow) SetMonitors(monitors []media.MonitorInfo) {
	mw.mu.Lock()
	mw.monitors = append([]media.MonitorInfo(nil), monitors...)
	mw.selectedMonitor = media.RememberedMonitor(monitors, mw.cfg.DisplaySelection)
	mw.mu.Unlock()
}

func (mw *MainWindow) SetElevationBannerVisible(visible bool) {
	mw.mu.Lock()
	mw.elevNeeded = visible
	mw.mu.Unlock()
	fyne.Do(func() {
		if mw.closed {
			return
		}
		if mw.elevBanner != nil && mw.elevBanner.Hidden != !visible {
			mw.elevBanner.Hidden = !visible
			mw.elevBanner.Refresh()
			if mw.shellRoot != nil {
				mw.shellRoot.Refresh()
			}
		}
	})
}

func (mw *MainWindow) SetUpdateAvailable(ver string) {
	ver = strings.TrimSpace(ver)
	mw.mu.Lock()
	mw.updateVersion = ver
	mw.mu.Unlock()
	fyne.Do(func() {
		if mw.closed || mw.updateBanner == nil || mw.updateBannerBtn == nil {
			return
		}
		if ver == "" {
			if !mw.updateBanner.Hidden {
				mw.updateBanner.Hidden = true
				mw.updateBanner.Refresh()
				if mw.shellRoot != nil {
					mw.shellRoot.Refresh()
				}
			}
			return
		}
		mw.updateBannerBtn.SetText(i18n.Tf("LetsAssist %s is available. Click here to open the latest release on GitHub.", ver))
		mw.updateBanner.Hidden = false
		mw.updateBanner.Refresh()
		if mw.shellRoot != nil {
			mw.shellRoot.Refresh()
		}
	})
}

func (mw *MainWindow) SetPermissionsBannerVisible(visible bool) {
	mw.mu.Lock()
	changed := mw.permMissing != visible
	mw.permMissing = visible
	mw.mu.Unlock()
	if !changed {
		return
	}
	fyne.Do(func() {
		mw.syncHomePermissionsState()
	})
}

func (mw *MainWindow) syncHomePermissionsState() {
	mw.mu.Lock()
	missing := mw.permMissing
	mw.mu.Unlock()

	if mw.permBox == nil {
		return
	}
	mw.permBox.Hidden = !missing
	mw.idLbl.Hidden = missing
	mw.idField.Hidden = missing
	mw.pwLbl.Hidden = missing
	mw.pwField.Hidden = missing
	mw.copyLink.Hidden = missing
	if mw.homeView != nil {
		mw.homeView.Refresh()
	}
}

func (mw *MainWindow) SetIncomingSessionActive(active bool) {
	fyne.Do(func() {
		if mw.closed || mw.incomingActive == active {
			return
		}
		mw.incomingActive = active
		if active {
			mw.closeSettings()
		}
		mw.updateConnectButton()
		if active {
			mw.minimizeIncomingWindow()
		} else {
			mw.restoreIncomingWindow()
		}
	})
}

func (mw *MainWindow) updateConnectButton() {
	label := "Connect"
	if mw.incomingActive {
		label = "Disconnect"
	}
	mw.connectBtn.SetText(i18n.T(label))
	mw.connectBtn.SetDanger(mw.incomingActive)
}

func (mw *MainWindow) SetNetworkStatus(rvz LEDState, rvzHint string, lan LEDState, lanHint string, message string) {
	pal := mw.theme.ActivePalette()
	mw.mu.Lock()
	if message != "" {
		mw.statusMsg = message
	}
	shownText := mw.statusMsg
	mw.mu.Unlock()

	fyne.Do(func() {
		if mw.rvzLED != nil {
			mw.rvzLED.SetState(ledColor(pal, rvz), rvzHint)
		}
		if mw.lanLED != nil {
			mw.lanLED.SetState(ledColor(pal, lan), lanHint)
		}
		if mw.statusText != nil {
			mw.statusText.Text = shownText
			mw.statusText.Color = pal.ChromeText
			mw.statusText.Refresh()
		}
	})
}

func (mw *MainWindow) SetStatusMessage(message string) {
	if message == "" {
		return
	}
	pal := mw.theme.ActivePalette()
	mw.mu.Lock()
	mw.statusMsg = message
	shown := mw.statusMsg
	mw.mu.Unlock()
	fyne.Do(func() {
		if mw.statusText != nil {
			mw.statusText.Text = shown
			mw.statusText.Color = pal.ChromeText
			mw.statusText.Refresh()
		}
	})
}

func (mw *MainWindow) UpdateRecentTargets(targets []string) {
	mw.mu.Lock()
	mw.cfg.RecentTargets = append([]string(nil), targets...)
	mw.mu.Unlock()
	fyne.Do(func() {
		if mw.targetField != nil {
			mw.targetField.SetOptions(targets)
		}
	})
}

func ledColor(pal uitheme.Palette, st LEDState) color.NRGBA {
	switch st {
	case LEDOnline:
		return pal.LEDGreen
	case LEDConnecting:
		return pal.LEDAmber
	case LEDError:
		return pal.LEDRed
	default:
		return pal.LEDGray
	}
}

func (mw *MainWindow) buildUI() {
	pal := mw.theme.ActivePalette()
	mw.mu.Lock()
	elevNeeded := mw.elevNeeded
	updateVersion := mw.updateVersion
	statusMsg := mw.statusMsg
	mw.mu.Unlock()

	// Windows UAC elevation banner (#FFF7CD with #1E1E1E centered clickable label)
	mw.elevBanner = buildElevationBanner(
		pal,
		i18n.T("LetsAssist is running without administrator privileges. Click here to restart as administrator."),
		func() {
			if mw.actions.OnElevateWindows != nil {
				mw.actions.OnElevateWindows()
			}
		},
	)
	mw.elevBanner.Hidden = !elevNeeded

	// GitHub release update banner (parity with GuiReleaseUpdate.pas)
	updateText := ""
	if updateVersion != "" {
		updateText = i18n.Tf("LetsAssist %s is available. Click here to open the latest release on GitHub.", updateVersion)
	}
	mw.updateBannerBtn = newClickableBanner(updateText, func() {
		if mw.actions.OnOpenReleasePage != nil {
			mw.actions.OnOpenReleasePage()
		}
	})
	mw.updateBanner = container.NewStack(mw.updateBannerBtn)
	mw.updateBanner.Hidden = updateVersion == ""

	// Persistent Top Header Bar (56dp high, #121417 Chrome)
	mw.headerBtn = widgets.NewHeaderCircleButton(widgets.IconGear, func() {
		mw.hideTooltip()
		if mw.inSettings {
			mw.closeSettings()
		} else {
			mw.openSettings(false, 0)
		}
	})
	mw.headerBtn.OnHover = func(hovered bool) {
		if !hovered {
			mw.hideTooltip()
			return
		}
		hint := "Settings"
		if mw.inSettings {
			hint = "Main page"
		}
		mw.showTooltip(mw.headerBtn, i18n.T(hint), false)
	}
	headerInner := container.NewBorder(
		nil, nil, nil,
		container.NewHBox(container.NewCenter(mw.headerBtn), container.NewGridWrap(fyne.NewSize(14, 1), layout.NewSpacer())),
		layout.NewSpacer(),
	)
	headerBar := widgets.NewThemedBox("chrome", fyne.NewSize(100, 56), headerInner)
	topArea := container.New(flushVBoxLayout{}, mw.elevBanner, mw.updateBanner, headerBar)

	// Persistent Bottom Status Strip (32dp high, #121417 Chrome)
	mw.rvzLED = widgets.NewStatusLED(pal.LEDRed, 10, func(hovered bool, hint string) {
		mw.updateLEDTooltip(mw.rvzLED, hovered, hint)
	})
	mw.rvzLED.SetState(pal.LEDRed, i18n.T("Rendezvous: not reachable"))

	mw.lanLED = widgets.NewStatusLED(pal.LEDRed, 10, func(hovered bool, hint string) {
		mw.updateLEDTooltip(mw.lanLED, hovered, hint)
	})
	mw.lanLED.SetState(pal.LEDRed, i18n.T("LAN: no other LetsAssist peer available"))

	mw.statusText = canvas.NewText(statusMsg, pal.ChromeText)
	mw.statusText.TextSize = 13

	statusBar := widgets.NewThemedBox("chrome", fyne.NewSize(100, 32), newStatusStripContainer(mw.rvzLED, mw.lanLED, mw.statusText))

	// Home View
	mw.homeView = mw.buildHomeView()
	mw.syncHomePermissionsState()

	mw.centerHolder = container.NewStack(mw.homeView)
	mw.tooltip = container.NewWithoutLayout()
	mw.shellRoot = container.NewStack(
		container.NewBorder(topArea, statusBar, nil, nil, mw.centerHolder),
		mw.tooltip,
	)
	mw.win.SetContent(mw.shellRoot)
}

func (mw *MainWindow) updateLEDTooltip(led *widgets.StatusLED, hovered bool, hint string) {
	if hovered && hint != "" {
		mw.showTooltip(led, hint, true)
	} else {
		mw.hideTooltip()
	}
}

func (mw *MainWindow) showTooltip(anchor fyne.CanvasObject, text string, above bool) {
	if mw.closed {
		return
	}
	label := canvas.NewText(text, color.Black)
	label.TextSize = 13
	bg := canvas.NewRectangle(color.NRGBA{R: 0xFF, G: 0xFF, B: 0xE1, A: 0xFF})
	bg.StrokeColor = color.NRGBA{R: 0xB0, G: 0xA8, B: 0x7A, A: 0xFF}
	bg.StrokeWidth = 1
	bg.CornerRadius = 4
	tip := container.NewStack(bg, container.NewPadded(label))
	size := tip.MinSize()
	pos := mw.app.Driver().AbsolutePositionForObject(anchor)
	const gap = 5
	if above {
		pos.Y -= size.Height + gap
	} else {
		pos.Y += anchor.Size().Height + gap
	}
	available := mw.win.Canvas().Size()
	pos.X = max(0, min(pos.X, available.Width-size.Width))
	pos.Y = max(0, min(pos.Y, available.Height-size.Height))
	tip.Resize(size)
	tip.Move(pos)
	mw.tooltip.Objects = []fyne.CanvasObject{tip}
	mw.tooltip.Refresh()
}

func (mw *MainWindow) hideTooltip() {
	if mw.tooltip != nil && len(mw.tooltip.Objects) > 0 {
		mw.tooltip.Objects = nil
		mw.tooltip.Refresh()
	}
}

func (mw *MainWindow) buildHomeView() fyne.CanvasObject {
	pal := mw.theme.ActivePalette()

	mw.mu.Lock()
	deviceID := mw.deviceID
	password := mw.password
	recentTargets := append([]string(nil), mw.cfg.RecentTargets...)
	mw.mu.Unlock()

	receiveTitle := newThemedTitle(i18n.T("Get help"), 21)
	supportTitle := newThemedTitle(i18n.T("Provide support"), 21)

	mw.idLbl = canvas.NewText(i18n.T("ID"), pal.Text)
	mw.idLbl.TextSize = 13.5

	mw.idField = widgets.NewProminentField(deviceID, func() {
		mw.mu.Lock()
		curID := mw.deviceID
		mw.mu.Unlock()
		if mw.actions.OnCopyID != nil {
			mw.actions.OnCopyID(curID)
		}
	})

	mw.pwLbl = canvas.NewText(i18n.T(i18n.OneTimePassword), pal.Text)
	mw.pwLbl.TextSize = 13.5

	mw.pwField = widgets.NewProminentField(password, nil)

	mw.copyLink = widgets.NewUnderlineLink(i18n.T("Copy ID and password"), func() {
		mw.mu.Lock()
		curID, curPW := mw.deviceID, mw.password
		mw.mu.Unlock()
		if mw.actions.OnCopyDetails != nil {
			mw.actions.OnCopyDetails(curID, curPW)
		}
	})

	// macOS in-column ReceivePermissionsPanel (shown only when permissions are missing)
	var permSt settings.PermissionsState
	if mw.actions.GetPermissions != nil {
		permSt = mw.actions.GetPermissions()
	}
	permTitle := widget.NewLabelWithStyle(i18n.T("Permissions required"), fyne.TextAlignLeading, fyne.TextStyle{Bold: true})
	permDesc := widget.NewLabel(i18n.Tf(
		"LetsAssist needs %s, %s and %s to receive remote assistance on this Mac.",
		settings.AccessibilityPermissionTitle(permSt),
		i18n.T("Screen & System Audio Recording"),
		i18n.T("Full Disk Access"),
	))
	permDesc.Wrapping = fyne.TextWrapWord
	cfgPermBtn := widgets.NewActionButton(i18n.T("Configure permissions"), 200, 42, func() {
		mw.openSettings(true, 0)
	})
	mw.permBox = container.New(permissionsLayout{}, permTitle, permDesc, cfgPermBtn)
	mw.permBox.Hidden = true

	// Right column: Remote ID or address + Connect
	prevTarget := ""
	if mw.targetField != nil {
		prevTarget = mw.targetField.Text()
	}
	connectFn := func() {
		if mw.incomingActive {
			if mw.actions.OnDisconnectIncoming != nil {
				mw.actions.OnDisconnectIncoming()
			}
			return
		}
		raw := strings.TrimSpace(mw.targetField.Text())
		if raw != "" && mw.actions.OnConnectTarget != nil {
			mw.actions.OnConnectTarget(raw)
		}
	}
	mw.targetField = widgets.NewRemoteTargetField(
		mw.win,
		i18n.T("Remote ID or address"),
		recentTargets,
		func(_ string) {
			if !mw.incomingActive {
				connectFn()
			}
		},
	)
	if prevTarget != "" {
		mw.targetField.SetText(prevTarget)
	}

	mw.connectBtn = widgets.NewActionButton("", 200, 42, connectFn)
	mw.updateConnectButton()

	vDivider := widgets.NewThemedBox("divider", fyne.NewSize(1, 200), nil)

	cols := container.New(
		&homeColumnsLayout{mw: mw},
		receiveTitle,   // 0
		mw.idLbl,       // 1
		mw.idField,     // 2
		mw.pwLbl,       // 3
		mw.pwField,     // 4
		mw.copyLink,    // 5
		mw.permBox,     // 6
		vDivider,       // 7
		supportTitle,   // 8
		mw.targetField, // 9
		mw.connectBtn,  // 10
	)

	return widgets.NewThemedBox("surface", fyne.NewSize(640, 400), cols)
}

// permissionsLayout follows ReceivePermissionsPanel in the original MainForm.lfm.
// The message grows to fit translated text at the actual column width.
type permissionsLayout struct{}

func (permissionsLayout) Layout(objects []fyne.CanvasObject, size fyne.Size) {
	title, message, button := objects[0], objects[1], objects[2]
	titleHeight := max(float32(30), title.MinSize().Height)
	title.Move(fyne.NewPos(0, 0))
	title.Resize(fyne.NewSize(size.Width, titleHeight))

	messageY := titleHeight + 12
	message.Move(fyne.NewPos(0, messageY))
	message.Resize(fyne.NewSize(size.Width, 120))
	messageHeight := max(float32(120), message.MinSize().Height)
	message.Resize(fyne.NewSize(size.Width, messageHeight))

	button.Move(fyne.NewPos(0, messageY+messageHeight+12))
	button.Resize(fyne.NewSize(size.Width, button.MinSize().Height))
}

func (permissionsLayout) MinSize(objects []fyne.CanvasObject) fyne.Size {
	return fyne.NewSize(max(objects[0].MinSize().Width, objects[2].MinSize().Width),
		max(float32(30), objects[0].MinSize().Height)+24+
			max(float32(120), objects[1].MinSize().Height)+objects[2].MinSize().Height)
}

// homeColumnsLayout positions both Home columns with exact horizontal row alignment
// matching LetsAssist 1.0.0's HomePanel in MainForm.lfm.
type homeColumnsLayout struct {
	mw *MainWindow
}

func (l *homeColumnsLayout) Layout(objs []fyne.CanvasObject, sz fyne.Size) {
	if len(objs) < 11 {
		return
	}
	pal := l.mw.theme.ActivePalette()
	if t, ok := objs[1].(*canvas.Text); ok {
		t.Color = pal.Text
	}
	if t, ok := objs[3].(*canvas.Text); ok {
		t.Color = pal.Text
	}

	const (
		outerPad = float32(34)
		innerGap = float32(28)
		fieldH   = float32(42)
		blockH   = float32(236)
	)

	centerX := float32(math.Round(float64(sz.Width * 0.5)))
	leftW := float32(math.Max(180, float64(centerX-outerPad-innerGap)))
	rightX := centerX + 1 + innerGap
	rightW := float32(math.Max(180, float64(sz.Width-outerPad-rightX)))

	topY := float32(math.Round(math.Max(28, float64(sz.Height-blockH)*0.40)))

	// 0: Receive title ("Get help") & 8: Support title ("Provide support")
	tH := objs[0].MinSize().Height
	objs[0].Move(fyne.NewPos(outerPad, topY))
	objs[0].Resize(fyne.NewSize(leftW, tH))

	objs[8].Move(fyne.NewPos(rightX, topY))
	objs[8].Resize(fyne.NewSize(rightW, tH))

	// Row 1: ID label + ID field (left) <-> RemoteTargetField (right)
	row1FieldY := topY + 72
	idLblH := objs[1].MinSize().Height
	objs[1].Move(fyne.NewPos(outerPad, row1FieldY-idLblH-6))
	objs[1].Resize(fyne.NewSize(leftW, idLblH))

	objs[2].Move(fyne.NewPos(outerPad, row1FieldY))
	objs[2].Resize(fyne.NewSize(leftW, fieldH))

	objs[9].Move(fyne.NewPos(rightX, row1FieldY))
	objs[9].Resize(fyne.NewSize(rightW, fieldH))

	// Row 2: Password label + Password field (left) <-> Connect button (right)
	row2FieldY := row1FieldY + fieldH + 40
	pwLblH := objs[3].MinSize().Height
	objs[3].Move(fyne.NewPos(outerPad, row2FieldY-pwLblH-6))
	objs[3].Resize(fyne.NewSize(leftW, pwLblH))

	objs[4].Move(fyne.NewPos(outerPad, row2FieldY))
	objs[4].Resize(fyne.NewSize(leftW, fieldH))

	objs[10].Move(fyne.NewPos(rightX, row2FieldY))
	objs[10].Resize(fyne.NewSize(rightW, fieldH))

	// Row 3: Copy ID and password link
	linkSz := objs[5].MinSize()
	linkY := row2FieldY + fieldH + 16
	objs[5].Move(fyne.NewPos(outerPad, linkY))
	objs[5].Resize(linkSz)

	// macOS Permissions warning box in left column (when visible)
	permY := topY + tH + 14
	objs[6].Move(fyne.NewPos(outerPad, permY))
	objs[6].Resize(fyne.NewSize(leftW, (row2FieldY+fieldH)-permY))

	// 7: Center 1dp vertical divider spanning from top of titles to bottom of Copy link
	divBottom := linkY + linkSz.Height + 4
	objs[7].Move(fyne.NewPos(centerX, topY+3))
	objs[7].Resize(fyne.NewSize(1, divBottom-(topY+3)))
}

func (l *homeColumnsLayout) MinSize(_ []fyne.CanvasObject) fyne.Size {
	return fyne.NewSize(600, 340)
}

func (mw *MainWindow) openSettings(focusPermissions bool, pageIndex int) {
	if mw.inSettings && mw.settingsPanel != nil {
		if focusPermissions {
			mw.settingsPanel.SelectPermissionsTab()
		} else if pageIndex > 0 {
			mw.settingsPanel.SelectPageIndex(pageIndex)
		}
		return
	}
	mw.inSettings = true
	mw.headerBtn.SetIconKind(widgets.IconHome)

	applySaved := func(updated config.AppSettings) {
		mw.mu.Lock()
		mw.cfg = updated
		mw.mu.Unlock()
		mw.theme.SetMode(uitheme.ParseMode(string(updated.Theme)))
		uitheme.ApplyNativeAppearance(mw.theme.Mode())
		mw.app.Settings().SetTheme(mw.theme)
		if mw.shellRoot != nil {
			mw.shellRoot.Refresh()
		}
	}

	mw.mu.Lock()
	cfgSnap := mw.cfg
	mw.mu.Unlock()
	sp := settings.NewPanel(cfgSnap, settings.Callbacks{
		ScreenChosenByPortal: mw.actions.ScreenChosenByPortal,
		OnSave: func(updated config.AppSettings) error {
			if mw.actions.OnSaveSettings != nil {
				if err := mw.actions.OnSaveSettings(updated); err != nil {
					return err
				}
			}
			applySaved(updated)
			return nil
		},
		OnSaveProxy: func(updated config.AppSettings) error {
			if mw.actions.OnSaveProxy != nil {
				if err := mw.actions.OnSaveProxy(updated); err != nil {
					return err
				}
			} else if mw.actions.OnSaveSettings != nil {
				if err := mw.actions.OnSaveSettings(updated); err != nil {
					return err
				}
			}
			applySaved(updated)
			return nil
		},
		OnSaveRelays: func(updated config.AppSettings) error {
			if mw.actions.OnSaveRelays != nil {
				if err := mw.actions.OnSaveRelays(updated); err != nil {
					return err
				}
			} else if mw.actions.OnSaveSettings != nil {
				if err := mw.actions.OnSaveSettings(updated); err != nil {
					return err
				}
			}
			applySaved(updated)
			return nil
		},
		OnSaveError: func(err error) { dialog.ShowError(err, mw.win) },
		OnBack:      mw.closeSettings,
		OnSelectCaptureMonitor: func(idx int) {
			mw.mu.Lock()
			mw.selectedMonitor = idx
			mw.mu.Unlock()
			if mw.actions.OnSelectCaptureMonitor != nil {
				mw.actions.OnSelectCaptureMonitor(idx)
			}
		},
		GetMonitors: func() []media.MonitorInfo {
			mw.mu.Lock()
			defer mw.mu.Unlock()
			return append([]media.MonitorInfo(nil), mw.monitors...)
		},
		GetSelectedMonitor: func() int {
			mw.mu.Lock()
			defer mw.mu.Unlock()
			return mw.selectedMonitor
		},
		OnOpenDiagnostics:  mw.actions.OnOpenDiagnostics,
		OnOpenLogFolder:    mw.actions.OnOpenLogFolder,
		OnRelaunchApp:      mw.actions.OnRelaunchApp,
		GetOverlayStatus:   mw.actions.GetOverlayStatus,
		GetPermissions:     mw.actions.GetPermissions,
		OpenPermissionPane: mw.actions.OpenPermissionPane,
	})
	mw.settingsPanel = sp
	if focusPermissions {
		sp.SelectPermissionsTab()
	} else if pageIndex > 0 {
		sp.SelectPageIndex(pageIndex)
	}
	mw.centerHolder.Objects = []fyne.CanvasObject{sp.Root()}
	mw.centerHolder.Refresh()
}

func (mw *MainWindow) closeSettings() {
	if !mw.inSettings {
		return
	}
	if mw.settingsPanel != nil {
		mw.settingsPanel.Close()
		mw.settingsPanel = nil
	}
	mw.inSettings = false
	mw.headerBtn.SetIconKind(widgets.IconGear)
	mw.syncHomePermissionsState()
	mw.centerHolder.Objects = []fyne.CanvasObject{mw.homeView}
	mw.centerHolder.Refresh()
}

func (mw *MainWindow) rebuildOnLanguageChange() {
	wasSettings := mw.inSettings
	prevPage := 0
	if mw.settingsPanel != nil {
		prevPage = mw.settingsPanel.SelectedPageIndex()
		mw.settingsPanel.Close()
		mw.settingsPanel = nil
	}
	mw.inSettings = false
	mw.buildUI()
	if wasSettings {
		mw.openSettings(false, prevPage)
	}
}

// themedTitle renders a bold heading that updates its text color dynamically when theme changes.
type themedTitle struct {
	widget.BaseWidget
	text string
	size float32
}

func newThemedTitle(text string, size float32) *themedTitle {
	t := &themedTitle{text: text, size: size}
	t.ExtendBaseWidget(t)
	return t
}

type themedTitleRenderer struct {
	w   *themedTitle
	txt *canvas.Text
}

func (t *themedTitle) CreateRenderer() fyne.WidgetRenderer {
	txt := canvas.NewText(t.text, uitheme.CurrentPalette().Text)
	txt.TextSize = t.size
	txt.TextStyle = fyne.TextStyle{Bold: true}
	return &themedTitleRenderer{w: t, txt: txt}
}

func (r *themedTitleRenderer) Layout(sz fyne.Size) { r.txt.Resize(sz) }
func (r *themedTitleRenderer) MinSize() fyne.Size  { return r.txt.MinSize() }
func (r *themedTitleRenderer) Refresh() {
	r.txt.Text = r.w.text
	r.txt.Color = uitheme.CurrentPalette().Text
	r.txt.Refresh()
}
func (r *themedTitleRenderer) Objects() []fyne.CanvasObject { return []fyne.CanvasObject{r.txt} }
func (r *themedTitleRenderer) Destroy()                     {}

// flushVBoxLayout stacks visible items vertically with zero gap between them.
type flushVBoxLayout struct{}

func (flushVBoxLayout) Layout(objs []fyne.CanvasObject, sz fyne.Size) {
	var y float32
	for _, obj := range objs {
		if !obj.Visible() {
			continue
		}
		h := obj.MinSize().Height
		obj.Move(fyne.NewPos(0, y))
		obj.Resize(fyne.NewSize(sz.Width, h))
		y += h
	}
}

func (flushVBoxLayout) MinSize(objs []fyne.CanvasObject) fyne.Size {
	var w, h float32
	for _, obj := range objs {
		if !obj.Visible() {
			continue
		}
		ms := obj.MinSize()
		w = max(w, ms.Width)
		h += ms.Height
	}
	return fyne.NewSize(w, h)
}

// newStatusStripContainer lays out the two 10dp LEDs + status label identically to StatusPanel in MainForm.lfm.
type statusStripLayout struct{}

func (statusStripLayout) Layout(objs []fyne.CanvasObject, sz fyne.Size) {
	if len(objs) < 3 {
		return
	}
	d := float32(10)
	yLED := (sz.Height - d) / 2
	objs[0].Move(fyne.NewPos(10, yLED))
	objs[0].Resize(fyne.NewSize(d, d))

	objs[1].Move(fyne.NewPos(26, yLED))
	objs[1].Resize(fyne.NewSize(d, d))

	th := objs[2].MinSize().Height
	objs[2].Move(fyne.NewPos(44, (sz.Height-th)/2))
	objs[2].Resize(fyne.NewSize(float32(math.Max(0, float64(sz.Width-54))), th))
}

func (statusStripLayout) MinSize(_ []fyne.CanvasObject) fyne.Size {
	return fyne.NewSize(200, 32)
}

func newStatusStripContainer(rvzLED, lanLED, statusTxt fyne.CanvasObject) *fyne.Container {
	return container.New(statusStripLayout{}, rvzLED, lanLED, statusTxt)
}

type clickableBanner struct {
	widget.BaseWidget
	text  string
	onTap func()
}

func newClickableBanner(text string, onTap func()) *clickableBanner {
	b := &clickableBanner{text: text, onTap: onTap}
	b.ExtendBaseWidget(b)
	return b
}

func (b *clickableBanner) SetText(text string) {
	b.text = text
	b.Refresh()
}

func (b *clickableBanner) Cursor() desktop.Cursor { return desktop.PointerCursor }
func (b *clickableBanner) Tapped(*fyne.PointEvent) {
	if b.onTap != nil {
		b.onTap()
	}
}

type clickableBannerRenderer struct {
	b       *clickableBanner
	bg      *canvas.Rectangle
	txt     *canvas.Text
	content *fyne.Container
}

func (b *clickableBanner) CreateRenderer() fyne.WidgetRenderer {
	pal := uitheme.CurrentPalette()
	bg := canvas.NewRectangle(pal.WarnBg)
	txt := canvas.NewText(b.text, pal.WarnFg)
	txt.Alignment = fyne.TextAlignCenter
	txt.TextSize = 13
	content := container.NewStack(bg, container.NewPadded(txt))
	return &clickableBannerRenderer{b: b, bg: bg, txt: txt, content: content}
}

func (r *clickableBannerRenderer) Layout(sz fyne.Size) { r.content.Resize(sz) }
func (r *clickableBannerRenderer) MinSize() fyne.Size  { return r.content.MinSize() }
func (r *clickableBannerRenderer) Refresh() {
	pal := uitheme.CurrentPalette()
	r.bg.FillColor = pal.WarnBg
	r.bg.Refresh()
	r.txt.Text = r.b.text
	r.txt.Color = pal.WarnFg
	r.txt.Refresh()
}
func (r *clickableBannerRenderer) Objects() []fyne.CanvasObject { return []fyne.CanvasObject{r.content} }
func (r *clickableBannerRenderer) Destroy()                     {}

func buildElevationBanner(_ uitheme.Palette, text string, onTap func()) *fyne.Container {
	return container.NewStack(newClickableBanner(text, onTap))
}
