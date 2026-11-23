package viewer

import (
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/layout"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/assets"
	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	uitheme "github.com/LetsAssistProject/letsassist/internal/ui/theme"
)

// RemoteSessionActions connects RemoteSessionWindow controls to the active session.
type RemoteSessionActions struct {
	OnSendInput          func(ev protocol.RemoteInputEvent)
	OnSelectQuality      func(preset media.QualityPreset)
	OnSelectCodecProfile func(profile protocol.VideoCodecProfile)
	OnScreenResolution   func(string) bool
	OnToggleWallpaper    func(hide bool)
	OnOpenFiles          func()
	OnToggleMonitor      func(bool) error
	OnDisconnect         func()
}

// RemoteSessionWindow hosts the RemoteVideoWidget, collapsible top floating toolbar,
// and optional Session Monitor HUD overlay.
type RemoteSessionWindow struct {
	app       fyne.App
	peerTitle string
	win       fyne.Window
	content   fyne.CanvasObject
	workArea  fyne.Size
	closed    bool
	videoWait *time.Timer
	waiting   *widget.Label
	video     *RemoteVideoWidget
	presenter media.VideoPresenter
	actions   RemoteSessionActions

	toolbar                *fyne.Container
	toolbarLayout          *remoteToolbarLayout
	toolbarButtons         []*remoteToolbarButton
	toolbarPopup           *widget.PopUpMenu
	toolbarPopupOverlay    fyne.CanvasObject
	toolbarOverlayCache    toolbarOverlayCache
	toolbarBarCache        toolbarBarCache
	monitorOverlayCache    monitorOverlayCache
	capabilities           protocol.Capabilities
	codecProfiles          []protocol.VideoCodecProfile
	codecProfile           protocol.VideoCodecProfile
	quality                media.QualityPreset
	wallpaperHidden        bool
	resolution             protocol.ResolutionMessage
	defaultResolution      protocol.ResolutionMode
	resolutionSequence     uint32
	resolutionRetries      int
	resolutionPendingUntil time.Time

	monitor           *sessionMonitor
	fullscreen        bool
	windowedSize      fyne.Size
	windowedPosX      int
	windowedPosY      int
	hasWindowedPos    bool
	fullscreenTimers  []*time.Timer
	edgeScrollStop    chan struct{}
	unsubLang         func()
	stopPointerMotion func()
	stopGLFWHooks     func()
	nativePointer     func(fyne.Window, *fyne.Position) (fyne.Position, bool)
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

	vw := NewRemoteVideoWidget(actions.OnSendInput)
	pres := NewFyneSIMDVideoPresenter(vw.VideoCanvas())

	r := &RemoteSessionWindow{
		app:           app,
		peerTitle:     peerTitle,
		video:         vw,
		presenter:     pres,
		actions:       actions,
		quality:       media.QualityHigh,
		nativePointer: viewerPointer,
	}
	r.buildUI(showHUDByDefault)
	r.video.toggleFullscreen = r.toggleFullscreen
	r.video.exitFullscreen = func() bool {
		if r.win != nil && r.win.FullScreen() {
			r.toggleFullscreen()
			return true
		}
		return false
	}
	r.video.followRemoteCursor = r.followRemoteCursor
	r.video.onViewportChanged = r.onViewportChanged
	pres.onFrame = r.onVideoFrame
	return r
}

func (r *RemoteSessionWindow) createWindow() {
	win := r.app.NewWindow(r.peerTitle)
	r.win = win
	r.video.windowCanvas = win.Canvas()
	win.SetIcon(assets.AppIconResource)
	win.SetContent(r.content)
	win.SetPadded(false)
	win.Canvas().SetOnTypedKey(func(e *fyne.KeyEvent) {
		if e.Name == fyne.KeyF11 {
			r.toggleFullscreen()
		}
	})
	r.unsubLang = i18n.OnLanguageChange(func(_ string) {
		fyne.Do(r.refreshLabels)
	})
	win.SetOnClosed(r.closeResources)
}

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
		if native, ok := next.(interface{ BindVideoTarget(NativeVideoTarget) }); ok {
			native.BindVideoTarget(NativeVideoTarget{
				FrameReady: r.onVideoFrame,
				UseNative: func(active bool) {
					if active {
						r.video.videoCanvas.Hide()
					} else {
						r.video.videoCanvas.Show()
					}
				},
				Area:       r.nativeVideoArea,
				Toolbar:    r.nativeToolbarOverlay,
				ToolbarBar: r.nativeToolbarBar,
				Monitor:    r.nativeMonitorOverlay,
			})
		}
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

// WaitForVideo keeps the viewer hidden until the first frame can set its
// geometry. After a stalled startup the viewer is still available to disconnect.
func (r *RemoteSessionWindow) WaitForVideo(workArea fyne.Size) {
	r.workArea = workArea
	r.videoWait = time.AfterFunc(15*time.Second, func() {
		fyne.Do(func() { r.show(1920, 1080) })
	})
}

func (r *RemoteSessionWindow) ShowWithoutVideo(workArea fyne.Size) {
	r.workArea = workArea
	r.waiting.SetText(i18n.T("Remote screen unavailable"))
	r.show(1920, 1080)
}

func (r *RemoteSessionWindow) onVideoFrame(width, height int) {
	if r.closed {
		return
	}
	if r.video.SetRemoteDimensions(width, height) {
		r.monitor.reposition()
	}
	r.waiting.Hide()
	r.show(width, height)
}

func (r *RemoteSessionWindow) show(width, height int) {
	if r.closed || r.win != nil {
		return
	}
	if r.videoWait != nil {
		r.videoWait.Stop()
	}
	r.createWindow()
	r.win.Resize(initialViewerSize(r.workArea, width, height))
	r.win.CenterOnScreen()
	r.win.Show()
	uitheme.ConfigureNativeWindow(r.win)
	r.configurePointerReplication()
	r.stopPointerMotion = trackNativePointerMotion(r)
	refreshCursor, resetCursor, stopGLFW := installViewerGLFWHooks(r)
	r.video.mu.Lock()
	r.video.refreshNativeCursor = refreshCursor
	r.video.resetNativeCursor = resetCursor
	r.video.mu.Unlock()
	r.stopGLFWHooks = stopGLFW
	r.win.Canvas().Focus(r.video)
}

func initialViewerSize(workArea fyne.Size, width, height int) fyne.Size {
	limit := fyne.NewSize(1280, 720)
	if workArea.Width > 0 && workArea.Height > 0 {
		limit = fyne.NewSize(workArea.Width*0.90, workArea.Height*0.80)
	}
	scale := min(limit.Width/float32(width), limit.Height/float32(height))
	return fyne.NewSize(float32(width)*scale, float32(height)*scale)
}

func (r *RemoteSessionWindow) ShowFileTransferError(err error) {
	if !r.closed && r.win != nil {
		dialog.ShowError(err, r.win)
	}
}

func (r *RemoteSessionWindow) Close() {
	if r.win != nil {
		r.win.Close()
	} else {
		r.closeResources()
	}
}

func (r *RemoteSessionWindow) closeResources() {
	if r.closed {
		return
	}
	r.closed = true
	if r.stopPointerMotion != nil {
		r.stopPointerMotion()
	}
	if r.stopGLFWHooks != nil {
		r.stopGLFWHooks()
		r.stopGLFWHooks = nil
	}
	r.video.mu.Lock()
	r.video.refreshNativeCursor = nil
	r.video.resetNativeCursor = nil
	r.video.mu.Unlock()
	if r.videoWait != nil {
		r.videoWait.Stop()
	}
	r.stopFullscreenTimers()
	r.stopEdgeScroll()
	if r.unsubLang != nil {
		r.unsubLang()
	}
	r.presenter.Close()
	if r.actions.OnDisconnect != nil {
		r.actions.OnDisconnect()
	}
}

func (r *RemoteSessionWindow) SetControlGranted(granted bool) {
	r.video.SetControlActive(granted)
	if granted {
		fyne.Do(func() { r.requestResolution(0) })
	}
}

func (r *RemoteSessionWindow) onViewportChanged() {
	if r.closed {
		return
	}
	if r.monitor != nil {
		r.monitor.reposition()
	}
	if sched, ok := r.presenter.(interface{ ScheduleLayout() }); ok {
		sched.ScheduleLayout()
	}
}

func (r *RemoteSessionWindow) setActualSize(enabled bool) {
	if r.closed {
		return
	}
	r.video.SetActualSize(enabled)
	if enabled {
		r.startEdgeScroll()
	} else {
		r.stopEdgeScroll()
	}
}

func (r *RemoteSessionWindow) startEdgeScroll() {
	if r.closed || r.edgeScrollStop != nil {
		return
	}
	stop := make(chan struct{})
	r.edgeScrollStop = stop
	go func() {
		ticker := time.NewTicker(edgeScrollInterval)
		defer ticker.Stop()
		last := time.Now()
		for {
			select {
			case <-stop:
				return
			case now := <-ticker.C:
				dt := float32(now.Sub(last).Seconds())
				last = now
				if dt > 0.1 {
					dt = 0.1
				}
				fyne.Do(func() {
					if r.closed || r.edgeScrollStop != stop {
						return
					}
					allow := r.toolbarPopup == nil && (r.monitor == nil || !r.monitor.dragging)
					r.video.stepEdgeScroll(dt, allow)
				})
			}
		}
	}()
}

func (r *RemoteSessionWindow) stopEdgeScroll() {
	if r.edgeScrollStop != nil {
		close(r.edgeScrollStop)
		r.edgeScrollStop = nil
	}
}

func (r *RemoteSessionWindow) buildUI(showMonitor bool) {
	toolbar := r.buildToolbar()
	r.monitor = newSessionMonitor(r, showMonitor)
	overlay := container.New(sessionMonitorLayout{r.monitor}, r.monitor)
	r.waiting = widget.NewLabel(i18n.T("Waiting for the remote screen..."))
	r.content = container.NewStack(r.video, container.New(layout.NewCenterLayout(), r.waiting), overlay, toolbar)
}
