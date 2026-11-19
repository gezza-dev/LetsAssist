//go:build windows

package windows

import (
	"encoding/base64"
	"errors"
	"os"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

func TestDecodeFFmpegPacketRetriesAndDrains(t *testing.T) {
	sends, reads, released := 0, 0, 0
	frame, err := decodeFFmpegPacket(func() int32 {
		sends++
		if sends == 1 {
			return 1
		}
		return 0
	}, func() (*media.DecodedFrame, error) {
		reads++
		switch reads {
		case 2, 5:
			return nil, nil
		default:
			return &media.DecodedFrame{TimestampMs: uint64(reads), ReleaseFn: func() { released++ }}, nil
		}
	})
	if err != nil || frame == nil || frame.TimestampMs != 4 || sends != 2 || reads != 5 || released != 2 {
		t.Fatalf("unexpected decode result: frame=%v sends=%d reads=%d released=%d err=%v", frame, sends, reads, released, err)
	}
	frame.Release()
}

func TestDecodeFFmpegPacketFailsAfterUnacceptedRetry(t *testing.T) {
	sends, reads, released := 0, 0, 0
	frame, err := decodeFFmpegPacket(func() int32 { sends++; return 1 }, func() (*media.DecodedFrame, error) {
		reads++
		if reads == 1 {
			return &media.DecodedFrame{ReleaseFn: func() { released++ }}, nil
		}
		return nil, nil
	})
	if err == nil || frame != nil || sends != 2 || released != 1 {
		t.Fatalf("unexpected stalled decode result: frame=%v sends=%d released=%d err=%v", frame, sends, released, err)
	}
}

type faultingHardwareDecoder struct{}

func (*faultingHardwareDecoder) Configure(protocol.VideoEncoderConfiguration) error { return nil }
func (*faultingHardwareDecoder) Close() error                                       { return nil }
func (*faultingHardwareDecoder) IsHardware() bool                                   { return true }
func (*faultingHardwareDecoder) Profile() protocol.VideoCodecProfile {
	return protocol.CodecProfileHEVCHardware
}

func (*faultingHardwareDecoder) Decode(msg protocol.VideoWireMessage) (*media.DecodedFrame, error) {
	if msg.KeyFrame {
		return &media.DecodedFrame{Width: 64, Height: 48, TimestampMs: msg.TimestampMs, Codec: msg.Codec, Hardware: true}, nil
	}
	return nil, errors.New("injected D3D11VA decode failure")
}

type decoderTestPresenter chan *media.DecodedFrame

func (p decoderTestPresenter) Present(frame *media.DecodedFrame) { p <- frame }
func (decoderTestPresenter) Close()                              {}
func (decoderTestPresenter) Stats() media.PresenterStats         { return media.PresenterStats{} }

func TestWindowsHEVCSoftwareRecoveryWithoutReconnect(t *testing.T) {
	if os.Getenv("LETSASSIST_TEST_WINDOWS_FFMPEG") != "1" {
		t.Skip("set LETSASSIST_TEST_WINDOWS_FFMPEG=1 with the release FFmpeg DLLs next to the test binary")
	}
	dll := loadFFmpegDLL()
	if dll.err != nil {
		t.Fatal(dll.err)
	}
	software := &winDecoder{dll: dll, profile: protocol.CodecProfileHEVCSoftware}
	primary := &faultingHardwareDecoder{}
	decoder := &windowsVideoDecoder{primary: media.NewFallbackDecoder(primary, software), mf: &mfDLL{}}
	frames := make(decoderTestPresenter, 4)
	requests := make(chan struct{}, 4)
	pipeline := media.NewAsyncVideoDecoder(decoder, frames, func() { requests <- struct{}{} })
	defer pipeline.Close()

	var sequence uint64
	feed := func(data []byte, err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
		if err := pipeline.FeedStreamBytes(data); err != nil {
			t.Fatal(err)
		}
	}
	configure := func(w, h uint32) {
		t.Helper()
		sequence++
		feed(protocol.EncodeVideoConfiguration(protocol.VideoEncoderConfiguration{
			Codec: protocol.VideoCodecHEVC, Width: w, Height: h, FPSNum: 25, FPSDen: 1, BitrateBps: 500_000,
		}, sequence))
	}
	send := func(key bool, annexB string) uint64 {
		t.Helper()
		packet, err := base64.StdEncoding.DecodeString(annexB)
		if err != nil {
			t.Fatal(err)
		}
		sequence++
		pts := sequence * 40
		feed(protocol.EncodeVideoWireMessage(protocol.VideoWireMessage{
			MessageType: protocol.VideoMsgFrame, Codec: protocol.VideoCodecHEVC, Sequence: sequence,
			KeyFrame: key, TimestampMs: pts, DurationMs: 40, Payload: packet,
		}))
		return pts
	}
	receive := func(w, h int, pts uint64, hardware bool, channel int) {
		t.Helper()
		select {
		case frame := <-frames:
			defer frame.Release()
			if frame.Width != w || frame.Height != h || frame.TimestampMs != pts ||
				frame.Codec != protocol.VideoCodecHEVC || frame.Hardware != hardware {
				t.Fatalf("unexpected output: %dx%d pts=%d codec=%v hardware=%t",
					frame.Width, frame.Height, frame.TimestampMs, frame.Codec, frame.Hardware)
			}
			if !hardware {
				rgba := make([]byte, w*h*4)
				interop := winGPUInterop{dll: dll}
				i := ((h/2)*w + w/2) * 4
				if !interop.MaterializeGPUSurfaceRGBA(frame.GPUHandle, w, h, rgba, w*4) ||
					rgba[i+channel] < 180 || rgba[i+2-channel] > 60 {
					t.Fatal("software frame did not materialize in the expected color")
				}
			}
		case <-time.After(5 * time.Second):
			t.Fatal("no decoded frame")
		}
	}

	// Synthetic red 64x48 and blue 96x64 HEVC Main Annex-B IDRs.
	const before = "AAAAAUABDAH//wFgAAADAJAAAAMAAAMAHpKAkAAAAAFCAQEBYAAAAwCQAAADAAADAB6gIIMWWSrkyvAWgIAAAAMAgAAADIQAAAABRAHBc9CJAAABKAGvHYDwDgj/45g/lLwuaj04u0p4"
	const after = "AAAAAUABDAH//wFgAAADAJAAAAMAAAMAHpKAkAAAAAFCAQEBYAAAAwCQAAADAAADAB6gMIEFlkqSTK8BaAgAAAMACAAAAwDIQAAAAAFEAcFytCJAAAABKAGvHYD3z4D/+JD6O3eHlpa6/zOA"
	configure(64, 48)
	receive(64, 48, send(true, before), true, 0)
	send(false, "AQID")
	select {
	case <-requests:
	case <-time.After(5 * time.Second):
		t.Fatal("no recovery keyframe request")
	}
	send(false, before)
	receive(64, 48, send(true, before), false, 0)
	configure(96, 64)
	send(false, after)
	receive(96, 64, send(true, after), false, 2)
}
