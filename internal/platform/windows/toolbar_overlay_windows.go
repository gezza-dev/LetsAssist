package windows

import (
	"unsafe"

	"golang.org/x/sys/windows"

	"github.com/LetsAssistProject/letsassist/internal/ui/viewer"
)

var (
	toolbarCreateWindow = user32.NewProc("CreateWindowExW")
	toolbarDestroy      = user32.NewProc("DestroyWindow")
	toolbarShowWindow   = user32.NewProc("ShowWindow")
	toolbarSetWindowPos = user32.NewProc("SetWindowPos")
	toolbarScreenPos    = user32.NewProc("ClientToScreen")
	toolbarUpload       = user32.NewProc("UpdateLayeredWindow")
	toolbarGDI          = windows.NewLazySystemDLL("gdi32.dll")
	toolbarCreateDC     = toolbarGDI.NewProc("CreateCompatibleDC")
	toolbarDeleteDC     = toolbarGDI.NewProc("DeleteDC")
	toolbarCreateDIB    = toolbarGDI.NewProc("CreateDIBSection")
	toolbarSelect       = toolbarGDI.NewProc("SelectObject")
	toolbarDelete       = toolbarGDI.NewProc("DeleteObject")
)

type toolbarPoint struct{ x, y int32 }

type toolbarBitmapHeader struct {
	size          uint32
	width, height int32
	planes, bits  uint16
	compression   uint32
	bytes         uint32
	xDPI, yDPI    int32
	colors, used  uint32
}

// An unactivated, click-through owned window leaves mouse and keyboard input
// with the Fyne widgets. Its pixels are ready before it becomes visible.
type toolbarOverlayWindow struct {
	handle uintptr
	frame  *viewer.NativeToolbarOverlay
	at     toolbarPoint
}

func (w *toolbarOverlayWindow) show(owner uintptr, frame *viewer.NativeToolbarOverlay) bool {
	if frame == nil {
		if w.frame != nil {
			toolbarShowWindow.Call(w.handle, 0) // SW_HIDE
			w.frame = nil
		}
		return true
	}
	pos := nativeVideoRect(frame.NativeVideoRect)
	at := toolbarPoint{x: pos[0], y: pos[1]}
	if ok, _, _ := toolbarScreenPos.Call(owner, uintptr(unsafe.Pointer(&at))); ok == 0 {
		return false
	}
	if w.frame == frame {
		if at != w.at {
			const noSizeZOrderOrActivate = 0x0001 | 0x0004 | 0x0010
			if ok, _, _ := toolbarSetWindowPos.Call(w.handle, 0, uintptr(at.x), uintptr(at.y), 0, 0, noSizeZOrderOrActivate); ok == 0 {
				return false
			}
			w.at = at
		}
		return true
	}
	if w.handle == 0 {
		const exStyle = 0x00080000 | 0x08000000 | 0x00000020 | 0x00000080 // layered, no activate, transparent, tool window
		const popupStyle = 0x80000000
		class := windows.StringToUTF16Ptr("STATIC")
		w.handle, _, _ = toolbarCreateWindow.Call(exStyle, uintptr(unsafe.Pointer(class)), 0, popupStyle, 0, 0, 0, 0, owner, 0, 0, 0)
		if w.handle == 0 {
			return false
		}
	}
	if !w.upload(at, frame) {
		return false
	}
	if w.frame == nil {
		toolbarShowWindow.Call(w.handle, 4) // SW_SHOWNOACTIVATE
	}
	w.frame, w.at = frame, at
	return true
}

func (w *toolbarOverlayWindow) upload(at toolbarPoint, frame *viewer.NativeToolbarOverlay) bool {
	bounds := frame.Pixels.Bounds()
	width, height := bounds.Dx(), bounds.Dy()
	if width <= 0 || height <= 0 {
		return false
	}
	dc, _, _ := toolbarCreateDC.Call(0)
	if dc == 0 {
		return false
	}
	defer toolbarDeleteDC.Call(dc)
	header := toolbarBitmapHeader{
		size: uint32(unsafe.Sizeof(toolbarBitmapHeader{})), width: int32(width), height: -int32(height), planes: 1, bits: 32,
	}
	var bits unsafe.Pointer
	bitmap, _, _ := toolbarCreateDIB.Call(dc, uintptr(unsafe.Pointer(&header)), 0, uintptr(unsafe.Pointer(&bits)), 0, 0)
	if bitmap == 0 || bits == nil {
		return false
	}
	defer toolbarDelete.Call(bitmap)
	old, _, _ := toolbarSelect.Call(dc, bitmap)
	if old == 0 || old == ^uintptr(0) {
		return false
	}
	defer toolbarSelect.Call(dc, old)

	dst := unsafe.Slice((*byte)(bits), width*height*4)
	for y := 0; y < height; y++ {
		src := frame.Pixels.Pix[y*frame.Pixels.Stride:]
		row := dst[y*width*4:]
		for x := 0; x < width*4; x += 4 {
			a := uint16(src[x+3])
			row[x] = byte(uint16(src[x+2]) * a / 255)
			row[x+1] = byte(uint16(src[x+1]) * a / 255)
			row[x+2] = byte(uint16(src[x]) * a / 255)
			row[x+3] = byte(a)
		}
	}
	size := toolbarPoint{x: int32(width), y: int32(height)}
	source := toolbarPoint{}
	blend := [4]byte{0, 0, 255, 1} // AC_SRC_OVER, full opacity, AC_SRC_ALPHA
	ok, _, _ := toolbarUpload.Call(w.handle, 0, uintptr(unsafe.Pointer(&at)), uintptr(unsafe.Pointer(&size)),
		dc, uintptr(unsafe.Pointer(&source)), 0, uintptr(unsafe.Pointer(&blend)), 2) // ULW_ALPHA
	return ok != 0
}

func (w *toolbarOverlayWindow) close() {
	if w.handle != 0 {
		toolbarDestroy.Call(w.handle)
		*w = toolbarOverlayWindow{}
	}
}
