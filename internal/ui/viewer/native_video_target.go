package viewer

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/theme"
	"fyne.io/fyne/v2/widget"
)

// NativeVideoTarget exposes the video rectangle and existing Fyne UI to a
// platform presenter. Both callbacks run on the GUI thread.
type NativeVideoTarget struct {
	FrameReady func(width, height int)
	UseNative  func(bool)
	Area       func() (fyne.Window, NativeVideoArea)
}

type NativeVideoRect struct {
	Position fyne.Position
	Size     fyne.Size
}

type NativeVideoMenuRect struct {
	NativeVideoRect
	Radius float32
}

type NativeVideoArea struct {
	Viewport    NativeVideoRect
	Cutouts     [3]NativeVideoRect     // toolbar, toolbar tab, session monitor
	ToolbarMenu [2]NativeVideoMenuRect // popup and its visible submenu
	UseSoftware bool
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
	overlays := canvas.Overlays().List()
	if len(overlays) == 1 && overlays[0] == r.toolbarPopupOverlay && r.toolbarPopup != nil {
		// The pop-up has a full-canvas input overlay, but only its menu and
		// active submenu paint an opaque surface.
		popup := r.toolbarPopup
		origin := position.Add(offset)
		menuRect := func(menu *widget.Menu, absolute fyne.Position) NativeVideoMenuRect {
			return NativeVideoMenuRect{
				NativeVideoRect: NativeVideoRect{scaledPosition(absolute.Subtract(origin), scale), scaledSize(menu.Size(), scale)},
				Radius:          menu.Theme().Size(theme.SizeNameMenuRadius) * scale,
			}
		}
		// The overlay positions its menu directly, even before Fyne has
		// registered the popup in the canvas renderer cache.
		popupPos := overlays[0].Position().Add(popup.Position())
		area.ToolbarMenu[0] = menuRect(popup.Menu, popupPos)
		for _, row := range popup.Items {
			if item, ok := row.(interface{ Child() *widget.Menu }); ok {
				if child := item.Child(); child != nil && child.Visible() {
					area.ToolbarMenu[1] = menuRect(child, popupPos.Add(child.Position()))
					break
				}
			}
		}
		overlays = nil
	}
	// Modal overlays and the replicated cursor require Fyne's normal compositing.
	area.UseSoftware = len(overlays) != 0 || r.video.cursorCanvas.Visible()
	return r.win, area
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
