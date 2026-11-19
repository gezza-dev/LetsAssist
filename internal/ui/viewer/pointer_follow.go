package viewer

import (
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
	current, ok := viewerPointer(r.win, nil)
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
	target := origin.AddXY(
		float32(cursor.NormX)*(size.Width-1)/65535,
		float32(cursor.NormY)*(size.Height-1)/65535,
	)
	for _, object := range r.nativeVideoCutoutObjects() {
		if !object.Visible() {
			continue
		}
		pos := driver.AbsolutePositionForObject(object)
		if positionInObject(current.Subtract(pos), object.Size()) || positionInObject(target.Subtract(pos), object.Size()) {
			return
		}
	}
	if sameReplicatedPosition(current, target) {
		return
	}
	relative := target.Subtract(videoOrigin)
	r.video.setReplicatedPointer(&relative)
	if _, ok := viewerPointer(r.win, &target); !ok {
		r.video.setReplicatedPointer(nil)
	}
}

func positionInObject(position fyne.Position, size fyne.Size) bool {
	return position.X >= 0 && position.Y >= 0 && position.X < size.Width && position.Y < size.Height
}
