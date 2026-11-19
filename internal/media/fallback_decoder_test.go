package media

import (
	"errors"
	"testing"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

type stubFallbackDecoder struct {
	hardware   bool
	openError  error
	decodeFail bool
	configs    []protocol.VideoEncoderConfiguration
	packets    []uint64
	closed     int
}

func (d *stubFallbackDecoder) Profile() protocol.VideoCodecProfile {
	return protocol.CodecProfileH264Hardware
}
func (d *stubFallbackDecoder) IsHardware() bool { return d.hardware }
func (d *stubFallbackDecoder) Configure(cfg protocol.VideoEncoderConfiguration) error {
	d.configs = append(d.configs, cfg)
	return d.openError
}
func (d *stubFallbackDecoder) Decode(msg protocol.VideoWireMessage) (*DecodedFrame, error) {
	d.packets = append(d.packets, msg.Sequence)
	if d.decodeFail {
		return nil, errors.New("decoder failure")
	}
	cfg := d.configs[len(d.configs)-1]
	return &DecodedFrame{Width: int(cfg.Width), Height: int(cfg.Height), Codec: cfg.Codec, Hardware: d.hardware}, nil
}
func (d *stubFallbackDecoder) Close() error {
	d.closed++
	return nil
}

func TestFallbackDecoderResumesFromKeyFrameAndStaysSoftware(t *testing.T) {
	primary := &stubFallbackDecoder{hardware: true}
	software := &stubFallbackDecoder{}
	decoder := NewFallbackDecoder(primary, software)
	defer decoder.Close()
	cfg := protocol.VideoEncoderConfiguration{
		Codec: protocol.VideoCodecHEVC, Width: 1920, Height: 1080, FPSNum: 30, FPSDen: 1, BitrateBps: 2_000_000,
	}
	if err := decoder.Configure(cfg); err != nil || !decoder.IsHardware() {
		t.Fatalf("initial hardware configuration: %v", err)
	}
	decode := func(seq uint64, key bool) (*DecodedFrame, error) {
		return decoder.Decode(protocol.VideoWireMessage{
			MessageType: protocol.VideoMsgFrame, Codec: cfg.Codec, Payload: []byte{1},
			Sequence: seq, KeyFrame: key,
		})
	}
	if frame, err := decode(1, true); err != nil || frame == nil || !frame.Hardware {
		t.Fatalf("initial frame = %+v, error = %v", frame, err)
	}
	primary.decodeFail = true
	if frame, err := decode(2, false); err == nil || frame != nil || decoder.IsHardware() {
		t.Fatalf("failed delta frame = %+v, error = %v", frame, err)
	}
	if frame, err := decode(3, false); err != nil || frame != nil || len(software.packets) != 0 {
		t.Fatalf("queued delta reached software: frame %+v, error %v, packets %v", frame, err, software.packets)
	}
	if frame, err := decode(4, true); err != nil || frame == nil || frame.Hardware || frame.Codec != cfg.Codec {
		t.Fatalf("recovery keyframe = %+v, error = %v", frame, err)
	}
	cfg.Width, cfg.Height = 1280, 720
	if err := decoder.Configure(cfg); err != nil || decoder.IsHardware() {
		t.Fatalf("software configuration after resize: %v", err)
	}
	if frame, err := decode(5, false); err != nil || frame != nil {
		t.Fatalf("delta immediately after resize = %+v, error = %v", frame, err)
	}
	if frame, err := decode(6, true); err != nil || frame == nil || frame.Width != 1280 || frame.Height != 720 {
		t.Fatalf("resized keyframe = %+v, error = %v", frame, err)
	}
	if len(primary.configs) != 1 || primary.closed != 1 || len(software.configs) != 2 {
		t.Fatalf("primary configurations = %d, closes = %d, software configurations = %d",
			len(primary.configs), primary.closed, len(software.configs))
	}
}

func TestFallbackDecoderRetriesTheKeyFrameAndHandlesOpenFailure(t *testing.T) {
	for _, failure := range []string{"open", "decode"} {
		t.Run(failure, func(t *testing.T) {
			primary := &stubFallbackDecoder{hardware: true}
			if failure == "open" {
				primary.openError = errors.New("hardware unavailable")
			} else {
				primary.decodeFail = true
			}
			decoder := NewFallbackDecoder(primary, &stubFallbackDecoder{})
			defer decoder.Close()
			cfg := protocol.VideoEncoderConfiguration{Width: 64, Height: 48, FPSNum: 30, FPSDen: 1, BitrateBps: 500_000}
			if err := decoder.Configure(cfg); err != nil {
				t.Fatal(err)
			}
			frame, err := decoder.Decode(protocol.VideoWireMessage{
				MessageType: protocol.VideoMsgFrame, KeyFrame: true, Payload: []byte{1},
			})
			if err != nil || frame == nil || frame.Hardware || decoder.IsHardware() {
				t.Fatalf("software keyframe = %+v, error = %v", frame, err)
			}
		})
	}
}
