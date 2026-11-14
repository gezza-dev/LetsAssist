package viewer

import (
	"fmt"
	"image/color"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/assets"
	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
)

// HUDMetrics supplies live telemetry to the Session Monitor HUD overlay.
type HUDMetrics struct {
	CodecLabel     string
	Width          int
	Height         int
	DecodedFPS     float64
	DisplayedFPS   float64
	BitrateMbps    float64
	RTT            time.Duration
	PacketLossPct  float64
	PathSummary    string
}

// RemoteSessionActions connects RemoteSessionWindow controls to the active session.
type RemoteSessionActions struct {
	OnSendInput          func(ev protocol.RemoteInputEvent)
	OnToggleControl      func(enable bool)
	OnSelectQuality      func(preset media.QualityPreset)
	OnSelectCodecProfile func(profile protocol.VideoCodecProfile)
	OnSelectMonitor      func(index int)
	OnToggleWallpaper    func(hide bool)
	OnOpenFiles          func()
	OnOpenDiagnostics    func()
	OnDisconnect         func()
}

// RemoteSessionWindow hosts the RemoteVideoWidget, collapsible top floating toolbar,
// and optional Session Monitor HUD overlay.
type RemoteSessionWindow struct {
	win        fyne.Window
	video      *RemoteVideoWidget
	presenter  media.VideoPresenter
	actions    RemoteSessionActions

	toolbarBox  *fyne.Container
	collapseBtn *widget.Button
	collapsed   bool

	controlBtn  *widget.Button
	qualitySel  *widget.Select
	codecSel    *widget.Select
	hudCard     *fyne.Container
	hudLabel    *widget.Label
	hudVisible  bool
	fullscreen  bool
	unsubLang   func()
}

func NewRemoteSessionWindow(
	app fyne.App,
	peerTitle string,
	showHUDByDefault bool,
	actions RemoteSessionActions,
) *RemoteSessionWindow {
	if peerTitle == "" {
		peerTitle = "LetsAssist"
	}
	win := app.NewWindow(peerTitle)
	win.SetIcon(assets.AppIconResource)
	win.Resize(fyne.NewSize(1280, 760))

	vw := NewRemoteVideoWidget(actions.OnSendInput)
	pres := NewFyneSIMDVideoPresenter(vw.VideoCanvas())

	r := &RemoteSessionWindow{
		win:        win,
		video:      vw,
		presenter:  pres,
		actions:    actions,
		hudVisible: showHUDByDefault,
	}
	r.buildUI()
	r.unsubLang = i18n.OnLanguageChange(func(_ string) {
		fyne.Do(r.refreshLabels)
	})
	win.SetOnClosed(func() {
		if r.unsubLang != nil {
			r.unsubLang()
		}
		if r.presenter != nil {
			r.presenter.Close()
		}
		if actions.OnDisconnect != nil {
			actions.OnDisconnect()
		}
	})
	return r
}

func (r *RemoteSessionWindow) Window() fyne.Window            { return r.win }
func (r *RemoteSessionWindow) VideoWidget() *RemoteVideoWidget { return r.video }
func (r *RemoteSessionWindow) Presenter() media.VideoPresenter { return r.presenter }

// WrapPresenter wraps the current Stage 1 presenter with a Stage 2 GPU presenter without closing
// the underlying Stage 1 fallback presenter.
func (r *RemoteSessionWindow) WrapPresenter(wrap func(fallback media.VideoPresenter) media.VideoPresenter) {
	if wrap == nil || r.presenter == nil {
		return
	}
	if next := wrap(r.presenter); next != nil {
		r.presenter = next
	}
}

// SetPresenter replaces the current presenter with an unrelated presenter instance.
func (r *RemoteSessionWindow) SetPresenter(p media.VideoPresenter) {
	if p == nil || p == r.presenter {
		return
	}
	if gp, ok := p.(*GLInteropVideoPresenter); ok && gp.fallback == r.presenter {
		r.presenter = p
		return
	}
	old := r.presenter
	r.presenter = p
	if old != nil {
		old.Close()
	}
}

func (r *RemoteSessionWindow) Show() {
	r.win.Show()
	r.win.Canvas().Focus(r.video)
}

func (r *RemoteSessionWindow) Close() {
	r.win.Close()
}

func (r *RemoteSessionWindow) SetControlGranted(granted bool) {
	r.video.SetControlActive(granted)
	fyne.Do(func() {
		if granted {
			r.controlBtn.SetText(i18n.T("Remote control: ON"))
			r.controlBtn.Importance = widget.HighImportance
		} else {
			r.controlBtn.SetText(i18n.T("Request control"))
			r.controlBtn.Importance = widget.MediumImportance
		}
		r.controlBtn.Refresh()
	})
}

func (r *RemoteSessionWindow) UpdateHUD(m HUDMetrics) {
	if !r.hudVisible {
		return
	}
	text := fmt.Sprintf(
		"%s  |  %dx%d\nFPS: %.1f dec / %.1f disp  |  %.2f Mbps\nRTT: %v  |  Loss: %.2f%%  |  %s",
		m.CodecLabel, m.Width, m.Height,
		m.DecodedFPS, m.DisplayedFPS, m.BitrateMbps,
		m.RTT.Round(time.Millisecond), m.PacketLossPct, m.PathSummary,
	)
	fyne.Do(func() {
		r.hudLabel.SetText(text)
	})
}

func (r *RemoteSessionWindow) buildUI() {
	r.controlBtn = widget.NewButtonWithIcon(i18n.T("Request control"), assets.ToolbarControlResource, func() {
		next := !r.video.ControlActive()
		if r.actions.OnToggleControl != nil {
			r.actions.OnToggleControl(next)
		}
	})

	qualityItems := []string{"Balanced", "High quality", "Data saver"}
	r.qualitySel = widget.NewSelect(qualityItems, func(sel string) {
		if r.actions.OnSelectQuality == nil {
			return
		}
		switch sel {
		case "High quality":
			r.actions.OnSelectQuality(media.QualityHigh)
		case "Data saver":
			r.actions.OnSelectQuality(media.QualityDataSaver)
		default:
			r.actions.OnSelectQuality(media.QualityBalanced)
		}
	})
	r.qualitySel.Selected = "Balanced"

	codecItems := []string{"Auto", "H.264 (HW)", "H.264 (SW)", "HEVC (HW)"}
	r.codecSel = widget.NewSelect(codecItems, func(sel string) {
		if r.actions.OnSelectCodecProfile == nil {
			return
		}
		switch sel {
		case "H.264 (HW)":
			r.actions.OnSelectCodecProfile(protocol.CodecProfileH264Hardware)
		case "H.264 (SW)":
			r.actions.OnSelectCodecProfile(protocol.CodecProfileH264Software)
		case "HEVC (HW)":
			r.actions.OnSelectCodecProfile(protocol.CodecProfileHEVCHardware)
		}
	})
	r.codecSel.Selected = "Auto"

	filesBtn := widget.NewButtonWithIcon(i18n.T("Files"), assets.ToolbarFilesResource, func() {
		if r.actions.OnOpenFiles != nil {
			r.actions.OnOpenFiles()
		}
	})

	hudToggleBtn := widget.NewButtonWithIcon("HUD", assets.ToolbarDisplayResource, func() {
		r.hudVisible = !r.hudVisible
		r.hudCard.Hidden = !r.hudVisible
		r.hudCard.Refresh()
	})

	diagBtn := widget.NewButton(i18n.T("Diagnostics"), func() {
		if r.actions.OnOpenDiagnostics != nil {
			r.actions.OnOpenDiagnostics()
		}
	})

	fsBtn := widget.NewButtonWithIcon("", assets.ToolbarFullscreenResource, func() {
		r.fullscreen = !r.fullscreen
		r.win.SetFullScreen(r.fullscreen)
	})

	discBtn := widget.NewButtonWithIcon(i18n.T("Disconnect"), assets.ToolbarDisconnectResource, func() {
		r.Close()
	})
	discBtn.Importance = widget.DangerImportance

	r.collapseBtn = widget.NewButton("▲", func() {
		r.collapsed = !r.collapsed
		r.toolbarBox.Hidden = r.collapsed
		if r.collapsed {
			r.collapseBtn.SetText("▼")
		} else {
			r.collapseBtn.SetText("▲")
		}
		r.toolbarBox.Refresh()
	})

	barBg := canvas.NewRectangle(color.NRGBA{R: 0x22, G: 0x25, B: 0x2A, A: 0xEB})
	barBg.CornerRadius = 6
	barRow := container.NewHBox(
		r.controlBtn,
		r.qualitySel,
		r.codecSel,
		filesBtn,
		hudToggleBtn,
		diagBtn,
		fsBtn,
		discBtn,
	)
	r.toolbarBox = container.NewStack(barBg, container.NewPadded(barRow))

	topOverlay := container.NewVBox(
		container.NewCenter(container.NewHBox(r.toolbarBox, r.collapseBtn)),
	)

	// Session Monitor HUD in top-right corner
	hudBg := canvas.NewRectangle(color.NRGBA{R: 0x12, G: 0x14, B: 0x17, A: 0xDC})
	hudBg.CornerRadius = 6
	r.hudLabel = widget.NewLabel("Codec: H.264  |  --x--\nFPS: --  |  -- Mbps\nRTT: --")
	r.hudLabel.TextStyle = fyne.TextStyle{Monospace: true}
	r.hudCard = container.NewStack(hudBg, container.NewPadded(r.hudLabel))
	r.hudCard.Hidden = !r.hudVisible

	hudAligned := container.NewBorder(
		container.NewBorder(nil, nil, nil, container.NewPadded(r.hudCard)),
		nil, nil, nil,
	)

	overlay := container.NewBorder(topOverlay, nil, nil, nil, hudAligned)
	root := container.NewStack(r.video, overlay)
	r.win.SetContent(root)
}

func (r *RemoteSessionWindow) refreshLabels() {
	if r.video.ControlActive() {
		r.controlBtn.SetText(i18n.T("Remote control: ON"))
	} else {
		r.controlBtn.SetText(i18n.T("Request control"))
	}
}
