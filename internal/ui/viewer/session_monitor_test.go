package viewer

import (
	"testing"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/test"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
)

func TestSessionMonitorRatesAndPlacement(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	var saved bool
	r := NewRemoteSessionWindow(app, "Remote", false, RemoteSessionActions{
		OnToggleMonitor: func(enabled bool) error { saved = enabled; return nil },
	})
	defer r.Close()
	r.content.Resize(fyne.NewSize(1000, 600))
	r.actionsMenu().Items[1].Action()
	m := r.monitor
	if !saved || m.Visible() || !r.actionsMenu().Items[1].Checked {
		t.Fatal("monitor should be enabled and checked, then wait for the first video frame")
	}
	then := time.Now()
	r.UpdateSessionMonitor(SessionMonitorSample{
		At: then, VideoBytes: 15, FramesPresented: 1, Encoder: "H.265 hw", Decoder: "H.265 sw",
		Transport: "Tailcat", Rendezvous: "Nostr", ProxyAssisted: "NO", ProxyTechnician: "YES",
	})
	if !m.Visible() || m.right[0].Text != "--" || m.right[3].Text != "H.265 sw" || m.right[5].Text != "Nostr" {
		t.Fatal("first sample should initialise the monitor without inventing rates")
	}
	initial := m.Position()
	r.setToolbarExpanded(true)
	if m.Position().Y <= initial.Y {
		t.Fatal("initial position should leave space for the expanded toolbar")
	}
	r.UpdateSessionMonitor(SessionMonitorSample{At: then.Add(time.Second), VideoBytes: 125015, FramesPresented: 31})
	if m.right[0].Text != "30.0" || m.right[1].Text != "1.00 Mbps" {
		t.Fatalf("unexpected rates %q, %q", m.right[0].Text, m.right[1].Text)
	}
	start := m.Position().AddXY(10, 10)
	m.MouseDown(&desktop.MouseEvent{PointEvent: fyne.PointEvent{AbsolutePosition: start}, Button: desktop.MouseButtonPrimary})
	m.Dragged(&fyne.DragEvent{PointEvent: fyne.PointEvent{AbsolutePosition: fyne.NewPos(-50, 1000)}})
	m.DragEnd()
	bounds, size := m.displayBounds()
	if m.Position().X != bounds.X || m.Position().Y+m.Size().Height != bounds.Y+size.Height {
		t.Fatal("drag should be clamped to the displayed desktop")
	}
	r.actionsMenu().Items[1].Action()
	if saved || m.Visible() || m.right[0].Text != "--" {
		t.Fatal("hiding must persist the preference and reset the sample")
	}
}

func TestSessionMonitorForwardsClicksWithoutForwardingDrags(t *testing.T) {
	app := test.NewTempApp(t)
	var events []protocol.RemoteInputEvent
	r := NewRemoteSessionWindow(app, "Remote", true, RemoteSessionActions{
		OnSendInput: func(event protocol.RemoteInputEvent) { events = append(events, event) },
	})
	defer r.Close()
	r.ShowWithoutVideo(fyne.NewSize(1000, 700))
	r.video.SetRemoteDimensions(1920, 1080)
	r.SetControlGranted(true)
	r.UpdateSessionMonitor(SessionMonitorSample{At: time.Now(), FramesPresented: 1})

	m := r.monitor
	start := app.Driver().AbsolutePositionForObject(m).AddXY(10, 10)
	eventAt := func(at fyne.Position) *desktop.MouseEvent {
		return &desktop.MouseEvent{PointEvent: fyne.PointEvent{AbsolutePosition: at}, Button: desktop.MouseButtonPrimary}
	}
	press := eventAt(start)
	release := eventAt(start.AddXY(2, 1))
	previousWarp := start.Subtract(app.Driver().AbsolutePositionForObject(r.video)).AddXY(-20, 0)
	r.video.setReplicatedPointer(&previousWarp)
	m.MouseDown(press)
	if len(events) != 0 {
		t.Fatal("remote press sent before deciding whether this is a drag")
	}
	m.MouseUp(release)
	m.MouseDown(press)
	m.MouseUp(release)
	nx, ny, _ := r.video.mapToNormalized(start.Subtract(app.Driver().AbsolutePositionForObject(r.video)))
	if len(events) != 5 || events[0].Kind != protocol.InputKindMouseMove ||
		events[0].NormX != nx || events[0].NormY != ny {
		t.Fatalf("expected movement to the click position and two clicks, got %+v", events)
	}
	for i, event := range events[1:] {
		action := protocol.InputActionPress
		if i%2 == 1 {
			action = protocol.InputActionRelease
		}
		if event.Kind != protocol.InputKindMouseButton || event.Button != protocol.MouseButtonLeft || event.Action != action {
			t.Fatalf("double-click event %d = %+v", i, event)
		}
	}

	events = nil
	before := m.Position()
	dragTo := start.AddXY(-80, 40)
	m.MouseDown(press)
	m.Dragged(&fyne.DragEvent{PointEvent: fyne.PointEvent{AbsolutePosition: dragTo}})
	m.MouseUp(eventAt(dragTo))
	if len(events) != 0 || m.Position() == before {
		t.Fatalf("expected a local drag without remote input, got %v", events)
	}

	r.SetControlGranted(false)
	m.MouseDown(press)
	m.MouseUp(release)
	if len(events) != 0 {
		t.Fatal("monitor forwarded a click without remote control")
	}
}

func TestNativePointerMotionCrossesSessionMonitor(t *testing.T) {
	app := test.NewTempApp(t)
	var events []protocol.RemoteInputEvent
	r := NewRemoteSessionWindow(app, "Remote", true, RemoteSessionActions{
		OnSendInput: func(event protocol.RemoteInputEvent) { events = append(events, event) },
	})
	defer r.Close()
	r.onVideoFrame(1920, 1080)
	r.win.Resize(fyne.NewSize(960, 540))
	r.SetControlGranted(true)
	r.UpdateSessionMonitor(SessionMonitorSample{At: time.Now(), FramesPresented: 1})

	driver := app.Driver()
	monitor := r.monitor
	monitorPos := driver.AbsolutePositionForObject(monitor)
	videoPos := driver.AbsolutePositionForObject(r.video)
	inside := monitorPos.AddXY(10, 10)
	outside := monitorPos.AddXY(-20, 10)
	button := protocol.MouseButtonLeft
	at := time.Now()
	scale := r.win.Canvas().Scale()
	hover := func(point fyne.Position, button protocol.MouseButton) {
		at = at.Add(20 * time.Millisecond)
		r.forwardNativePointerMotion(scaledPosition(point, scale), button, at)
	}
	click := func(point fyne.Position) *desktop.MouseEvent {
		return &desktop.MouseEvent{PointEvent: fyne.PointEvent{AbsolutePosition: point, Position: point.Subtract(videoPos)}, Button: desktop.MouseButtonPrimary}
	}
	x, y, _ := r.video.mapToNormalized(inside.Subtract(videoPos))
	hover(inside, protocol.MouseButtonNone)
	if len(events) != 1 || events[0].NormX != x || events[0].NormY != y {
		t.Fatalf("hover over monitor did not reach the peer: %+v", events)
	}

	events = nil
	monitor.MouseDown(click(inside))
	hover(inside.AddXY(8, 0), button)
	if len(events) != 0 {
		t.Fatalf("drag started on monitor sent peer input: %+v", events)
	}
	monitor.DragEnd()

	r.video.MouseDown(click(outside))
	hover(inside, button)
	monitor.MouseUp(click(inside))
	if len(events) != 4 || events[2].Kind != protocol.InputKindMouseMove || events[2].NormX != x || events[2].NormY != y ||
		events[3].Action != protocol.InputActionRelease || r.video.remoteButtonHeld(button) {
		t.Fatalf("drag did not reach the peer and release over the monitor: %+v", events)
	}
}

func TestSessionMonitorLANLabelsInFrench(t *testing.T) {
	app := test.NewTempApp(t)
	t.Cleanup(func() { i18n.SetLanguage("en") })
	i18n.SetLanguage("fr")
	r := NewRemoteSessionWindow(app, "Remote", true, RemoteSessionActions{})
	defer r.Close()
	r.UpdateSessionMonitor(SessionMonitorSample{
		At: time.Now(), FramesPresented: 1, Transport: "Not used", Rendezvous: "LAN",
	})
	for i, name := range monitorRowLabels {
		switch name {
		case "Internet Transport":
			if v := r.monitor.right[i].Text; v != "Non utilisé" {
				t.Errorf("Internet Transport value = %q", v)
			}
		case "Rendezvous":
			if label, value := r.monitor.left[i].Text, r.monitor.right[i].Text; label != "Rendezvous" || value != "LAN" {
				t.Errorf("LAN route: %q = %q", label, value)
			}
		}
	}
}

func TestNativeMonitorOverlayContainsPaintedPanel(t *testing.T) {
	app := test.NewTempApp(t)
	r := NewRemoteSessionWindow(app, "Remote", true, RemoteSessionActions{})
	defer r.Close()
	r.onVideoFrame(1920, 1080)
	r.win.Resize(fyne.NewSize(960, 540))

	if got := r.nativeMonitorOverlay(); got != nil {
		t.Fatalf("monitor overlay should stay hidden before the first video sample: %+v", got)
	}
	then := time.Now()
	r.UpdateSessionMonitor(SessionMonitorSample{
		At: then, VideoBytes: 15, FramesPresented: 1, Encoder: "H.265 hw", Decoder: "H.265 hw",
		Transport: "Tailcat", Rendezvous: "Nostr",
	})
	first := r.nativeMonitorOverlay()
	if first == nil || first.Pixels == nil || first.Size.IsZero() {
		t.Fatalf("missing painted session monitor overlay: %+v", first)
	}
	bg := first.Pixels.NRGBAAt(2, 2)
	if bg.R > 64 || bg.G > 64 || bg.B > 64 || bg.A < 180 {
		t.Fatalf("session monitor background was not painted: %v", bg)
	}
	if got := r.nativeMonitorOverlay(); got != first {
		t.Fatal("an unchanged session monitor should reuse its painted frame")
	}
	r.UpdateSessionMonitor(SessionMonitorSample{
		At: then.Add(time.Second), VideoBytes: 125015, FramesPresented: 31, Encoder: "H.265 hw", Decoder: "H.265 hw",
	})
	if got := r.nativeMonitorOverlay(); got == first || got == nil {
		t.Fatal("updated monitor metrics should repaint the overlay frame")
	}
}
