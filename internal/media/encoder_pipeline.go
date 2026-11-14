package media

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

// FallbackEncoder wraps a primary (typically hardware) VideoEncoder and falls back
// automatically to a software VideoEncoder if Configure or Encode fails.
type FallbackEncoder struct {
	mu            sync.Mutex
	current       VideoEncoder
	swFactory     func() (VideoEncoder, error)
	lastCfg       EncoderConfig
	hasConfigured bool
	fellBack      bool
	OnFallback    func(newProfile protocol.VideoCodecProfile, reason error)
}

func NewFallbackEncoder(primary VideoEncoder, swFactory func() (VideoEncoder, error)) *FallbackEncoder {
	return &FallbackEncoder{
		current:   primary,
		swFactory: swFactory,
	}
}

func (f *FallbackEncoder) switchLocked(cause error) error {
	if f.fellBack || f.swFactory == nil {
		return cause
	}
	sw, err := f.swFactory()
	if err != nil {
		return errors.Join(cause, err)
	}
	if f.hasConfigured {
		cfg := f.lastCfg
		// Fallback to H.264 HW or SW updates wire codec to H.264.
		if sw.Profile() != protocol.CodecProfileHEVCHardware {
			cfg.Codec = protocol.VideoCodecH264
		}
		if cerr := sw.Configure(cfg); cerr != nil {
			_ = sw.Close()
			return errors.Join(cause, cerr)
		}
		f.lastCfg = cfg
	}
	if f.current != nil {
		_ = f.current.Close()
	}
	f.current = sw
	f.fellBack = true
	if f.OnFallback != nil {
		go f.OnFallback(sw.Profile(), cause)
	}
	return nil
}

func (f *FallbackEncoder) Configure(cfg EncoderConfig) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.lastCfg = cfg
	f.hasConfigured = true
	if f.current == nil {
		return f.switchLocked(errors.New("no primary encoder"))
	}
	if err := f.current.Configure(cfg); err != nil {
		return f.switchLocked(err)
	}
	return nil
}

func (f *FallbackEncoder) UpdateBitrate(bitrateBps uint32) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.lastCfg.BitrateBps = bitrateBps
	if f.current == nil {
		return errors.New("encoder closed")
	}
	return f.current.UpdateBitrate(bitrateBps)
}

func (f *FallbackEncoder) Encode(frame *RawFrame, forceKeyFrame bool) (*EncodedPacket, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.current == nil {
		return nil, errors.New("encoder closed")
	}
	pkt, err := f.current.Encode(frame, forceKeyFrame)
	if err == nil {
		return pkt, nil
	}
	if serr := f.switchLocked(err); serr != nil {
		return nil, serr
	}
	return f.current.Encode(frame, true)
}

func (f *FallbackEncoder) Profile() protocol.VideoCodecProfile {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.current == nil {
		return protocol.CodecProfileNone
	}
	return f.current.Profile()
}

func (f *FallbackEncoder) IsHardware() bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.current != nil && f.current.IsHardware()
}

func (f *FallbackEncoder) FellBack() bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.fellBack
}

func (f *FallbackEncoder) Close() error {
	f.mu.Lock()
	cur := f.current
	f.current = nil
	f.mu.Unlock()
	if cur != nil {
		return cur.Close()
	}
	return nil
}

// LatestFrameEncoder decouples screen capture from encoding with a 1-slot latest-frame
// mailbox: if capture produces a new frame while the encoder is still busy, any queued
// stale frame is released immediately and replaced, guaranteeing zero capture backlog!
type LatestFrameEncoder struct {
	encoder   VideoEncoder
	onEncoded func(pkt *EncodedPacket, err error)

	mu            sync.Mutex
	cond          *sync.Cond
	latest        *RawFrame
	pendingEnc    VideoEncoder
	pendingCfg    *EncoderConfig
	pendingBps    uint32
	hasPendingBps bool
	forceIDR      bool
	closed        bool
	encodeStartNs atomic.Int64
	droppedStale  atomic.Uint64
	doneCh        chan struct{}
}

func NewLatestFrameEncoder(enc VideoEncoder, onEncoded func(pkt *EncodedPacket, err error)) *LatestFrameEncoder {
	l := &LatestFrameEncoder{
		encoder:   enc,
		onEncoded: onEncoded,
		doneCh:    make(chan struct{}),
	}
	l.cond = sync.NewCond(&l.mu)
	go l.worker()
	return l
}

// Submit places frame in the 1-slot mailbox, releasing and replacing any unencoded frame.
func (l *LatestFrameEncoder) Submit(frame *RawFrame) {
	if frame == nil {
		return
	}
	var stale *RawFrame
	l.mu.Lock()
	if l.closed {
		l.mu.Unlock()
		frame.Release()
		return
	}
	if l.latest != nil {
		stale = l.latest
		l.droppedStale.Add(1)
	}
	l.latest = frame
	l.cond.Signal()
	l.mu.Unlock()

	if stale != nil {
		stale.Release()
	}
}

func (l *LatestFrameEncoder) RequestKeyFrame() {
	l.mu.Lock()
	l.forceIDR = true
	l.cond.Signal()
	l.mu.Unlock()
}

func (l *LatestFrameEncoder) Reconfigure(cfg EncoderConfig) {
	cp := cfg
	l.mu.Lock()
	l.pendingCfg = &cp
	l.forceIDR = true
	l.cond.Signal()
	l.mu.Unlock()
}

// SwitchEncoder swaps the underlying VideoEncoder on the worker goroutine and reconfigures it.
func (l *LatestFrameEncoder) SwitchEncoder(enc VideoEncoder, cfg EncoderConfig) {
	if enc == nil {
		return
	}
	cp := cfg
	var prevPending VideoEncoder
	l.mu.Lock()
	if l.closed {
		l.mu.Unlock()
		_ = enc.Close()
		return
	}
	prevPending = l.pendingEnc
	l.pendingEnc = enc
	l.pendingCfg = &cp
	l.forceIDR = true
	l.cond.Signal()
	l.mu.Unlock()

	if prevPending != nil {
		_ = prevPending.Close()
	}
}

func (l *LatestFrameEncoder) UpdateBitrate(bps uint32) {
	l.mu.Lock()
	l.pendingBps = bps
	l.hasPendingBps = true
	l.cond.Signal()
	l.mu.Unlock()
}

// RunningEncodeDuration returns how long the current Encode call has been executing, or 0 if idle.
func (l *LatestFrameEncoder) RunningEncodeDuration() time.Duration {
	start := l.encodeStartNs.Load()
	if start == 0 {
		return 0
	}
	d := time.Now().UnixNano() - start
	if d < 0 {
		return 0
	}
	return time.Duration(d)
}

func (l *LatestFrameEncoder) DroppedStaleFrames() uint64 {
	return l.droppedStale.Load()
}

func (l *LatestFrameEncoder) Close() error {
	var stale *RawFrame
	var pendingEnc VideoEncoder
	l.mu.Lock()
	if !l.closed {
		l.closed = true
		stale = l.latest
		l.latest = nil
		pendingEnc = l.pendingEnc
		l.pendingEnc = nil
		l.cond.Broadcast()
	}
	l.mu.Unlock()
	if stale != nil {
		stale.Release()
	}
	if pendingEnc != nil {
		_ = pendingEnc.Close()
	}
	<-l.doneCh
	return l.encoder.Close()
}

func (l *LatestFrameEncoder) worker() {
	defer close(l.doneCh)
	for {
		l.mu.Lock()
		for !l.closed && l.latest == nil && l.pendingEnc == nil && l.pendingCfg == nil && !l.hasPendingBps {
			l.cond.Wait()
		}
		if l.closed {
			l.mu.Unlock()
			return
		}
		newEnc := l.pendingEnc
		l.pendingEnc = nil
		cfg := l.pendingCfg
		l.pendingCfg = nil
		hasBps := l.hasPendingBps
		bps := l.pendingBps
		l.hasPendingBps = false
		frame := l.latest
		l.latest = nil
		forceIDR := l.forceIDR
		if frame != nil {
			l.forceIDR = false
		}
		l.mu.Unlock()

		if newEnc != nil {
			if l.encoder != nil {
				_ = l.encoder.Close()
			}
			l.encoder = newEnc
		}
		if cfg != nil {
			if err := l.encoder.Configure(*cfg); err != nil && l.onEncoded != nil {
				l.onEncoded(nil, err)
			}
		}
		if hasBps {
			_ = l.encoder.UpdateBitrate(bps)
		}
		if frame != nil {
			l.encodeStartNs.Store(time.Now().UnixNano())
			t0 := time.Now()
			pkt, err := l.encoder.Encode(frame, forceIDR)
			encDur := time.Since(t0)
			l.encodeStartNs.Store(0)
			frame.Release()

			if pkt != nil && pkt.EncodeDuration == 0 {
				pkt.EncodeDuration = encDur
			}
			if l.onEncoded != nil {
				l.onEncoded(pkt, err)
			}
		}
	}
}

// VideoStreamWriter serializes encoded packets and codec/dimension reconfigurations into valid LAV1 wire messages.
type VideoStreamWriter struct {
	mu         sync.Mutex
	seq        uint64
	configured bool
	lastCfg    protocol.VideoEncoderConfiguration
}

func evenDim(v int) uint32 {
	if v < 2 {
		return 2
	}
	if v%2 != 0 {
		v--
	}
	return uint32(v)
}

// PackFrame emits an optional LAV1 Configuration header (if stream config changed) followed by the LAV1 Frame wire bytes.
func (w *VideoStreamWriter) PackFrame(pkt *EncodedPacket, fps uint32, bitrateBps uint32) ([][]byte, error) {
	if pkt == nil || len(pkt.Payload) == 0 {
		return nil, nil
	}
	if fps == 0 {
		fps = 30
	}
	if bitrateBps < 50_000 {
		bitrateBps = 1_000_000
	}
	cfg := protocol.VideoEncoderConfiguration{
		Codec:      pkt.Codec,
		Width:      evenDim(pkt.Width),
		Height:     evenDim(pkt.Height),
		FPSNum:     fps,
		FPSDen:     1,
		BitrateBps: bitrateBps,
	}

	w.mu.Lock()
	defer w.mu.Unlock()

	var out [][]byte
	needConfig := !w.configured ||
		w.lastCfg.Codec != cfg.Codec ||
		w.lastCfg.Width != cfg.Width ||
		w.lastCfg.Height != cfg.Height ||
		w.lastCfg.FPSNum != cfg.FPSNum
	if needConfig {
		cfgBytes, err := protocol.EncodeVideoConfiguration(cfg, w.seq)
		if err != nil {
			return nil, err
		}
		w.seq++
		w.configured = true
		w.lastCfg = cfg
		out = append(out, cfgBytes)
	}

	frameBytes, err := protocol.EncodeVideoWireMessage(protocol.VideoWireMessage{
		MessageType: protocol.VideoMsgFrame,
		Codec:       pkt.Codec,
		KeyFrame:    pkt.KeyFrame,
		Sequence:    w.seq,
		TimestampMs: pkt.TimestampMs,
		DurationMs:  pkt.DurationMs,
		Payload:     pkt.Payload,
	})
	if err != nil {
		return nil, err
	}
	w.seq++
	out = append(out, frameBytes)
	return out, nil
}

// PackEndOfStream emits the final LAV1 EndOfStream message if at least one configuration was sent.
func (w *VideoStreamWriter) PackEndOfStream() ([]byte, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if !w.configured {
		return nil, nil
	}
	eos, err := protocol.EncodeVideoWireMessage(protocol.VideoWireMessage{
		MessageType: protocol.VideoMsgEndOfStream,
		Codec:       w.lastCfg.Codec,
		Sequence:    w.seq,
	})
	if err == nil {
		w.seq++
	}
	return eos, err
}

// SenderPipelineHooks connects SenderPipeline to session/QUIC transport sinks.
type SenderPipelineHooks struct {
	SendVideo         func(wire []byte) error
	PendingVideoBytes func() uint64
	SendCursor        func(cur protocol.RemoteCursorState) error
	SendActivity      func(act protocol.VideoSenderActivity) error
}

// SenderPipeline runs the screen-capture loop, adaptive pacing/bitrate controller,
// static-desktop refinement, cursor updates, and LatestFrameEncoder.
type SenderPipeline struct {
	capturer ScreenCapturer
	latest   *LatestFrameEncoder
	writer   VideoStreamWriter
	hooks    SenderPipelineHooks

	mu          sync.Mutex
	bc          *BitrateController
	recovery    StaticDesktopRecovery
	codec       protocol.VideoCodec
	preset      QualityPreset
	width       int
	height      int
	lastFrameMs uint64
	wasIdle     bool
	cancel      context.CancelFunc
	doneCh      chan struct{}
}

func NewSenderPipeline(
	capturer ScreenCapturer,
	encoder VideoEncoder,
	codec protocol.VideoCodec,
	preset QualityPreset,
	initW, initH int,
	hooks SenderPipelineHooks,
) *SenderPipeline {
	now := time.Now()
	p := &SenderPipeline{
		capturer: capturer,
		hooks:    hooks,
		bc:       NewBitrateController(preset, initW, initH, now),
		codec:    codec,
		preset:   preset,
		width:    initW,
		height:   initH,
		doneCh:   make(chan struct{}),
	}
	p.latest = NewLatestFrameEncoder(encoder, p.onEncodedPacket)
	p.latest.Reconfigure(EncoderConfig{
		Codec:      codec,
		Width:      int(evenDim(initW)),
		Height:     int(evenDim(initH)),
		FPS:        p.bc.TargetFPS(),
		BitrateBps: p.bc.BitrateBps(),
	})
	return p
}

func (p *SenderPipeline) Start(parent context.Context) {
	ctx, cancel := context.WithCancel(parent)
	p.mu.Lock()
	p.cancel = cancel
	p.mu.Unlock()
	go p.captureLoop(ctx)
}

func (p *SenderPipeline) RequestKeyFrame() {
	p.latest.RequestKeyFrame()
}

func (p *SenderPipeline) SetQualityPreset(preset QualityPreset, width, height int) {
	p.mu.Lock()
	if width <= 0 || height <= 0 {
		width, height = p.width, p.height
	} else {
		p.width, p.height = width, height
	}
	p.preset = preset
	bps := p.bc.SetPreset(preset, width, height, time.Now())
	fps := p.bc.TargetFPS()
	codec := p.codec
	p.mu.Unlock()
	p.latest.Reconfigure(EncoderConfig{
		Codec:      codec,
		Width:      int(evenDim(width)),
		Height:     int(evenDim(height)),
		FPS:        fps,
		BitrateBps: bps,
	})
}

func (p *SenderPipeline) SwitchEncoder(enc VideoEncoder, codec protocol.VideoCodec) {
	p.mu.Lock()
	p.codec = codec
	w, h := p.width, p.height
	fps := p.bc.TargetFPS()
	bps := p.bc.BitrateBps()
	p.mu.Unlock()
	p.latest.SwitchEncoder(enc, EncoderConfig{
		Codec:      codec,
		Width:      int(evenDim(w)),
		Height:     int(evenDim(h)),
		FPS:        fps,
		BitrateBps: bps,
	})
}

func (p *SenderPipeline) OnReceiverFeedback(fb protocol.VideoReceiverFeedback) {
	var pending uint64
	if p.hooks.PendingVideoBytes != nil {
		pending = p.hooks.PendingVideoBytes()
	}
	runDur := p.latest.RunningEncodeDuration()

	p.mu.Lock()
	bpsChanged, _ := p.bc.ObserveFeedback(fb, pending, runDur)
	newBps := p.bc.BitrateBps()
	healthy := fb.CpuPercentTenths < PressureElevatedCPUTenths && fb.DisplayQueueMs < 150
	refine := p.recovery.ObserveIdle(time.Now(), healthy)
	p.mu.Unlock()

	if bpsChanged {
		p.latest.UpdateBitrate(newBps)
	}
	if refine {
		p.latest.RequestKeyFrame()
	}
}

func (p *SenderPipeline) Close() error {
	p.mu.Lock()
	cancel := p.cancel
	p.mu.Unlock()
	if cancel != nil {
		cancel()
		<-p.doneCh
	}
	err1 := p.latest.Close()
	if eos, err := p.writer.PackEndOfStream(); err == nil && len(eos) > 0 && p.hooks.SendVideo != nil {
		_ = p.hooks.SendVideo(eos)
	}
	err2 := p.capturer.Close()
	return errors.Join(err1, err2)
}

func (p *SenderPipeline) onEncodedPacket(pkt *EncodedPacket, err error) {
	if err != nil || pkt == nil {
		return
	}
	p.mu.Lock()
	p.bc.Pressure().RecordEncodeDuration(pkt.EncodeDuration)
	fps := p.bc.TargetFPS()
	bps := p.bc.BitrateBps()
	p.lastFrameMs = pkt.TimestampMs
	p.mu.Unlock()

	chunks, perr := p.writer.PackFrame(pkt, fps, bps)
	if perr != nil || p.hooks.SendVideo == nil {
		return
	}
	for _, chunk := range chunks {
		if serr := p.hooks.SendVideo(chunk); serr != nil {
			return
		}
	}
}

func (p *SenderPipeline) captureLoop(ctx context.Context) {
	defer close(p.doneCh)
	var lastCursor protocol.RemoteCursorState
	var haveCursor bool

	for {
		select {
		case <-ctx.Done():
			return
		default:
		}

		p.mu.Lock()
		profInterval := time.Second / time.Duration(max(1, p.bc.TargetFPS()))
		pacing := p.bc.Pressure().PacingInterval(profInterval)
		p.mu.Unlock()

		t0 := time.Now()
		frame, cur, changed, err := p.capturer.CaptureFrame(ctx)
		if err != nil {
			if ctx.Err() != nil {
				return
			}
			time.Sleep(25 * time.Millisecond)
			continue
		}

		if p.hooks.SendCursor != nil && (!haveCursor ||
			cur.Visible != lastCursor.Visible ||
			cur.NormX != lastCursor.NormX ||
			cur.NormY != lastCursor.NormY ||
			cur.Shape != lastCursor.Shape ||
			cur.ImageID != lastCursor.ImageID) {
			_ = p.hooks.SendCursor(cur)
			lastCursor = cur
			haveCursor = true
		}

		now := time.Now()
		if changed && frame != nil {
			var reconf *EncoderConfig
			p.mu.Lock()
			if frame.Width > 0 && frame.Height > 0 &&
				(evenDim(frame.Width) != evenDim(p.width) || evenDim(frame.Height) != evenDim(p.height)) {
				p.width = frame.Width
				p.height = frame.Height
				bps := p.bc.SetPreset(p.preset, p.width, p.height, now)
				reconf = &EncoderConfig{
					Codec:      p.codec,
					Width:      int(evenDim(p.width)),
					Height:     int(evenDim(p.height)),
					FPS:        p.bc.TargetFPS(),
					BitrateBps: bps,
				}
			}
			p.recovery.RecordMotionFrame(now)
			wasIdle := p.wasIdle
			p.wasIdle = false
			lastMs := p.lastFrameMs
			p.mu.Unlock()

			if reconf != nil {
				p.latest.Reconfigure(*reconf)
			}
			if wasIdle && p.hooks.SendActivity != nil {
				_ = p.hooks.SendActivity(protocol.VideoSenderActivity{
					Idle:                 false,
					LastFrameTimestampMs: lastMs,
				})
			}
			p.latest.Submit(frame)
		} else {
			if frame != nil {
				frame.Release()
			}
			p.mu.Lock()
			if !p.wasIdle && p.lastFrameMs > 0 && now.Sub(p.recovery.lastMotionAt) >= StaticIdleThreshold {
				p.wasIdle = true
				lastMs := p.lastFrameMs
				p.mu.Unlock()
				if p.hooks.SendActivity != nil {
					_ = p.hooks.SendActivity(protocol.VideoSenderActivity{
						Idle:                 true,
						LastFrameTimestampMs: lastMs,
					})
				}
			} else {
				p.mu.Unlock()
			}
		}

		if elapsed := time.Since(t0); elapsed < pacing {
			timer := time.NewTimer(pacing - elapsed)
			select {
			case <-ctx.Done():
				timer.Stop()
				return
			case <-timer.C:
			}
		}
	}
}
