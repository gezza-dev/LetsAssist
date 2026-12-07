//go:build darwin

package darwin

import (
	"strings"
	"testing"
	"time"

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
		async     bool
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
		{
			name:      "HEVC_Async_Hardware",
			encProf:   protocol.CodecProfileHEVCHardware,
			decProf:   protocol.CodecProfileHEVCHardware,
			wireCodec: protocol.VideoCodecHEVC,
			async:     true,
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
			live := enc.(*darwinEncoder)
			ready := make(chan struct{}, 1)
			if tc.async {
				live.SetOutputReady(func() {
					select {
					case ready <- struct{}{}:
					default:
					}
				})
			}

			if err := enc.Configure(media.EncoderConfig{
				Codec:      tc.wireCodec,
				Width:      w,
				Height:     h,
				FPS:        30,
				BitrateBps: 1_500_000,
			}); err != nil {
				if strings.Contains(err.Error(), "-12908") || strings.Contains(err.Error(), "-12913") {
					t.Skipf("VideoToolbox hardware encoder unavailable on this host: %v", err)
				}
				t.Fatalf("Encoder.Configure: %v", err)
			}
			if tc.async && !enc.IsHardware() {
				t.Skip("VideoToolbox hardware encoder unavailable")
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
			if tc.async {
				if pkt != nil {
					t.Fatal("async submission returned a synchronous packet")
				}
				deadline := time.NewTimer(2 * time.Second)
				defer deadline.Stop()
				for pkt == nil {
					select {
					case <-ready:
						packets, err := live.PollOutput()
						if err != nil {
							t.Fatal(err)
						}
						if len(packets) > 0 {
							if len(packets) != 1 || packets[0].TimestampMs != 100 {
								t.Fatalf("unexpected async output: %+v", packets)
							}
							pkt = packets[0]
						}
					case <-deadline.C:
						t.Fatal("async encoder did not emit the isolated frame")
					}
				}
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
			if !materializeGPUSurfaceRGBA(decoded.GPUHandle, w, h, rgba, w*4) {
				t.Fatal("MaterializeGPUSurfaceRGBA returned false")
			}
		})
	}
}

func TestDarwinSupportedEncodeProfilesExcludesHEVCSoftware(t *testing.T) {
	p := NewProvider()
	defer p.Close()

	profiles := p.SupportedEncodeProfiles()
	hasH264SW := false
	for _, prof := range profiles {
		if prof == protocol.CodecProfileHEVCSoftware {
			t.Fatalf("SupportedEncodeProfiles() must not advertise HEVCSoftware, got %v", profiles)
		}
		if prof == protocol.CodecProfileH264Software {
			hasH264SW = true
		}
	}
	if !hasH264SW {
		t.Fatalf("SupportedEncodeProfiles() missing H264Software, got %v", profiles)
	}
	t.Logf("probed darwin encode profiles: %v", profiles)
}

func TestScaleCursorMetricsForCaptureRetinaDownscale(t *testing.T) {
	// 5K Retina (5120x2880, 2x) captured at 2560x1440: 56x80 cursor must map to 28x40 in video pixels.
	cw, ch := estimateCapturedFrameSize(5120, 2880, 2560, 1440)
	if cw != 2560 || ch != 1440 {
		t.Fatalf("estimateCapturedFrameSize(5120,2880,2560,1440) = %dx%d, want 2560x1440", cw, ch)
	}
	cur := protocol.RemoteCursorState{
		Width: 56, Height: 80, HotspotX: 10, HotspotY: 10,
	}
	scaleCursorMetricsForCapture(&cur, 5120, 2880, cw, ch)
	if cur.Width != 28 || cur.Height != 40 || cur.HotspotX != 5 || cur.HotspotY != 5 {
		t.Fatalf("scaled cursor = %dx%d hot=(%d,%d), want 28x40 hot=(5,5)",
			cur.Width, cur.Height, cur.HotspotX, cur.HotspotY)
	}
}
