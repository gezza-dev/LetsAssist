package viewer

import (
	"math"
	"runtime"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

type pointerWarp struct {
	position fyne.Position
	expires  time.Time
}

func (w *RemoteVideoWidget) setReplicatedPointer(position *fyne.Position) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if position != nil && w.replicatedPointer != nil {
		// X11 and Windows can deliver an older warp's motion after a newer
		// position has already been set. Keep a short, bounded record.
		copy(w.recentPointerWarps[:], w.recentPointerWarps[1:])
		w.recentPointerWarps[len(w.recentPointerWarps)-1] = pointerWarp{
			position: *w.replicatedPointer,
			expires:  time.Now().Add(150 * time.Millisecond),
		}
	}
	w.replicatedPointer = position
}

func (r *RemoteSessionWindow) configurePointerReplication() {
	if runtime.GOOS == "linux" {
		if window, ok := r.win.(driver.NativeWindow); ok {
			window.RunNative(func(ctx any) {
				_, r.video.followViaOverlay = ctx.(driver.WaylandWindowContext)
			})
		}
	}
}

func (r *RemoteSessionWindow) cursorIsReplicated() bool {
	if r.closed || r.win == nil || !r.video.ControlActive() {
		return false
	}
	r.video.mu.Lock()
	target := r.video.replicatedPointer
	r.video.mu.Unlock()
	if target == nil {
		return false
	}
	// Fyne chooses the cursor before dispatching the hover event. Use the
	// live pointer so a real local move restores the control's cursor at once.
	current, ok := r.nativePointer(r.win, nil)
	return ok && sameReplicatedPosition(current.Subtract(r.app.Driver().AbsolutePositionForObject(r.video)), *target)
}

func (r *RemoteSessionWindow) forwardNativePointerMotion(point fyne.Position, button protocol.MouseButton, at time.Time) {
	if r.closed || r.win == nil || !r.video.ControlActive() {
		return
	}
	canvas := r.win.Canvas()
	scale := canvas.Scale()
	if canvas.Overlays().Top() != nil || scale <= 0 {
		return
	}
	if button != protocol.MouseButtonNone && !r.video.remoteButtonHeld(button) {
		return // The drag started on a local control, such as the monitor.
	}

	point = fyne.NewPos(point.X/scale, point.Y/scale)
	driver := r.app.Driver()
	// Match Fyne's input path: movement reaches the video through the monitor,
	// while the toolbar remains a local control.
	for _, object := range r.toolbarSurfaces() {
		if object.Visible() && positionInObject(point.Subtract(driver.AbsolutePositionForObject(object)), object.Size()) {
			return
		}
	}
	position := point.Subtract(driver.AbsolutePositionForObject(r.video))
	if positionInObject(position, r.video.Size()) {
		r.video.pointerMoved(position, at)
	}
}

func (w *RemoteVideoWidget) shouldFollowRemoteCursor(cursor protocol.RemoteCursorState, now time.Time) bool {
	if !w.ControlActive() {
		return false
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	if !w.cursorState.Visible || cursor.NormX != w.cursorState.NormX || cursor.NormY != w.cursorState.NormY ||
		len(w.heldButtons) != 0 || now.Sub(w.lastLocalPointer) < 300*time.Millisecond {
		return false
	}
	// Cursor messages carry no input origin. Ignore feedback at the last
	// transmitted position even after the grace period has elapsed.
	dx, dy := int(cursor.NormX)-int(w.lastNormX), int(cursor.NormY)-int(w.lastNormY)
	return !w.haveSentMove || dx < -64 || dx > 64 || dy < -64 || dy > 64
}

func (r *RemoteSessionWindow) followRemoteCursor(cursor protocol.RemoteCursorState) {
	if r.closed || r.win == nil || r.waiting.Visible() {
		return
	}
	follow := r.video.shouldFollowRemoteCursor(cursor, time.Now())
	if r.video.followViaOverlay {
		r.video.showFollowedCursor = follow
		return
	}
	if !follow || r.win.Canvas().Overlays().Top() != nil {
		return
	}
	r.followNativeCursor(cursor)
}

func (r *RemoteSessionWindow) followNativeCursor(cursor protocol.RemoteCursorState) {
	current, ok := r.nativePointer(r.win, nil)
	if !ok {
		return
	}
	driver := r.app.Driver()
	videoOrigin := driver.AbsolutePositionForObject(r.video)
	offset, size := r.video.viewportBounds(r.video.Size())
	origin := videoOrigin.Add(offset)
	if size.Width <= 1 || size.Height <= 1 || !positionInObject(current.Subtract(origin), size) {
		return
	}
	target, ok := remotePointerTarget(cursor, origin, size, r.win.Canvas().Scale())
	if !ok || !positionInObject(target.Subtract(videoOrigin), r.video.Size()) {
		return
	}
	for _, object := range r.nativeVideoCutoutObjects() {
		if !object.Visible() {
			continue
		}
		pos := driver.AbsolutePositionForObject(object)
		// Preserve local interaction with the controls while allowing a pointer
		// already moved by replication to continue across them.
		if positionInObject(current.Subtract(pos), object.Size()) && r.video.noteLocalPointerMotion(current.Subtract(videoOrigin), false) {
			return
		}
	}
	if current == target {
		return
	}
	relative := target.Subtract(videoOrigin)
	r.video.setReplicatedPointer(&relative)
	if _, ok := r.nativePointer(r.win, &target); !ok {
		r.video.setReplicatedPointer(nil)
	}
}

func remotePointerTarget(cursor protocol.RemoteCursorState, origin fyne.Position, size fyne.Size, scale float32) (fyne.Position, bool) {
	if scale <= 0 {
		return fyne.Position{}, false
	}
	// Keep the target inside the viewport after native rounding. AppKit can
	// reject the exact upper edge of the content on the next position read.
	left := math.Floor(float64(origin.X*scale)) + 1
	top := math.Floor(float64(origin.Y*scale)) + 1
	right := math.Ceil(float64((origin.X+size.Width)*scale)) - 1
	bottom := math.Ceil(float64((origin.Y+size.Height)*scale)) - 1
	if left > right || top > bottom {
		return fyne.Position{}, false
	}
	x := float64((origin.X + float32(cursor.NormX)*(size.Width-1)/65535) * scale)
	y := float64((origin.Y + float32(cursor.NormY)*(size.Height-1)/65535) * scale)
	return fyne.NewPos(float32(min(right, max(left, x)))/scale, float32(min(bottom, max(top, y)))/scale), true
}

func positionInObject(position fyne.Position, size fyne.Size) bool {
	return position.X >= 0 && position.Y >= 0 && position.X < size.Width && position.Y < size.Height
}
