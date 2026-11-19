//go:build darwin && cgo

package darwin

/*
#include "darwin_bridge.h"
*/
import "C"

import (
	"errors"
	"fmt"
	"unsafe"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

// FallbackDecoder serializes access to this backend. The dylib owns its decode
// buffer, so the presenter must receive a copy before the next native call.
type darwinFFmpegDecoder struct {
	handle unsafe.Pointer
	codec  protocol.VideoCodec
}

func (d *darwinFFmpegDecoder) Profile() protocol.VideoCodecProfile {
	if d.codec == protocol.VideoCodecHEVC {
		return protocol.CodecProfileHEVCSoftware
	}
	return protocol.CodecProfileH264Software
}

func (d *darwinFFmpegDecoder) IsHardware() bool { return false }

func (d *darwinFFmpegDecoder) Configure(cfg protocol.VideoEncoderConfiguration) error {
	d.Close()
	var errBuf [256]C.char
	if C.la_mac_sw_decoder_open(C.uint32_t(cfg.Codec), C.uint32_t(cfg.Width), C.uint32_t(cfg.Height),
		&d.handle, &errBuf[0], C.uint32_t(len(errBuf))) != 0 {
		return fmt.Errorf("darwin: FFmpeg software decoder open: %s", C.GoString(&errBuf[0]))
	}
	d.codec = cfg.Codec
	return nil
}

func (d *darwinFFmpegDecoder) Decode(msg protocol.VideoWireMessage) (*media.DecodedFrame, error) {
	if msg.MessageType != protocol.VideoMsgFrame || len(msg.Payload) == 0 {
		return nil, nil
	}
	if d.handle == nil {
		return nil, errors.New("darwin: FFmpeg software decoder is closed")
	}
	send := func() C.int {
		return C.la_mac_sw_decoder_send(d.handle, (*C.uint8_t)(unsafe.Pointer(&msg.Payload[0])),
			C.uint32_t(len(msg.Payload)), C.int64_t(msg.TimestampMs))
	}
	var latest *media.DecodedFrame
	drain := func() error {
		for {
			frame, err := d.receive()
			if err != nil || frame == nil {
				return err
			}
			latest = frame
		}
	}
	status := send()
	if status == 1 {
		if err := drain(); err != nil {
			return nil, err
		}
		status = send()
	}
	switch {
	case status == 1:
		return nil, errors.New("darwin: FFmpeg software decoder made no progress")
	case status != 0:
		return nil, d.failure("send")
	}
	if err := drain(); err != nil {
		return nil, err
	}
	return latest, nil
}

func (d *darwinFFmpegDecoder) receive() (*media.DecodedFrame, error) {
	var pixels *C.uint8_t
	var width, height, stride C.uint32_t
	var pts C.int64_t
	switch C.la_mac_sw_decoder_receive(d.handle, &pixels, &width, &height, &stride, &pts) {
	case 0:
		return nil, nil
	case 1:
		// The bridge returns tightly packed BGRA.
		if pixels == nil || width == 0 || height == 0 || uint64(width)*uint64(height) > 33_554_432 ||
			uint64(stride) != uint64(width)*4 {
			return nil, errors.New("darwin: invalid FFmpeg software decoder picture")
		}
		return &media.DecodedFrame{
			Width: int(width), Height: int(height), Format: media.FormatBGRA,
			RGBA: C.GoBytes(unsafe.Pointer(pixels), C.int(uint64(stride)*uint64(height))), RGBAStride: int(stride),
			TimestampMs: uint64(max(0, pts)), Codec: d.codec,
		}, nil
	default:
		return nil, d.failure("receive")
	}
}

func (d *darwinFFmpegDecoder) failure(operation string) error {
	return fmt.Errorf("darwin: FFmpeg software decoder %s: %s", operation, C.GoString(C.la_mac_sw_decoder_error(d.handle)))
}

func (d *darwinFFmpegDecoder) Close() error {
	if d.handle != nil {
		C.la_mac_sw_decoder_close(d.handle)
		d.handle = nil
	}
	return nil
}
