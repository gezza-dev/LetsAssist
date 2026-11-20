package windows

import (
	"image"
	"image/draw"
	"syscall"
	"unsafe"

	"github.com/LetsAssistProject/letsassist/internal/ui/theme"
	"github.com/LetsAssistProject/letsassist/internal/ui/viewer"
)

var (
	indicatorCreateFont  = gdi32.NewProc("CreateFontW")
	indicatorFlushGDI    = gdi32.NewProc("GdiFlush")
	indicatorFontName, _ = syscall.UTF16PtrFromString("Segoe UI")
)

func paintIndicatorBanner(hwnd uintptr, caption string, region displayRegion, dpi int32) bool {
	pixels := indicatorBannerPixels(caption, region.w, dpi)
	if pixels == nil {
		return false
	}
	window := toolbarOverlayWindow{handle: hwnd}
	at := toolbarPoint{x: region.x + (region.w-int32(pixels.Bounds().Dx()))/2, y: region.y + scaleIndicatorPixels(8, dpi)}
	return window.upload(at, &viewer.NativeToolbarOverlay{Pixels: pixels})
}

func indicatorBannerPixels(caption string, maxWidth, dpi int32) *image.NRGBA {
	text, err := syscall.UTF16PtrFromString(caption)
	if err != nil || maxWidth <= 0 {
		return nil
	}
	dc, _, _ := toolbarCreateDC.Call(0)
	if dc == 0 {
		return nil
	}
	defer toolbarDeleteDC.Call(dc)
	fontHeight := -scaleIndicatorPixels(13, dpi)
	font, _, _ := indicatorCreateFont.Call(uintptr(fontHeight), 0, 0, 0, 700, 0, 0, 0,
		1, 0, 0, 4 /* ANTIALIASED_QUALITY */, 0, uintptr(unsafe.Pointer(indicatorFontName)))
	if font == 0 {
		return nil
	}
	defer toolbarDelete.Call(font)
	oldFont, _, _ := toolbarSelect.Call(dc, font)
	if oldFont == 0 {
		return nil
	}
	defer toolbarSelect.Call(dc, oldFont)
	padX, padY := scaleIndicatorPixels(12, dpi), scaleIndicatorPixels(6, dpi)
	metrics := winRect{Right: max(1, maxWidth-2*padX)}
	if height, _, _ := procDrawTextW.Call(dc, uintptr(unsafe.Pointer(text)), ^uintptr(0), uintptr(unsafe.Pointer(&metrics)), bannerTextFlags|drawCalculateRect); height == 0 {
		return nil
	}
	w, h := min(maxWidth, metrics.Right+2*padX), metrics.Bottom+2*padY
	if w <= 2*padX || h <= 2*padY {
		return nil
	}
	header := toolbarBitmapHeader{size: uint32(unsafe.Sizeof(toolbarBitmapHeader{})), width: w, height: -h, planes: 1, bits: 32}
	var bits unsafe.Pointer
	bitmap, _, _ := toolbarCreateDIB.Call(dc, uintptr(unsafe.Pointer(&header)), 0, uintptr(unsafe.Pointer(&bits)), 0, 0)
	if bitmap == 0 || bits == nil {
		return nil
	}
	defer toolbarDelete.Call(bitmap)
	oldBitmap, _, _ := toolbarSelect.Call(dc, bitmap)
	if oldBitmap == 0 {
		return nil
	}
	defer toolbarSelect.Call(dc, oldBitmap)
	maskPixels := unsafe.Slice((*byte)(bits), int(w)*int(h)*4)
	clear(maskPixels)
	procSetBkMode.Call(dc, 1) // TRANSPARENT
	procSetTextColor.Call(dc, 0x00FFFFFF)
	box := winRect{padX, padY, w - padX, h - padY}
	if drawn, _, _ := procDrawTextW.Call(dc, uintptr(unsafe.Pointer(text)), ^uintptr(0), uintptr(unsafe.Pointer(&box)), bannerTextFlags); drawn == 0 {
		return nil
	}
	indicatorFlushGDI.Call()
	// The grayscale mask lets the background and the text use separate alpha values.
	mask := image.NewAlpha(image.Rect(0, 0, int(w), int(h)))
	for i := range mask.Pix {
		mask.Pix[i] = maskPixels[4*i]
	}
	pixels := image.NewNRGBA(mask.Bounds())
	draw.Draw(pixels, pixels.Bounds(), image.NewUniform(theme.SessionOverlayBackground), image.Point{}, draw.Src)
	draw.DrawMask(pixels, pixels.Bounds(), image.NewUniform(theme.SessionOverlayText), image.Point{}, mask, image.Point{}, draw.Over)
	return pixels
}
