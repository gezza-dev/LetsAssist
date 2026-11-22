package viewer

import (
	"fmt"
	"strings"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	"github.com/LetsAssistProject/letsassist/internal/ui/theme"
)

const (
	monitorPadding       = 12
	monitorDragThreshold = 4
)

var monitorRowLabels = [...]string{"FPS", "Bitrate", "Encoder", "Decoder", "Internet Transport",
	"Rendezvous", "Proxy Assisted", "Proxy Technician"}

// SessionMonitorSample contains video-only counters and the negotiated session labels.
type SessionMonitorSample struct {
	At                                                                      time.Time
	VideoBytes, FramesPresented                                             uint64
	Encoder, Decoder, Transport, Rendezvous, ProxyAssisted, ProxyTechnician string
}

type sessionMonitor struct {
	widget.BaseWidget

	viewer      *RemoteSessionWindow
	background  *canvas.Rectangle
	left, right [len(monitorRowLabels)]*canvas.Text
	objects     []fyne.CanvasObject

	enabled                  bool
	last, sample             SessionMonitorSample
	haveVideo                bool
	moved, dragging          bool
	pressed, forwardClick    bool
	positionRatio            fyne.Position
	remoteTopInset           float32
	dragOrigin, dragPosition fyne.Position
	paintVersion             uint64
}

func newSessionMonitor(viewer *RemoteSessionWindow, enabled bool) *sessionMonitor {
	m := &sessionMonitor{viewer: viewer, enabled: enabled}
	m.ExtendBaseWidget(m)
	m.background = canvas.NewRectangle(theme.SessionOverlayBackground)
	m.objects = []fyne.CanvasObject{m.background}
	for i := range monitorRowLabels {
		left := canvas.NewText("", theme.SessionOverlayText)
		right := canvas.NewText("", theme.SessionOverlayText)
		left.Alignment = fyne.TextAlignTrailing
		left.TextSize, right.TextSize = 13, 13
		m.left[i], m.right[i] = left, right
		m.objects = append(m.objects, left, right)
	}
	m.updateText()
	m.Hide()
	return m
}

type sessionMonitorRenderer struct{ monitor *sessionMonitor }

func (m *sessionMonitor) CreateRenderer() fyne.WidgetRenderer {
	return &sessionMonitorRenderer{m}
}

func (r *sessionMonitorRenderer) Objects() []fyne.CanvasObject { return r.monitor.objects }
func (*sessionMonitorRenderer) Destroy()                       {}
func (r *sessionMonitorRenderer) Refresh() {
	r.Layout(r.monitor.Size())
	canvas.Refresh(r.monitor)
}
func (r *sessionMonitorRenderer) MinSize() fyne.Size {
	leftWidth, rightWidth, rowHeight := r.monitor.measure()
	return fyne.NewSize(leftWidth+rightWidth+3*monitorPadding, float32(len(monitorRowLabels))*rowHeight+2*monitorPadding)
}

func (r *sessionMonitorRenderer) Layout(size fyne.Size) {
	m := r.monitor
	m.background.Resize(size)
	leftWidth, _, rowHeight := m.measure()
	rightLeft := leftWidth + 2*monitorPadding
	for i := range m.left {
		y := monitorPadding + float32(i)*rowHeight
		m.left[i].Move(fyne.NewPos(monitorPadding, y))
		m.left[i].Resize(fyne.NewSize(leftWidth, rowHeight))
		m.right[i].Move(fyne.NewPos(rightLeft, y))
		m.right[i].Resize(fyne.NewSize(max(0, size.Width-rightLeft-monitorPadding), rowHeight))
	}
}

func (m *sessionMonitor) measure() (leftWidth, rightWidth, rowHeight float32) {
	measure := func(text string) fyne.Size { return fyne.MeasureText(text, 13, fyne.TextStyle{}) }
	rightWidth = measure("999.99 Mbps").Width
	for i := range m.left {
		n, v := measure(m.left[i].Text), measure(m.right[i].Text)
		leftWidth, rightWidth = max(leftWidth, n.Width), max(rightWidth, v.Width)
		rowHeight = max(rowHeight, n.Height, v.Height)
	}
	return
}

type sessionMonitorLayout struct{ monitor *sessionMonitor }

func (l sessionMonitorLayout) Layout(_ []fyne.CanvasObject, _ fyne.Size) { l.monitor.reposition() }
func (sessionMonitorLayout) MinSize(_ []fyne.CanvasObject) fyne.Size     { return fyne.Size{} }

func (m *sessionMonitor) displayBounds() (fyne.Position, fyne.Size) {
	pos, size := m.viewer.video.visibleViewportBounds(m.viewer.video.Size())
	inset := size.Height * m.remoteTopInset
	pos.Y += inset
	size.Height -= inset
	return pos, size
}

func (m *sessionMonitor) reposition() {
	if !m.enabled || !m.haveVideo {
		m.Hide()
		m.DragEnd()
		return
	}
	pos, bounds := m.displayBounds()
	content := m.MinSize()
	size := fyne.NewSize(min(content.Width, bounds.Width), min(content.Height, bounds.Height))
	xRange, yRange := bounds.Width-size.Width, bounds.Height-size.Height
	x, y := max(0, xRange-monitorPadding), float32(monitorPadding)
	if m.viewer.toolbarLayout.expanded {
		tab := m.viewer.toolbar.Objects[len(m.viewer.toolbar.Objects)-1]
		y = max(y, tab.Position().Y+monitorPadding-pos.Y)
	}
	if m.moved {
		x, y = xRange*m.positionRatio.X, yRange*m.positionRatio.Y
	}
	m.Move(pos.AddXY(x, min(y, yRange)))
	m.Resize(size)
	m.Show()
}

func (m *sessionMonitor) setEnabled(enabled bool) {
	m.enabled = enabled
	m.last, m.sample = SessionMonitorSample{}, SessionMonitorSample{}
	m.updateText()
	m.reposition()
}

func (m *sessionMonitor) updateText() {
	rates := [2]string{"--", "-- Mbps"}
	elapsed := m.sample.At.Sub(m.last.At).Seconds()
	if !m.last.At.IsZero() && elapsed > 0 && m.sample.FramesPresented >= m.last.FramesPresented && m.sample.VideoBytes >= m.last.VideoBytes {
		rates[0] = fmt.Sprintf("%.1f", float64(m.sample.FramesPresented-m.last.FramesPresented)/elapsed)
		rates[1] = fmt.Sprintf("%.2f Mbps", float64(m.sample.VideoBytes-m.last.VideoBytes)*8/(elapsed*1_000_000))
	}
	values := [...]string{rates[0], rates[1], m.sample.Encoder, m.sample.Decoder,
		i18n.T(m.sample.Transport), m.sample.Rendezvous, i18n.T(m.sample.ProxyAssisted), i18n.T(m.sample.ProxyTechnician)}
	labels := strings.Split(i18n.T(strings.Join(monitorRowLabels[:], "\n")), "\n")
	if len(labels) != len(monitorRowLabels) {
		labels = monitorRowLabels[:]
	}
	for i, label := range labels {
		if monitorRowLabels[i] == "Rendezvous" {
			label = monitorRowLabels[i]
		}
		m.left[i].Text = label
		m.right[i].Text = values[i]
		if strings.TrimSpace(values[i]) == "" {
			m.right[i].Text = "--"
		}
		m.left[i].Refresh()
		m.right[i].Refresh()
	}
	m.paintVersion++
	m.Refresh()
}

func (r *RemoteSessionWindow) UpdateSessionMonitor(sample SessionMonitorSample) {
	fyne.Do(func() {
		if r.closed || r.monitor == nil {
			return
		}
		m := r.monitor
		m.haveVideo = sample.FramesPresented != 0
		if m.enabled {
			m.last, m.sample = m.sample, sample
			m.updateText()
		}
		m.reposition()
		if m.enabled && r.win != nil {
			// The Metal renderer doesn't request Fyne redraws with each frame.
			// Invalidate the owning canvas even when the monitor has just appeared.
			r.win.Canvas().Refresh(m)
		}
	})
}

func (m *sessionMonitor) Cursor() desktop.Cursor {
	if m.viewer.cursorIsReplicated() {
		return desktop.DefaultCursor
	}
	return desktop.CrosshairCursor
}
func (m *sessionMonitor) MouseDown(e *desktop.MouseEvent) {
	if e == nil {
		return
	}
	video := m.viewer.video
	videoOrigin := m.viewer.app.Driver().AbsolutePositionForObject(video)
	if e.Button == desktop.MouseButtonPrimary {
		m.pressed = true
		m.dragging = false
		m.forwardClick = video.ControlActive()
		m.dragOrigin = e.AbsolutePosition
		m.dragPosition = m.Position()
		video.noteLocalPointerMotion(m.dragOrigin.Subtract(videoOrigin), false)
		return
	}
	ev := *e
	ev.Position = e.AbsolutePosition.Subtract(videoOrigin)
	video.MouseDown(&ev)
}

func (m *sessionMonitor) MouseUp(e *desktop.MouseEvent) {
	video := m.viewer.video
	videoOrigin := m.viewer.app.Driver().AbsolutePositionForObject(video)
	if e.Button != desktop.MouseButtonPrimary || !m.pressed {
		if button, ok := mapFyneMouseButton(e.Button); ok && video.remoteButtonHeld(button) {
			// Fyne delivers the release to the control under the pointer.
			ev := *e
			ev.Position = e.AbsolutePosition.Subtract(videoOrigin)
			video.MouseUp(&ev)
		}
		return
	}
	click := m.forwardClick && !m.dragging && !m.pastDragThreshold(e.AbsolutePosition)
	m.DragEnd()
	if click {
		ev := *e
		ev.AbsolutePosition = m.dragOrigin
		ev.Position = m.dragOrigin.Subtract(videoOrigin)
		// Replay each click on release so two clicks keep their original
		// cadence, and dragging the panel never presses the remote button.
		video.MouseDown(&ev)
		video.MouseUp(&ev)
	}
}

func (m *sessionMonitor) DragEnd() {
	m.pressed, m.dragging, m.forwardClick = false, false, false
}

func (m *sessionMonitor) pastDragThreshold(position fyne.Position) bool {
	delta := position.Subtract(m.dragOrigin)
	return delta.X > monitorDragThreshold || delta.X < -monitorDragThreshold ||
		delta.Y > monitorDragThreshold || delta.Y < -monitorDragThreshold
}

func (m *sessionMonitor) Dragged(e *fyne.DragEvent) {
	if !m.pressed {
		return
	}
	if !m.dragging {
		if !m.pastDragThreshold(e.AbsolutePosition) {
			return
		}
		m.viewer.video.releaseAllHeldInputs()
		m.dragging = true
	}
	pos, bounds := m.displayBounds()
	delta := e.AbsolutePosition.Subtract(m.dragOrigin)
	target := m.dragPosition.Add(delta).Subtract(pos)
	maxX, maxY := bounds.Width-m.Size().Width, bounds.Height-m.Size().Height
	if maxX > 0 {
		m.positionRatio.X = min(1, max(0, target.X/maxX))
	}
	if maxY > 0 {
		m.positionRatio.Y = min(1, max(0, target.Y/maxY))
	}
	m.moved = true
	m.reposition()
}
