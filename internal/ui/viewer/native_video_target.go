package viewer

import (
	"bytes"
	"image"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/driver/software"
	"fyne.io/fyne/v2/widget"
)

// NativeVideoTarget exposes the video rectangle and existing Fyne UI to a
// platform presenter. Both callbacks run on the GUI thread.
type NativeVideoTarget struct {
	FrameReady func(width, height int)
	UseNative  func(bool)
	Area       func() (fyne.Window, NativeVideoArea)
	Toolbar    func() *NativeToolbarOverlay
}

type NativeVideoRect struct {
	Position fyne.Position
	Size     fyne.Size
}

// NativeToolbarOverlay is a complete popup image, positioned in the window's
// client coordinates. A presenter can keep the video surface intact beneath it.
type NativeToolbarOverlay struct {
	NativeVideoRect
	Pixels *image.NRGBA
}

// NativeCursorOverlay uses coordinates relative to the video viewport.
type NativeCursorOverlay struct {
	NativeVideoRect
	Pixels *image.NRGBA
}

type NativeVideoArea struct {
	Viewport    NativeVideoRect
	Cutouts     [3]NativeVideoRect // toolbar, toolbar tab, session monitor
	Cursor      NativeCursorOverlay
	UseSoftware bool
}

type toolbarOverlayCache struct {
	popup    *widget.PopUpMenu
	menus    [2]NativeVideoRect
	deadline time.Time
	frame    *NativeToolbarOverlay
}

func (r *RemoteSessionWindow) nativeVideoArea() (fyne.Window, NativeVideoArea) {
	var area NativeVideoArea
	if r.win == nil || r.closed {
		return nil, area
	}
	canvas := r.win.Canvas()
	scale := canvas.Scale()
	position := r.app.Driver().AbsolutePositionForObject(r.video)
	offset, size := r.video.viewportBounds(r.video.Size())
	area.Viewport = NativeVideoRect{scaledPosition(position.Add(offset), scale), scaledSize(size, scale)}
	for i, object := range r.nativeVideoCutoutObjects() {
		if object.Visible() {
			p := object.Position()
			if i < 2 {
				p = p.Add(r.toolbar.Position())
			}
			// These controls and the video share the same stack origin.
			area.Cutouts[i] = NativeVideoRect{scaledPosition(p.Subtract(offset), scale), scaledSize(object.Size(), scale)}
		}
	}
	if r.video.followViaOverlay && r.video.cursorCanvas.Visible() && !r.video.cursorCanvas.Size().IsZero() {
		if pixels, ok := r.video.cursorCanvas.Image.(*image.NRGBA); ok {
			pos := r.video.cursorCanvas.Position().Subtract(offset)
			area.Cursor = NativeCursorOverlay{
				NativeVideoRect: NativeVideoRect{scaledPosition(pos, scale), scaledSize(r.video.cursorCanvas.Size(), scale)},
				Pixels:          pixels,
			}
		}
	}
	// Wayland can composite the cursor in the native presenter. Other Fyne
	// overlays are composed by the software presenter as before.
	overlays := canvas.Overlays().List()
	area.UseSoftware = (len(overlays) != 0 && !r.onlyToolbarOverlay(overlays)) ||
		(r.video.cursorCanvas.Visible() && area.Cursor.Pixels == nil)
	return r.win, area
}

func (r *RemoteSessionWindow) onlyToolbarOverlay(overlays []fyne.CanvasObject) bool {
	return len(overlays) == 1 && overlays[0] == r.toolbarPopupOverlay && r.toolbarPopup != nil
}

func (r *RemoteSessionWindow) nativeToolbarOverlay() *NativeToolbarOverlay {
	cache := &r.toolbarOverlayCache
	if r.win == nil || r.closed || !r.onlyToolbarOverlay(r.win.Canvas().Overlays().List()) {
		*cache = toolbarOverlayCache{}
		return nil
	}
	canvas := r.win.Canvas()
	popup := r.toolbarPopup
	pos := r.toolbarPopupOverlay.Position().Add(popup.Position())
	menus := [2]NativeVideoRect{{Position: pos, Size: popup.Size()}}
	for _, row := range popup.Items {
		if item, ok := row.(interface{ Child() *widget.Menu }); ok {
			if child := item.Child(); child != nil && child.Visible() {
				menus[1] = NativeVideoRect{Position: pos.Add(child.Position()), Size: child.Size()}
				break
			}
		}
	}
	left, top := pos.X, pos.Y
	right, bottom := left+popup.Size().Width, top+popup.Size().Height
	if child := menus[1]; !child.Size.IsZero() {
		left, top = min(left, child.Position.X), min(top, child.Position.Y)
		right = max(right, child.Position.X+child.Size.Width)
		bottom = max(bottom, child.Position.Y+child.Size.Height)
	}
	origin := fyne.NewPos(max(0, left), max(0, top))
	size := fyne.NewSize(min(right, canvas.Size().Width)-origin.X, min(bottom, canvas.Size().Height)-origin.Y)
	if size.IsZero() || size.Width < 0 || size.Height < 0 {
		return nil
	}
	scale := canvas.Scale()
	rect := NativeVideoRect{scaledPosition(origin, scale), scaledSize(size, scale)}
	pixelX, _ := canvas.PixelCoordinateForPosition(fyne.NewPos(128, 0))
	pixelScale := float32(pixelX) / 128
	if pixelScale <= 0 {
		pixelScale = scale
	}
	now := time.Now()
	frame := cache.frame
	if cache.popup == popup && cache.menus == menus && frame != nil && frame.NativeVideoRect == rect && now.Before(cache.deadline) {
		return frame
	}

	// Paint only the popup tree into a transparent image. An offset container
	// leaves the live widgets in place for Fyne's hit testing and keyboard focus.
	offset := container.NewWithoutLayout(popup)
	offset.Move(r.toolbarPopupOverlay.Position().Subtract(origin))
	surface := software.NewTransparentCanvas()
	surface.SetPadded(false)
	surface.SetScale(pixelScale)
	surface.SetContent(container.NewWithoutLayout(offset))
	surface.Resize(size)
	pixels := surface.Capture().(*image.NRGBA)

	cache.popup, cache.menus, cache.deadline = popup, menus, now.Add(time.Second/30)
	if frame == nil || frame.NativeVideoRect != rect || frame.Pixels.Bounds() != pixels.Bounds() || !bytes.Equal(frame.Pixels.Pix, pixels.Pix) {
		frame = &NativeToolbarOverlay{NativeVideoRect: rect, Pixels: pixels}
	}
	cache.frame = frame
	return frame
}

func (r *RemoteSessionWindow) nativeVideoCutoutObjects() [3]fyne.CanvasObject {
	return [3]fyne.CanvasObject{r.toolbar.Objects[0], r.toolbar.Objects[len(r.toolbar.Objects)-1], r.monitor}
}

func scaledPosition(pos fyne.Position, scale float32) fyne.Position {
	return fyne.NewPos(pos.X*scale, pos.Y*scale)
}

func scaledSize(size fyne.Size, scale float32) fyne.Size {
	return fyne.NewSize(size.Width*scale, size.Height*scale)
}
