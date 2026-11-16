//go:build windows

package windows

import (
	"bytes"
	"os"
	"testing"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

func TestMediaFoundationH264WithoutFFmpeg(t *testing.T) {
	if os.Getenv("LETSASSIST_TEST_MF") != "1" {
		t.Skip("set LETSASSIST_TEST_MF=1 and place letsassist_mf.dll beside the test executable")
	}
	p := &Provider{mfDLL: loadMediaFoundation()}
	if p.mfDLL == nil {
		t.Fatal("Media Foundation bridge could not be loaded")
	}
	want := protocol.CodecProfileH264Software
	for _, profiles := range [][]protocol.VideoCodecProfile{p.SupportedEncodeProfiles(), p.SupportedDecodeProfiles()} {
		if len(profiles) != 1 || profiles[0] != want {
			t.Fatalf("expected only H.264 software profile, got %v", profiles)
		}
	}
	enc, err := p.NewEncoder(want)
	if err != nil {
		t.Fatal(err)
	}
	defer enc.Close()
	dec, err := p.NewDecoder(protocol.CodecProfileH264Hardware)
	if err != nil {
		t.Fatal(err)
	}
	defer dec.Close()

	// The non-macroblock-aligned height exercises NV12 storage padding.
	for _, dims := range [][2]int{{640, 360}, {320, 180}, {640, 360}} {
		w, h := dims[0], dims[1]
		if err := enc.Configure(media.EncoderConfig{Width: w, Height: h, FPS: 30, BitrateBps: 2_000_000}); err != nil {
			t.Fatal(err)
		}
		if err := dec.Configure(protocol.VideoEncoderConfiguration{Width: uint32(w), Height: uint32(h), FPSNum: 30, FPSDen: 1}); err != nil {
			t.Fatal(err)
		}
		if dec.IsHardware() || dec.Profile() != want {
			t.Fatal("decoder did not choose Media Foundation software")
		}

		var frames, keys int
		for i := 0; i < 12; i++ {
			luma := byte(76 + i)
			frame := &media.RawFrame{
				Width: w, Height: h, Format: media.FormatNV12,
				YPlane: bytes.Repeat([]byte{luma}, w*h), UVPlane: bytes.Repeat([]byte{128}, w*h/2),
				YStride: w, UVStride: w, TimestampMs: uint64(i+1) * 33,
			}
			pkt, err := enc.Encode(frame, i == 4)
			if err != nil {
				t.Fatal(err)
			}
			if pkt == nil {
				continue
			}
			if pkt.KeyFrame {
				keys++
			}
			video, err := dec.Decode(protocol.VideoWireMessage{
				MessageType: protocol.VideoMsgFrame, Codec: pkt.Codec, KeyFrame: pkt.KeyFrame,
				TimestampMs: pkt.TimestampMs, Payload: pkt.Payload,
			})
			if err != nil {
				t.Fatal(err)
			}
			if video != nil {
				frames++
				if video.Width != w || video.Height != h || len(video.YPlane) != w*h || len(video.UVPlane) != w*h/2 {
					t.Fatalf("unexpected output geometry %dx%d", video.Width, video.Height)
				}
				y, uv := video.YPlane[(h/2)*w+w/2], video.UVPlane[0]
				if y < 68 || y > 95 || uv < 123 || uv > 133 {
					t.Fatalf("unexpected decoded luma/chroma %d/%d", y, uv)
				}
				video.Release()
			}
		}
		if frames < 6 || keys < 2 {
			t.Fatalf("%dx%d: insufficient output (%d frames, %d keyframes)", w, h, frames, keys)
		}
	}
}
