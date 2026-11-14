//go:build darwin

package darwin

import (
	"strings"
	"testing"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

func TestDarwinVideoToolboxH264AndHEVCRoundTrip(t *testing.T) {
	p := NewProvider()
	defer p.Close()

	tests := []struct {
		name      string
		encProf   protocol.VideoCodecProfile
		decProf   protocol.VideoCodecProfile
		wireCodec protocol.VideoCodec
	}{
		{
			name:      "H264_Hardware",
			encProf:   protocol.CodecProfileH264Hardware,
			decProf:   protocol.CodecProfileH264Hardware,
			wireCodec: protocol.VideoCodecH264,
		},
		{
			name:      "HEVC_Hardware",
			encProf:   protocol.CodecProfileHEVCHardware,
			decProf:   protocol.CodecProfileHEVCHardware,
			wireCodec: protocol.VideoCodecHEVC,
		},
	}

	const w, h = 320, 180
	yPlane := make([]byte, w*h)
	uvPlane := make([]byte, w*(h/2))
	for i := range yPlane {
		yPlane[i] = byte(64 + (i % 128))
	}
	for i := range uvPlane {
		uvPlane[i] = 128
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			enc, err := p.NewEncoder(tc.encProf)
			if err != nil {
				t.Fatalf("NewEncoder: %v", err)
			}
			defer enc.Close()

			if err := enc.Configure(media.EncoderConfig{
				Codec:      tc.wireCodec,
				Width:      w,
				Height:     h,
				FPS:        30,
				BitrateBps: 1_500_000,
			}); err != nil {
				t.Fatalf("Encoder.Configure: %v", err)
			}

			pkt, err := enc.Encode(&media.RawFrame{
				Width:       w,
				Height:      h,
				Format:      media.FormatNV12,
				YPlane:      yPlane,
				UVPlane:     uvPlane,
				YStride:     w,
				UVStride:    w,
				TimestampMs: 100,
			}, true)
			if err != nil {
				if strings.Contains(err.Error(), "-6662") {
					t.Skipf("skipping hardware VideoToolbox test inside IOKit-restricted sandbox: %v", err)
				}
				t.Fatalf("Encoder.Encode: %v", err)
			}
			if pkt == nil || len(pkt.Payload) == 0 || !pkt.KeyFrame {
				t.Fatalf("expected non-empty keyframe packet, got %+v", pkt)
			}

			dec, err := p.NewDecoder(tc.decProf)
			if err != nil {
				t.Fatalf("NewDecoder: %v", err)
			}
			defer dec.Close()

			if err := dec.Configure(protocol.VideoEncoderConfiguration{
				Codec:      tc.wireCodec,
				Width:      w,
				Height:     h,
				FPSNum:     30,
				FPSDen:     1,
				BitrateBps: 1_500_000,
			}); err != nil {
				t.Fatalf("Decoder.Configure: %v", err)
			}

			decoded, err := dec.Decode(protocol.VideoWireMessage{
				MessageType: protocol.VideoMsgFrame,
				Codec:       tc.wireCodec,
				KeyFrame:    true,
				Sequence:    1,
				TimestampMs: 100,
				DurationMs:  33,
				Payload:     pkt.Payload,
			})
			if err != nil {
				t.Fatalf("Decoder.Decode: %v", err)
			}
			if decoded == nil {
				t.Fatal("expected decoded frame, got nil")
			}
			defer decoded.Release()

			if decoded.Width != w || decoded.Height != h {
				t.Fatalf("decoded dimensions = %dx%d, want %dx%d", decoded.Width, decoded.Height, w, h)
			}
			if decoded.GPUHandle == 0 {
				t.Fatal("expected non-zero CVPixelBuffer GPUHandle for Stage 2 zero-copy")
			}

			// Verify Stage 2 CoreImage Metal RGBA surface materialization
			rgba := make([]byte, w*h*4)
			interop := &darwinGPUInterop{}
			if !interop.MaterializeGPUSurfaceRGBA(decoded.GPUHandle, w, h, rgba, w*4) {
				t.Fatal("MaterializeGPUSurfaceRGBA returned false")
			}
		})
	}
}
