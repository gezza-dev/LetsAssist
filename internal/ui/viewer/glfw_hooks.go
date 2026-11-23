package viewer

import (
	"image"

	"fyne.io/fyne/v2/driver"
	"fyne.io/fyne/v2/driver/desktop"
	"github.com/go-gl/glfw/v3.4/glfw"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

type nativeCursorKey struct {
	hidden bool
	custom *image.NRGBA
	hotX   int
	hotY   int
	std    desktop.StandardCursor
}

func mapStandardCursorToGLFW(c desktop.StandardCursor) glfw.StandardCursor {
	switch c {
	case desktop.TextCursor:
		return glfw.IBeamCursor
	case desktop.CrosshairCursor:
		return glfw.CrosshairCursor
	case desktop.PointerCursor:
		return glfw.HandCursor
	case desktop.HResizeCursor:
		return glfw.HResizeCursor
	case desktop.VResizeCursor:
		return glfw.VResizeCursor
	case desktop.NWSEResizeCursor:
		return glfw.ResizeNWSECursor
	case desktop.NESWResizeCursor:
		return glfw.ResizeNESWCursor
	default:
		return glfw.ArrowCursor
	}
}

// installViewerGLFWHooks chains GLFW callbacks on the viewer window to:
//  1. Forward extra mouse buttons (Back / Forward) that Fyne's GLFW driver ignores.
//  2. Apply remote cursor updates immediately even while the local mouse is stationary.
func installViewerGLFWHooks(r *RemoteSessionWindow) (refreshCursor func(), resetCursor func(), cleanup func()) {
	if r == nil || r.win == nil {
		return nil, nil, nil
	}
	native, ok := r.win.(driver.NativeWindow)
	if !ok {
		return nil, nil, nil
	}

	var (
		prevMouseBtn    glfw.MouseButtonCallback
		hooked          bool
		appliedOverride bool
		lastKey         nativeCursorKey
		ownedCursor     *glfw.Cursor
	)

	native.RunNative(func(any) {
		gw := glfw.GetCurrentContext()
		if gw == nil {
			return
		}
		hooked = true
		prevMouseBtn = gw.SetMouseButtonCallback(func(win *glfw.Window, btn glfw.MouseButton, action glfw.Action, mods glfw.ModifierKey) {
			if btn == glfw.MouseButton4 || btn == glfw.MouseButton5 {
				var protoBtn protocol.MouseButton
				if btn == glfw.MouseButton4 {
					protoBtn = protocol.MouseButtonBack
				} else {
					protoBtn = protocol.MouseButtonForward
				}
				if action == glfw.Press || action == glfw.Release {
					r.video.HandleExtraMouseButton(protoBtn, action == glfw.Press)
				}
				return
			}
			if prevMouseBtn != nil {
				prevMouseBtn(win, btn, action, mods)
			}
		})
	})

	if !hooked {
		return nil, nil, nil
	}

	destroyOwned := func() {
		if ownedCursor != nil {
			ownedCursor.Destroy()
			ownedCursor = nil
		}
	}

	resetCursor = func() {
		if !appliedOverride || r.closed || r.win == nil {
			return
		}
		appliedOverride = false
		lastKey = nativeCursorKey{}
		native.RunNative(func(any) {
			if gw := glfw.GetCurrentContext(); gw != nil {
				gw.SetInputMode(glfw.CursorMode, glfw.CursorNormal)
				gw.SetCursor(nil)
			}
			destroyOwned()
		})
	}

	refreshCursor = func() {
		if r.closed || r.win == nil || !r.video.ControlActive() || !r.video.isHovering() {
			return
		}
		if len(r.win.Canvas().Overlays().List()) != 0 {
			return
		}
		cur := r.video.Cursor()
		var key nativeCursorKey
		var customImg image.Image
		if cur == desktop.HiddenCursor {
			key.hidden = true
		} else if imgCur, ok := cur.(interface{ Image() (image.Image, int, int) }); ok {
			img, hx, hy := imgCur.Image()
			if nrgba, ok := img.(*image.NRGBA); ok {
				key.custom, key.hotX, key.hotY = nrgba, hx, hy
				customImg = nrgba
			} else if img != nil {
				key.hotX, key.hotY = hx, hy
				customImg = img
			}
		} else if std, ok := cur.(desktop.StandardCursor); ok {
			key.std = std
		} else {
			key.std = desktop.DefaultCursor
		}
		if appliedOverride && key == lastKey && (customImg == nil || key.custom != nil) {
			return
		}
		native.RunNative(func(any) {
			gw := glfw.GetCurrentContext()
			if gw == nil {
				return
			}
			if key.hidden {
				gw.SetInputMode(glfw.CursorMode, glfw.CursorHidden)
				appliedOverride = true
				lastKey = key
				return
			}
			var next *glfw.Cursor
			if customImg != nil {
				next = glfw.CreateCursor(customImg, key.hotX, key.hotY)
			} else {
				next = glfw.CreateStandardCursor(mapStandardCursorToGLFW(key.std))
			}
			gw.SetInputMode(glfw.CursorMode, glfw.CursorNormal)
			if next != nil {
				gw.SetCursor(next)
			} else {
				gw.SetCursor(nil)
			}
			old := ownedCursor
			ownedCursor = next
			if old != nil {
				old.Destroy()
			}
			appliedOverride = true
			lastKey = key
		})
	}

	cleanup = func() {
		if r.win == nil {
			return
		}
		native.RunNative(func(any) {
			if gw := glfw.GetCurrentContext(); gw != nil {
				if prevMouseBtn != nil {
					gw.SetMouseButtonCallback(prevMouseBtn)
				}
				if appliedOverride {
					gw.SetInputMode(glfw.CursorMode, glfw.CursorNormal)
					gw.SetCursor(nil)
				}
			}
			destroyOwned()
		})
		appliedOverride = false
		lastKey = nativeCursorKey{}
	}

	return refreshCursor, resetCursor, cleanup
}
