package viewer

import (
	"bytes"
	"image"
	"runtime"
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
	ToolbarBar func() *NativeToolbarOverlay
	Monitor    func() *NativeToolbarOverlay
}

type NativeVideoRect struct {
	Position fyne.Position
	Size     fyne.Size
}

// NativeToolbarOverlay is a complete toolbar or popup image, positioned in
// client coordinates so a presenter can keep the video surface intact beneath it.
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

type toolbarBarCache struct {
	version     uint64
	pixelScale  float32
	toolbarSize fyne.Size
	frame       *NativeToolbarOverlay
}

type monitorOverlayCache struct {
	version     uint64
	pixelScale  float32
	monitorSize fyne.Size
	frame       *NativeToolbarOverlay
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
	if (r.video.followViaOverlay || runtime.GOOS == "linux" || runtime.GOOS == "windows") && r.video.cursorCanvas.Visible() && !r.video.cursorCanvas.Size().IsZero() {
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
	// Windows and macOS clip overflowing 100% viewports natively on GPU; other
	// platforms use the Fyne canvas for clipped panning.
	widgetSize := r.video.Size()
	overflows := offset.X < -0.5 || offset.Y < -0.5 ||
		offset.X+size.Width > widgetSize.Width+0.5 || offset.Y+size.Height > widgetSize.Height+0.5
	overlays := canvas.Overlays().List()
	area.UseSoftware = (len(overlays) != 0 && !r.onlyToolbarOverlay(overlays)) ||
		(r.video.cursorCanvas.Visible() && area.Cursor.Pixels == nil) ||
		(runtime.GOOS != "windows" && runtime.GOOS != "darwin" && overflows)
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
	if size.Width <= 0 || size.Height <= 0 {
		return nil
	}
	scale := canvas.Scale()
	rect := NativeVideoRect{scaledPosition(origin, scale), scaledSize(size, scale)}
	now := time.Now()
	frame := cache.frame
	if cache.popup == popup && cache.menus == menus && frame != nil && frame.NativeVideoRect == rect && now.Before(cache.deadline) {
		return frame
	}

	// Paint only the popup tree into a transparent image. An offset container
	// leaves the live widgets in place for Fyne's hit testing and keyboard focus.
	pixels := captureToolbarPixels(popup, r.toolbarPopupOverlay.Position().Subtract(origin), size, toolbarPixelScale(canvas))

	cache.popup, cache.menus, cache.deadline = popup, menus, now.Add(time.Second/30)
	if frame == nil || frame.NativeVideoRect != rect || frame.Pixels.Bounds() != pixels.Bounds() || !bytes.Equal(frame.Pixels.Pix, pixels.Pix) {
		frame = &NativeToolbarOverlay{NativeVideoRect: rect, Pixels: pixels}
	}
	cache.frame = frame
	return frame
}

func (r *RemoteSessionWindow) nativeToolbarBar() *NativeToolbarOverlay {
	if r.win == nil || r.closed {
		return nil
	}
	canvas := r.win.Canvas()
	objects := r.toolbarSurfaces()
	background, tab := objects[0], objects[1]
	driver := r.app.Driver()
	toolbarPos := driver.AbsolutePositionForObject(r.toolbar)
	pos := toolbarPos.Add(tab.Position())
	left, top := pos.X, pos.Y
	right, bottom := pos.X+tab.Size().Width, pos.Y+tab.Size().Height
	if background.Visible() {
		pos = toolbarPos.Add(background.Position())
		left, top = min(left, pos.X), min(top, pos.Y)
		right, bottom = max(right, pos.X+background.Size().Width), max(bottom, pos.Y+background.Size().Height)
	}

	// Fyne already draws the part on the letterbox. Composite only the part
	// overlapping the native video so that the toolbar's alpha is applied once.
	offset, viewSize := r.video.viewportBounds(r.video.Size())
	videoPos := driver.AbsolutePositionForObject(r.video).Add(offset)
	origin := fyne.NewPos(max(0, left, videoPos.X), max(0, top, videoPos.Y))
	size := fyne.NewSize(min(right, canvas.Size().Width, videoPos.X+viewSize.Width)-origin.X,
		min(bottom, canvas.Size().Height, videoPos.Y+viewSize.Height)-origin.Y)
	if size.Width <= 0 || size.Height <= 0 {
		return nil
	}

	var version uint64
	for _, object := range r.toolbar.Objects[1:] {
		version += object.(*remoteToolbarButton).paintVersion
	}
	cache := &r.toolbarBarCache
	pos = toolbarPos.Subtract(r.toolbar.Position()).Subtract(origin)
	pixelScale := toolbarPixelScale(canvas)
	scale := canvas.Scale()
	rect := NativeVideoRect{scaledPosition(origin, scale), scaledSize(size, scale)}
	if cache.frame != nil && cache.frame.NativeVideoRect == rect && cache.version == version &&
		cache.pixelScale == pixelScale && cache.toolbarSize == r.toolbar.Size() {
		return cache.frame
	}
	frame := &NativeToolbarOverlay{NativeVideoRect: rect, Pixels: captureToolbarPixels(r.toolbar, pos, size, pixelScale)}
	*cache = toolbarBarCache{version: version, pixelScale: pixelScale, toolbarSize: r.toolbar.Size(), frame: frame}
	return frame
}

func (r *RemoteSessionWindow) nativeMonitorOverlay() *NativeToolbarOverlay {
	cache := &r.monitorOverlayCache
	if r.win == nil || r.closed || r.monitor == nil || !r.monitor.Visible() {
		*cache = monitorOverlayCache{}
		return nil
	}
	canvas := r.win.Canvas()
	driver := r.app.Driver()
	monitorPos := driver.AbsolutePositionForObject(r.monitor)
	monitorSize := r.monitor.Size()
	offset, viewSize := r.video.viewportBounds(r.video.Size())
	videoPos := driver.AbsolutePositionForObject(r.video).Add(offset)
	origin := fyne.NewPos(max(0, monitorPos.X, videoPos.X), max(0, monitorPos.Y, videoPos.Y))
	size := fyne.NewSize(
		min(monitorPos.X+monitorSize.Width, canvas.Size().Width, videoPos.X+viewSize.Width)-origin.X,
		min(monitorPos.Y+monitorSize.Height, canvas.Size().Height, videoPos.Y+viewSize.Height)-origin.Y,
	)
	if size.Width <= 0 || size.Height <= 0 {
		*cache = monitorOverlayCache{}
		return nil
	}

	version := r.monitor.paintVersion
	pos := monitorPos.Subtract(r.monitor.Position()).Subtract(origin)
	pixelScale := toolbarPixelScale(canvas)
	scale := canvas.Scale()
	rect := NativeVideoRect{scaledPosition(origin, scale), scaledSize(size, scale)}
	if cache.frame != nil && cache.frame.NativeVideoRect == rect && cache.version == version &&
		cache.pixelScale == pixelScale && cache.monitorSize == monitorSize {
		return cache.frame
	}
	frame := &NativeToolbarOverlay{NativeVideoRect: rect, Pixels: captureToolbarPixels(r.monitor, pos, size, pixelScale)}
	*cache = monitorOverlayCache{version: version, pixelScale: pixelScale, monitorSize: monitorSize, frame: frame}
	return frame
}

func toolbarPixelScale(canvas fyne.Canvas) float32 {
	x, _ := canvas.PixelCoordinateForPosition(fyne.NewPos(128, 0))
	if x > 0 {
		return float32(x) / 128
	}
	return canvas.Scale()
}

func captureToolbarPixels(content fyne.CanvasObject, offset fyne.Position, size fyne.Size, pixelScale float32) *image.NRGBA {
	positioned := container.NewWithoutLayout(content)
	positioned.Move(offset)
	surface := software.NewTransparentCanvas()
	surface.SetPadded(false)
	surface.SetScale(pixelScale)
	surface.SetContent(container.NewWithoutLayout(positioned))
	surface.Resize(size)
	return surface.Capture().(*image.NRGBA)
}

func (r *RemoteSessionWindow) nativeVideoCutoutObjects() [3]fyne.CanvasObject {
	toolbar := r.toolbarSurfaces()
	return [3]fyne.CanvasObject{toolbar[0], toolbar[1], r.monitor}
}

func (r *RemoteSessionWindow) toolbarSurfaces() [2]fyne.CanvasObject {
	return [2]fyne.CanvasObject{r.toolbar.Objects[0], r.toolbar.Objects[len(r.toolbar.Objects)-1]}
}

func scaledPosition(pos fyne.Position, scale float32) fyne.Position {
	return fyne.NewPos(pos.X*scale, pos.Y*scale)
}

func scaledSize(size fyne.Size, scale float32) fyne.Size {
	return fyne.NewSize(size.Width*scale, size.Height*scale)
}
