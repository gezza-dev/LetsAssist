package windows

import (
	"bytes"
	"testing"

	"github.com/LetsAssistProject/letsassist/internal/media"
)

func TestWindowsEncoderInputResizesBGRAWithPadding(t *testing.T) {
	const width, height, pitch = 16, 12, 16*4 + 8
	frame := &media.RawFrame{
		Width: width, Height: height, Format: media.FormatBGRA,
		BGRAStride: pitch, BGRA: make([]byte, pitch*height),
	}
	// GDI pixels may have alpha bytes of zero. The RGB channels still matter.
	colors := [4][]byte{{20, 30, 240, 0}, {180, 80, 10, 0}, {20, 220, 40, 0}, {40, 210, 220, 0}}
	for y := range height {
		for x := range width {
			color := colors[(y/(height/2))*2+x/(width/2)]
			copy(frame.BGRA[y*pitch+x*4:], color)
		}
	}
	var input winEncoderInput
	unscaled, stride, err := input.prepare(nil, frame, width, height)
	if err != nil || stride != pitch || &unscaled[0] != &frame.BGRA[0] {
		t.Fatalf("BGRA passthrough failed: stride=%d, err=%v", stride, err)
	}
	const dw, dh = 8, 6
	pixels, stride, err := input.prepare(nil, frame, dw, dh)
	if err != nil || stride != 4*dw || len(pixels) != stride*dh {
		t.Fatalf("BGRA resize failed: stride=%d, size=%d, err=%v", stride, len(pixels), err)
	}
	for i, offset := range []int{0, (dw - 1) * 4, (dh - 1) * stride, (dh-1)*stride + (dw-1)*4} {
		if !bytes.Equal(pixels[offset:offset+4], colors[i]) {
			t.Fatalf("corner %d = %v, want %v", i, pixels[offset:offset+4], colors[i])
		}
	}
	frame.BGRA = frame.BGRA[:pitch]
	if _, _, err := input.prepare(nil, frame, dw, dh); err == nil {
		t.Fatal("truncated BGRA input was accepted")
	}
}

func TestWindowsEncoderInputScalesNV12ChromaIndependently(t *testing.T) {
	const w, h, stride = 8, 8, 10
	frame := &media.RawFrame{
		Width: w, Height: h, Format: media.FormatNV12,
		YPlane: bytes.Repeat([]byte{128}, stride*h), YStride: stride,
		UVPlane: make([]byte, stride*(h/2)), UVStride: stride,
	}
	for row := range h / 2 {
		for column := range w / 2 {
			i := row*stride + column*2
			frame.UVPlane[i] = byte(column * 64)
			frame.UVPlane[i+1] = byte(200 - row*32)
		}
	}
	var input winEncoderInput
	pixels, pitch, err := input.prepare(nil, frame, 4, 4)
	wantUV := []byte{0, 200, 192, 200, 0, 104, 192, 104}
	if err != nil || pitch != 0 || len(pixels) != 24 ||
		!bytes.Equal(pixels[:16], bytes.Repeat([]byte{128}, 16)) || !bytes.Equal(pixels[16:], wantUV) {
		t.Fatalf("NV12 resize failed: pixels=%v, pitch=%d, err=%v", pixels, pitch, err)
	}
}
