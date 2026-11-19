package windows

import (
	"errors"
	"image"
	"slices"
	"unsafe"

	"golang.org/x/image/draw"

	"github.com/LetsAssistProject/letsassist/internal/media"
)

// winEncoderInput prepares the shared CPU input for FFmpeg and Media Foundation.
// A zero stride denotes packed NV12. Positive strides describe BGRA.
type winEncoderInput struct {
	readback []byte
	resized  []byte
}

func (in *winEncoderInput) prepare(capture *winCaptureDLL, frame *media.RawFrame, width, height int) ([]byte, int, error) {
	w, h := frame.Width, frame.Height
	if w < 2 || h < 2 || w > 8192 || h > 8192 || width < 2 || height < 2 ||
		width > 8192 || height > 8192 || (width|height)&1 != 0 {
		return nil, 0, errors.New("windows: invalid encoder frame dimensions")
	}
	pixels, stride := frame.BGRA, frame.BGRAStride
	resize := w != width || h != height
	if frame.GPUHandle != 0 {
		if capture == nil || !capture.hasSurfaces {
			return nil, 0, errors.New("windows: no capture surface reader")
		}
		// If the encoder needs pixels in RAM, try to resize before readback.
		if resize && capture.surfaceNV12Readback != nil {
			size := width * (height + height/2)
			in.resized = slices.Grow(in.resized[:0], size)[:size]
			rc, _, _ := capture.surfaceNV12Readback.Call(frame.GPUHandle, uintptr(width), uintptr(height),
				uintptr(unsafe.Pointer(&in.resized[0])), uintptr(size))
			if int32(rc) == 0 {
				return in.resized, 0, nil
			}
		}
		stride = w * 4
		size := stride * h
		in.readback = slices.Grow(in.readback[:0], size)[:size]
		rc, _, _ := capture.surfaceBGRA.Call(frame.GPUHandle, uintptr(unsafe.Pointer(&in.readback[0])), uintptr(stride))
		if int32(rc) != 0 {
			return nil, 0, errors.New("windows: D3D11 capture readback failed")
		}
		pixels = in.readback
	} else if frame.Format == media.FormatNV12 {
		return in.prepareNV12(frame, width, height)
	} else if frame.Format != media.FormatBGRA {
		return nil, 0, errors.New("windows: unsupported encoder pixel format")
	}
	if stride < w*4 || stride > len(pixels)/h {
		return nil, 0, errors.New("windows: invalid BGRA frame storage")
	}
	if !resize {
		return pixels[:stride*h], stride, nil
	}

	// BGRA and RGBA have the same byte layout for channel-wise interpolation.
	// The encoder interprets the resulting bytes as BGRA.
	src := image.RGBA{Pix: pixels, Stride: stride, Rect: image.Rect(0, 0, w, h)}
	stride = width * 4
	size := stride * height
	in.resized = slices.Grow(in.resized[:0], size)[:size]
	dst := image.RGBA{Pix: in.resized, Stride: stride, Rect: image.Rect(0, 0, width, height)}
	draw.ApproxBiLinear.Scale(&dst, dst.Rect, &src, src.Rect, draw.Src, nil)
	return in.resized, stride, nil
}

func (in *winEncoderInput) prepareNV12(frame *media.RawFrame, width, height int) ([]byte, int, error) {
	w, h := frame.Width, frame.Height
	uvWidth, uvHeight := (w+1)/2, (h+1)/2
	if !hasPlane(frame.YPlane, frame.YStride, w, h) ||
		!hasPlane(frame.UVPlane, frame.UVStride, uvWidth*2, uvHeight) {
		return nil, 0, errors.New("windows: invalid NV12 frame storage")
	}
	size := width * (height + height/2)
	in.resized = slices.Grow(in.resized[:0], size)[:size]
	y, uv := in.resized[:width*height], in.resized[width*height:]
	if width == w && height == h {
		for row := range h {
			copy(y[row*w:(row+1)*w], frame.YPlane[row*frame.YStride:row*frame.YStride+w])
		}
		for row := range uvHeight {
			copy(uv[row*w:(row+1)*w], frame.UVPlane[row*frame.UVStride:row*frame.UVStride+w])
		}
		return in.resized, 0, nil
	}

	src := image.Gray{Pix: frame.YPlane, Stride: frame.YStride, Rect: image.Rect(0, 0, w, h)}
	dst := image.Gray{Pix: y, Stride: width, Rect: image.Rect(0, 0, width, height)}
	draw.ApproxBiLinear.Scale(&dst, dst.Rect, &src, src.Rect, draw.Src, nil)
	resizeNV12Chroma(uv, width/2, height/2, frame.UVPlane, frame.UVStride, uvWidth, uvHeight)
	return in.resized, 0, nil
}

func hasPlane(plane []byte, stride, rowBytes, rows int) bool {
	return stride >= rowBytes && len(plane) >= rowBytes && (len(plane)-rowBytes)/stride >= rows-1
}

// Interpolate the interleaved U/V samples independently without converting to RGB.
func resizeNV12Chroma(dst []byte, dw, dh int, src []byte, stride, sw, sh int) {
	const weight = 256
	for y := range dh {
		sy := y * (sh - 1) * weight / max(1, dh-1)
		top, dy := sy/weight, sy%weight
		bottom := min(top+1, sh-1)
		for x := range dw {
			sx := x * (sw - 1) * weight / max(1, dw-1)
			left, dx := sx/weight, sx%weight
			right := min(left+1, sw-1)
			for channel := range 2 {
				t := int(src[top*stride+left*2+channel])*(weight-dx) + int(src[top*stride+right*2+channel])*dx
				b := int(src[bottom*stride+left*2+channel])*(weight-dx) + int(src[bottom*stride+right*2+channel])*dx
				dst[(y*dw+x)*2+channel] = byte((t*(weight-dy) + b*dy + weight*weight/2) / (weight * weight))
			}
		}
	}
}
