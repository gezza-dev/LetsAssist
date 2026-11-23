package media

import (
	"errors"
	"fmt"
	"sync"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

// ErrDecoderAwaitingKeyFrame signals that the replacement decoder is open and
// needs a keyframe before it can continue playback.
var ErrDecoderAwaitingKeyFrame = errors.New("fallback video decoder awaiting a keyframe")

// FallbackDecoder switches to software for the rest of the viewer session
// when the primary decoder fails. Both backends decode the same wire codec.
type FallbackDecoder struct {
	mu       sync.Mutex
	primary  VideoDecoder
	software VideoDecoder
	active   VideoDecoder
	cfg      protocol.VideoEncoderConfiguration

	configured    bool
	usingSoftware bool
	waitKeyFrame  bool
}

func NewFallbackDecoder(primary, software VideoDecoder) *FallbackDecoder {
	return &FallbackDecoder{primary: primary, software: software, active: primary}
}

func (d *FallbackDecoder) Profile() protocol.VideoCodecProfile {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.active.Profile()
}

func (d *FallbackDecoder) NeedsKeyFrame() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.waitKeyFrame
}

func (d *FallbackDecoder) IsHardware() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.configured && d.active.IsHardware()
}

func (d *FallbackDecoder) Configure(cfg protocol.VideoEncoderConfiguration) error {
	if err := cfg.Validate(); err != nil {
		return err
	}
	d.mu.Lock()
	defer d.mu.Unlock()

	if d.usingSoftware && d.cfg.Codec != 0 && cfg.Codec != d.cfg.Codec {
		// Switching to a different wire codec retries hardware decoding cleanly.
		_ = d.software.Close()
		d.active = d.primary
		d.usingSoftware = false
		d.waitKeyFrame = false
	}
	d.cfg = cfg
	d.configured = false
	if err := d.active.Configure(cfg); err != nil {
		if d.usingSoftware {
			return err
		}
		return d.switchToSoftware(err)
	}
	d.configured = true
	d.waitKeyFrame = d.usingSoftware
	return nil
}

// switchToSoftware is called with d.mu held. Keep the primary available if
// the optional runtime can't be loaded or rejects this configuration.
func (d *FallbackDecoder) switchToSoftware(cause error) error {
	if err := d.software.Configure(d.cfg); err != nil {
		return errors.Join(cause, err)
	}
	_ = d.primary.Close()
	d.active = d.software
	d.configured, d.usingSoftware, d.waitKeyFrame = true, true, true
	return nil
}

func (d *FallbackDecoder) Decode(msg protocol.VideoWireMessage) (*DecodedFrame, error) {
	if msg.MessageType != protocol.VideoMsgFrame || len(msg.Payload) == 0 {
		return nil, nil
	}
	d.mu.Lock()
	defer d.mu.Unlock()

	if !d.configured || msg.Codec != d.cfg.Codec {
		return nil, errors.New("video decoder has no configuration for this codec")
	}
	// The async queue can already contain delta frames when the backend fails.
	if d.waitKeyFrame && !msg.KeyFrame {
		return nil, nil
	}
	frame, err := d.active.Decode(msg)
	if err == nil {
		d.waitKeyFrame = false
		return frame, nil
	}
	frame.Release()
	if d.usingSoftware {
		d.waitKeyFrame = true
		return nil, err
	}
	if switchErr := d.switchToSoftware(err); switchErr != nil {
		return nil, switchErr
	}
	if !msg.KeyFrame {
		return nil, fmt.Errorf("%w after hardware failure: %w", ErrDecoderAwaitingKeyFrame, err)
	}
	frame, err = d.active.Decode(msg)
	if err != nil {
		frame.Release()
		return nil, err
	}
	d.waitKeyFrame = false
	return frame, nil
}

func (d *FallbackDecoder) Close() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.configured = false
	if d.usingSoftware {
		return d.software.Close()
	}
	return errors.Join(d.primary.Close(), d.software.Close())
}
