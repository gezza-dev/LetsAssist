package media

import (
	"errors"
	"slices"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

type recoveryProbeDecoder struct {
	slowMockDecoder
	configs []protocol.VideoEncoderConfiguration
	decode  func(protocol.VideoWireMessage) (*DecodedFrame, error)
}

func (d *recoveryProbeDecoder) Configure(cfg protocol.VideoEncoderConfiguration) error {
	d.configs = append(d.configs, cfg)
	return nil
}

func (d *recoveryProbeDecoder) Decode(msg protocol.VideoWireMessage) (*DecodedFrame, error) {
	return d.decode(msg)
}

func recoveryProbePacket(d *AsyncVideoDecoder, sequence uint64, key bool) {
	d.EnqueueMessage(protocol.VideoWireMessage{
		MessageType: protocol.VideoMsgFrame, Codec: protocol.VideoCodecH264,
		Sequence: sequence, TimestampMs: sequence * 10, KeyFrame: key, Payload: []byte{1},
	})
}

func TestAsyncVideoDecoderDiscardsBacklogOnDecoderFailure(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		const decodeTime = 40 * time.Millisecond
		var calls []uint64
		backend := &recoveryProbeDecoder{}
		backend.decode = func(msg protocol.VideoWireMessage) (*DecodedFrame, error) {
			calls = append(calls, msg.Sequence)
			time.Sleep(decodeTime)
			if msg.Sequence == 2 {
				return nil, errors.New("injected decoder failure")
			}
			return &DecodedFrame{TimestampMs: msg.TimestampMs}, nil
		}
		presenter := &countingPresenter{}
		var requests atomic.Int32
		decoder := NewAsyncVideoDecoder(backend, presenter, func() { requests.Add(1) })
		defer decoder.Close()
		recoveryProbePacket(decoder, 1, true)
		time.Sleep(decodeTime)
		synctest.Wait()

		recoveryProbePacket(decoder, 2, false)
		synctest.Wait()
		configSequence := uint64(MaxDecodeQueueItems + 2)
		for seq := uint64(3); seq < configSequence; seq++ {
			recoveryProbePacket(decoder, seq, false)
		}
		cfg := protocol.VideoEncoderConfiguration{Width: 960, Height: 540, FPSNum: 30, FPSDen: 1, BitrateBps: 1_000_000}
		config, err := protocol.EncodeVideoConfiguration(cfg, configSequence)
		if err != nil {
			t.Fatal(err)
		}
		if err := decoder.FeedStreamBytes(config); err != nil {
			t.Fatal(err)
		}
		time.Sleep(decodeTime)
		synctest.Wait()
		failedAt := time.Now()
		if !decoder.AwaitingKeyFrame() || requests.Load() != 1 || !slices.Equal(calls, []uint64{1, 2}) {
			t.Fatalf("after failure: awaiting=%t requests=%d decoded input=%v", decoder.AwaitingKeyFrame(), requests.Load(), calls)
		}
		if !slices.Equal(backend.configs, []protocol.VideoEncoderConfiguration{cfg}) {
			t.Fatalf("configuration lost: %v", backend.configs)
		}
		if got := decoder.recoveryDrops.Load(); got != MaxDecodeQueueItems {
			t.Fatalf("recovery drops = %d, want %d including the failed packet", got, MaxDecodeQueueItems)
		}

		recoveryProbePacket(decoder, configSequence+1, true)
		synctest.Wait()
		if !decoder.AwaitingKeyFrame() || requests.Load() != 1 {
			t.Fatalf("keyframe in flight: awaiting=%t requests=%d", decoder.AwaitingKeyFrame(), requests.Load())
		}
		time.Sleep(decodeTime)
		synctest.Wait()
		if decoder.AwaitingKeyFrame() || presenter.Stats().PresentedFrames != 2 || requests.Load() != 1 {
			t.Fatalf("after recovery: awaiting=%t presented=%d requests=%d",
				decoder.AwaitingKeyFrame(), presenter.Stats().PresentedFrames, requests.Load())
		}
		t.Logf("recovery after %v with %d keyframe request and %d obsolete queued frames discarded",
			time.Since(failedAt), requests.Load(), MaxDecodeQueueItems-1)
	})
}

func TestAsyncVideoDecoderAnInFlightKeyFrameCannotRecoverPastNewOverflow(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var calls []uint64
		released := false
		backend := &recoveryProbeDecoder{decode: func(msg protocol.VideoWireMessage) (*DecodedFrame, error) {
			calls = append(calls, msg.Sequence)
			frame := &DecodedFrame{TimestampMs: msg.TimestampMs}
			if msg.Sequence == 4 {
				time.Sleep(200 * time.Millisecond)
				frame.ReleaseFn = func() { released = true }
			}
			return frame, nil
		}}
		presenter := &countingPresenter{}
		var requests atomic.Int32
		decoder := NewAsyncVideoDecoder(backend, presenter, func() { requests.Add(1) })
		defer decoder.Close()
		recoveryProbePacket(decoder, 1, true)
		synctest.Wait()
		recoveryProbePacket(decoder, 3, false) // Lost sequence 2.
		synctest.Wait()
		recoveryProbePacket(decoder, 4, true)
		synctest.Wait()

		last := uint64(5 + MaxDecodeQueueItems)
		for seq := uint64(5); seq <= last; seq++ {
			recoveryProbePacket(decoder, seq, false)
		}
		synctest.Wait()
		if requests.Load() != 1 || !decoder.AwaitingKeyFrame() {
			t.Fatalf("overflow while decoding: requests=%d awaiting=%t", requests.Load(), decoder.AwaitingKeyFrame())
		}
		time.Sleep(200 * time.Millisecond)
		synctest.Wait()
		if requests.Load() != 2 || !decoder.AwaitingKeyFrame() || !released || presenter.Stats().PresentedFrames != 1 {
			t.Fatalf("obsolete keyframe completion: requests=%d awaiting=%t release=%t presented=%d",
				requests.Load(), decoder.AwaitingKeyFrame(), released, presenter.Stats().PresentedFrames)
		}
		recoveryProbePacket(decoder, last+1, true)
		recoveryProbePacket(decoder, last+2, false)
		synctest.Wait()
		if decoder.AwaitingKeyFrame() || !slices.Equal(calls, []uint64{1, 4, last + 1, last + 2}) {
			t.Fatalf("after new keyframe: awaiting=%t decoded input=%v", decoder.AwaitingKeyFrame(), calls)
		}
	})
}

func TestAsyncVideoDecoderWaitsForBufferedRecoveryPicture(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		backend := &recoveryProbeDecoder{decode: func(msg protocol.VideoWireMessage) (*DecodedFrame, error) {
			switch msg.Sequence {
			case 3, 7:
				return nil, nil // Accepted keyframes with no immediate output.
			case 4:
				return &DecodedFrame{TimestampMs: 10}, nil // Older buffered picture.
			case 5:
				return &DecodedFrame{TimestampMs: 30}, nil // The accepted keyframe.
			default:
				return &DecodedFrame{TimestampMs: msg.TimestampMs}, nil
			}
		}}
		presenter := &countingPresenter{}
		var requests atomic.Int32
		decoder := NewAsyncVideoDecoder(backend, presenter, func() { requests.Add(1) })
		defer decoder.Close()

		recoveryProbePacket(decoder, 1, true)
		recoveryProbePacket(decoder, 3, true) // The packet after the gap itself can recover.
		recoveryProbePacket(decoder, 4, false)
		synctest.Wait()
		if !decoder.AwaitingKeyFrame() || requests.Load() != 0 || presenter.Stats().PresentedFrames > 1 {
			t.Fatalf("buffered recovery: awaiting=%t requests=%d presented=%d",
				decoder.AwaitingKeyFrame(), requests.Load(), presenter.Stats().PresentedFrames)
		}
		before := presenter.Stats().PresentedFrames
		recoveryProbePacket(decoder, 5, false)
		synctest.Wait()
		if decoder.AwaitingKeyFrame() || presenter.Stats().PresentedFrames != before+1 {
			t.Fatal("decoder did not recover on output from the buffered keyframe")
		}

		recoveryProbePacket(decoder, 7, true)
		time.Sleep(recoveryPictureTimeout)
		synctest.Wait()
		if !decoder.AwaitingKeyFrame() || requests.Load() != 1 {
			t.Fatalf("buffered keyframe on idle desktop: awaiting=%t requests=%d", decoder.AwaitingKeyFrame(), requests.Load())
		}
		time.Sleep(2 * recoveryPictureTimeout)
		synctest.Wait()
		if requests.Load() != 1 {
			t.Fatalf("requested duplicate keyframes: %d", requests.Load())
		}
		recoveryProbePacket(decoder, 8, true)
		synctest.Wait()
		if decoder.AwaitingKeyFrame() {
			t.Fatal("freshly requested keyframe did not recover")
		}
	})
}
