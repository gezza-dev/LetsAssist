//go:build darwin && cgo

package darwin

import (
	"encoding/base64"
	"os"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

type fallbackTestPresenter chan *media.DecodedFrame

func (p fallbackTestPresenter) Present(frame *media.DecodedFrame) { p <- frame }
func (p fallbackTestPresenter) Close()                            {}
func (p fallbackTestPresenter) Stats() media.PresenterStats       { return media.PresenterStats{} }

func TestDarwinFFmpegFallbackResumesSameStream(t *testing.T) {
	if os.Getenv("LETSASSIST_TEST_MAC_FFMPEG") != "1" {
		t.Skip("set LETSASSIST_TEST_MAC_FFMPEG=1 with the bundled video runtime in DYLD_LIBRARY_PATH")
	}
	// Synthetic Annex-B keyframes with repeated parameter sets. FFmpeg encoded
	// a red 64x48 image and a blue 96x64 image with libx264 Baseline and libx265 Main.
	cases := []struct {
		name          string
		codec         protocol.VideoCodec
		before, after string
	}{
		{
			name: "H264", codec: protocol.VideoCodecH264,
			before: "AAAAAWdCwArcR7ARAAADAAEAAAMAMo8SJ4AAAAABaM4PLIAAAAFliIQEvEYoAAqLxwABKNjgAC+tJycnXXXXXXXXgA==",
			after:  "AAAAAWdCwArcYmwEQAAAAwBAAAAMo8SJ4AAAAAFozg8sgAAAAWWIhAS8RigADMTHAAF9aOAAIkMnJycnJ1111111111111111114",
		},
		{
			name: "HEVC", codec: protocol.VideoCodecHEVC,
			before: "AAAAAUABDAH//wFgAAADAJAAAAMAAAMAHpKAkAAAAAFCAQEBYAAAAwCQAAADAAADAB6gIIMWWSrkyvAWgIAAAAMAgAAADIQAAAABRAHBc9CJAAABKAGvHYDwDgj/45g/lLwuaj04u0p4",
			after:  "AAAAAUABDAH//wFgAAADAJAAAAMAAAMAHpKAkAAAAAFCAQEBYAAAAwCQAAADAAADAB6gMIEFlkqSTK8BaAgAAAMACAAAAwDIQAAAAAFEAcFytCJAAAABKAGvHYD3z4D/+JD6O3eHlpa6/zOA",
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			fixture := func(encoded string) []byte {
				t.Helper()
				packet, err := base64.StdEncoding.DecodeString(encoded)
				if err != nil {
					t.Fatal(err)
				}
				return packet
			}
			before, after := fixture(tc.before), fixture(tc.after)

			decoder, err := NewProvider().NewDecoder(protocol.CodecProfileH264Hardware)
			if err != nil {
				t.Fatal(err)
			}
			pictures := make(fallbackTestPresenter, 8)
			requestKeyFrame := make(chan struct{}, 8)
			pipeline := media.NewAsyncVideoDecoder(decoder, pictures, func() { requestKeyFrame <- struct{}{} })
			defer pipeline.Close()

			var sequence uint64
			feed := func(wire []byte, err error) {
				t.Helper()
				if err != nil {
					t.Fatal(err)
				}
				if err := pipeline.FeedStreamBytes(wire); err != nil {
					t.Fatal(err)
				}
			}
			configure := func(width, height uint32) {
				t.Helper()
				sequence++
				feed(protocol.EncodeVideoConfiguration(protocol.VideoEncoderConfiguration{
					Codec: tc.codec, Width: width, Height: height, FPSNum: 25, FPSDen: 1, BitrateBps: 500_000,
				}, sequence))
			}
			send := func(key bool, data []byte) uint64 {
				t.Helper()
				sequence++
				pts := sequence * 40
				feed(protocol.EncodeVideoWireMessage(protocol.VideoWireMessage{
					MessageType: protocol.VideoMsgFrame, Codec: tc.codec, Sequence: sequence,
					KeyFrame: key, TimestampMs: pts, DurationMs: 40, Payload: data,
				}))
				return pts
			}
			receive := func(width, height int, pts uint64) *media.DecodedFrame {
				t.Helper()
				select {
				case frame := <-pictures:
					if frame.Width != width || frame.Height != height || frame.Codec != tc.codec || frame.TimestampMs != pts {
						frame.Release()
						t.Fatalf("expected %dx%d frame at %d, received %dx%d at %d",
							width, height, pts, frame.Width, frame.Height, frame.TimestampMs)
					}
					return frame
				case <-time.After(5 * time.Second):
					t.Fatal("frame did not reach the presenter")
					return nil
				}
			}
			checkSoftware := func(frame *media.DecodedFrame, channel int) {
				t.Helper()
				defer frame.Release()
				i := (frame.Height/2)*frame.RGBAStride + (frame.Width/2)*4
				if frame.Hardware || frame.GPUHandle != 0 || frame.Format != media.FormatBGRA ||
					len(frame.RGBA) < i+4 || frame.RGBA[i+channel] < 180 || frame.RGBA[i+2-channel] > 60 {
					t.Fatal("expected the FFmpeg software picture in BGRA with the fixture's color")
				}
			}

			configure(64, 48)
			first := receive(64, 48, send(true, before))
			if first.GPUHandle == 0 {
				first.Release()
				t.Fatal("the initial frame did not come from VideoToolbox")
			}
			t.Logf("initial VideoToolbox frame hardware=%t", first.Hardware)
			first.Release()

			// A missing Annex-B start code reliably fails the VideoToolbox adapter.
			send(false, []byte{1, 2, 3})
			select {
			case <-requestKeyFrame:
			case <-time.After(5 * time.Second):
				t.Fatal("decoder did not request a recovery keyframe")
			}
			send(false, before)
			checkSoftware(receive(64, 48, send(true, before)), 2)

			configure(96, 64)
			send(false, after)
			checkSoftware(receive(96, 64, send(true, after)), 0)
		})
	}
}
