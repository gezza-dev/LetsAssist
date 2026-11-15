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
	refresh       bool
	resetCapture  chan struct{}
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
	l.submit(frame, false)
}

func (l *LatestFrameEncoder) submit(frame *RawFrame, forceKeyFrame bool) {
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
	l.forceIDR = l.forceIDR || forceKeyFrame
	l.cond.Signal()
	l.mu.Unlock()

	if stale != nil {
		stale.Release()
	}
}

func (l *LatestFrameEncoder) RequestKeyFrame() {
	l.mu.Lock()
	l.forceIDR = true
	l.refresh = true
	l.cond.Signal()
	l.mu.Unlock()
}

// ResetCapture drains the current encode and discards frames from the old display geometry.
func (l *LatestFrameEncoder) ResetCapture() {
	l.mu.Lock()
	if l.closed {
		l.mu.Unlock()
		return
	}
	for l.resetCapture != nil && !l.closed {
		l.cond.Wait()
	}
	if l.closed {
		l.mu.Unlock()
		return
	}
	done := make(chan struct{})
	l.resetCapture = done
	l.cond.Signal()
	l.mu.Unlock()
	select {
	case <-done:
	case <-l.doneCh:
	}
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
	var retained *RawFrame
	defer func() { retained.Release() }()
	var lastTimestamp uint64
	var haveTimestamp bool
	for {
		l.mu.Lock()
		for !l.closed && l.latest == nil && l.pendingEnc == nil && l.pendingCfg == nil && !l.hasPendingBps &&
			l.resetCapture == nil && !(l.refresh && retained != nil) {
			l.cond.Wait()
		}
		if l.closed {
			l.mu.Unlock()
			return
		}
		if done := l.resetCapture; done != nil {
			stale := l.latest
			l.latest = nil
			l.refresh = false
			l.forceIDR = true
			l.mu.Unlock()
			stale.Release()
			retained.Release()
			retained = nil
			l.mu.Lock()
			l.resetCapture = nil
			close(done)
			l.cond.Broadcast()
			l.mu.Unlock()
			continue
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
		isNewFrame := frame != nil
		if frame == nil && l.refresh {
			frame = retained
		}
		forceIDR := l.forceIDR
		if frame != nil {
			l.forceIDR, l.refresh = false, false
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
			if isNewFrame {
				retained.Release()
				retained = frame
			}
			if pkt != nil {
				if haveTimestamp && pkt.TimestampMs <= lastTimestamp {
					pkt.TimestampMs = lastTimestamp + 1
				}
				lastTimestamp, haveTimestamp = pkt.TimestampMs, true
				if pkt.EncodeDuration == 0 {
					pkt.EncodeDuration = encDur
				}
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

func (w *VideoStreamWriter) invalidateConfiguration() {
	w.mu.Lock()
	w.configured = false
	w.mu.Unlock()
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

// SenderTransportSample contains cumulative QUIC write counters.
type SenderTransportSample struct {
	SubmittedBytes, CompletedBytes, CanceledSends, PendingBytes uint64
}

// SenderPipelineHooks connects video production to the session transport.
type SenderPipelineHooks struct {
	SendVideo         func(wire []byte) error
	PendingVideoBytes func() uint64
	SendCursor        func(cur protocol.RemoteCursorState) error
	SendActivity      func(act protocol.VideoSenderActivity) error
	TransportSample   func() SenderTransportSample
	CPUPercentTenths  func() uint16
	OnError           func(error)
	ConstrainedRelay  bool
	EmbeddedCursor    bool
}

type SenderPipeline struct {
	capturer ScreenCapturer
	output   OutputControlledCapture
	latest   *LatestFrameEncoder
	writer   VideoStreamWriter
	hooks    SenderPipelineHooks

	captureMu     sync.Mutex
	captureClosed bool
	applied       CaptureOutput
	configured    bool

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
	wake        chan struct{}
	fail        sync.Once

	lastSample        SenderTransportSample
	lastSampleAt      time.Time
	motionSinceSample int
	lastRefresh       time.Time
	sendBlocked       bool
	needKeyFrame      bool
	refineRemaining   int
	refineExpires     time.Time
}

func NewSenderPipeline(capturer ScreenCapturer, encoder VideoEncoder, codec protocol.VideoCodec,
	preset QualityPreset, initW, initH int, hooks SenderPipelineHooks) *SenderPipeline {
	now := time.Now()
	p := &SenderPipeline{
		capturer:     capturer,
		hooks:        hooks,
		bc:           NewBitrateController(preset, initW, initH, now),
		codec:        codec,
		preset:       preset,
		width:        initW,
		height:       initH,
		doneCh:       make(chan struct{}),
		wake:         make(chan struct{}, 1),
		lastSampleAt: now,
	}
	p.output, _ = capturer.(OutputControlledCapture)
	if p.output != nil {
		p.bc.desktop, p.bc.constrained = true, hooks.ConstrainedRelay
		p.bc.SetPreset(preset, initW, initH, now)
	}
	if hooks.TransportSample != nil {
		p.lastSample = hooks.TransportSample()
	}
	p.latest = NewLatestFrameEncoder(encoder, p.onEncodedPacket)
	if p.output == nil {
		p.latest.Reconfigure(p.encoderConfigLocked())
		p.configured = true
	}
	return p
}

func (p *SenderPipeline) encoderConfigLocked() EncoderConfig {
	return EncoderConfig{Codec: p.codec, Width: int(evenDim(p.width)), Height: int(evenDim(p.height)),
		FPS: p.bc.TargetFPS(), BitrateBps: p.bc.BitrateBps()}
}

func (p *SenderPipeline) Start(parent context.Context) {
	ctx, cancel := context.WithCancel(parent)
	p.mu.Lock()
	p.cancel = cancel
	p.mu.Unlock()
	go p.captureLoop(ctx)
}

func (p *SenderPipeline) wakeCapture() {
	select {
	case p.wake <- struct{}{}:
	default:
	}
}

func (p *SenderPipeline) RequestKeyFrame() {
	p.mu.Lock()
	p.needKeyFrame = true
	p.mu.Unlock()
	p.wakeCapture()
}

func (p *SenderPipeline) SetQualityPreset(preset QualityPreset, width, height int) {
	p.captureMu.Lock()
	defer p.captureMu.Unlock()
	p.mu.Lock()
	if p.output == nil && width > 0 && height > 0 {
		p.width, p.height = width, height
	}
	p.preset = preset
	p.bc.SetPreset(preset, p.width, p.height, time.Now())
	cfg := p.encoderConfigLocked()
	p.mu.Unlock()

	if p.output == nil {
		p.latest.Reconfigure(cfg)
		p.RequestKeyFrame()
	} else {
		p.applied = CaptureOutput{}
		p.wakeCapture()
	}
}

func (p *SenderPipeline) SwitchEncoder(enc VideoEncoder, codec protocol.VideoCodec) {
	p.captureMu.Lock()
	defer p.captureMu.Unlock()
	p.mu.Lock()
	p.codec = codec
	cfg := p.encoderConfigLocked()
	p.mu.Unlock()
	p.latest.SwitchEncoder(enc, cfg)
	p.RequestKeyFrame()
}

func (p *SenderPipeline) OnReceiverFeedback(fb protocol.VideoReceiverFeedback) {
	now := time.Now()
	var stats SenderTransportSample
	if p.hooks.TransportSample != nil {
		stats = p.hooks.TransportSample()
	} else if p.hooks.PendingVideoBytes != nil {
		stats.PendingBytes = p.hooks.PendingVideoBytes()
	}
	var cpu uint16
	if p.hooks.CPUPercentTenths != nil {
		cpu = p.hooks.CPUPercentTenths()
	}

	p.mu.Lock()
	p.bc.Pressure().SetCPUPercentTenths(cpu)
	initial := p.bc.BitrateBps()
	if p.hooks.TransportSample != nil {
		p.bc.ObserveStartup(StartupWindowSample{
			Now: now, Window: now.Sub(p.lastSampleAt), MotionFrames: p.motionSinceSample,
			SentBytes: stats.SubmittedBytes - p.lastSample.SubmittedBytes,
			DoneBytes: stats.CompletedBytes - p.lastSample.CompletedBytes, PendingBytes: stats.PendingBytes,
			Blocked: p.sendBlocked || stats.CanceledSends != p.lastSample.CanceledSends || receiverPressure(fb) != CongestionClear,
		})
	}
	p.lastSampleAt, p.lastSample = now, stats
	p.motionSinceSample, p.sendBlocked = 0, false

	_, resized := p.bc.ObserveFeedback(fb, stats.PendingBytes, p.latest.RunningEncodeDuration())
	newBps := p.bc.BitrateBps()
	healthy := receiverPressure(fb) == CongestionClear && stats.PendingBytes == 0 &&
		p.bc.Pressure().Congestion(p.latest.RunningEncodeDuration()) == CongestionClear
	refresh := p.recovery.ObserveIdle(now, healthy)
	if refresh && p.refineRemaining == 0 {
		p.refineRemaining, p.refineExpires = 3, now.Add(5*time.Second)
	}
	if newBps != initial && !resized {
		p.latest.UpdateBitrate(newBps)
	}
	p.mu.Unlock()

	if refresh || resized {
		p.wakeCapture()
	}
}

// ChangeDisplayMode discards old surface references before applying the new
// mode, then reopens capture even if the platform rejected that mode.
func (p *SenderPipeline) ChangeDisplayMode(apply func() error) (captureReady bool, err error) {
	capture, ok := p.capturer.(RestartableCapture)
	if !ok {
		return true, apply()
	}
	p.captureMu.Lock()
	defer p.captureMu.Unlock()
	if p.captureClosed {
		return false, errors.New("capture is closed")
	}

	p.latest.ResetCapture()
	p.writer.invalidateConfiguration()
	p.configured = false
	if err := p.capturer.Close(); err != nil {
		return false, err
	}
	applyErr := apply()
	startErr := capture.RestartCapture()
	p.mu.Lock()
	p.recovery = StaticDesktopRecovery{}
	p.refineRemaining = 0
	p.motionSinceSample = 0
	p.wasIdle = false
	p.lastFrameMs = 0
	p.needKeyFrame = true
	p.mu.Unlock()
	p.wakeCapture()
	return startErr == nil, errors.Join(applyErr, startErr)
}

func (p *SenderPipeline) Close() error {
	p.mu.Lock()
	cancel := p.cancel
	p.mu.Unlock()
	if cancel != nil {
		cancel()
		<-p.doneCh
	}
	p.captureMu.Lock()
	defer p.captureMu.Unlock()
	if p.captureClosed {
		return nil
	}
	p.captureClosed = true
	err1 := p.latest.Close()
	if eos, err := p.writer.PackEndOfStream(); err == nil && len(eos) > 0 && p.hooks.SendVideo != nil {
		_ = p.hooks.SendVideo(eos)
	}
	err2 := p.capturer.Close()
	return errors.Join(err1, err2)
}

func (p *SenderPipeline) reportError(err error) {
	if p.hooks.OnError != nil {
		p.fail.Do(func() { go p.hooks.OnError(err) })
	}
}

func (p *SenderPipeline) onEncodedPacket(pkt *EncodedPacket, err error) {
	if err != nil {
		p.reportError(err)
		return
	}
	if pkt == nil {
		return
	}
	p.mu.Lock()
	p.bc.Pressure().RecordEncodeDuration(pkt.EncodeDuration)
	fps := p.bc.TargetFPS()
	bps := p.bc.BitrateBps()
	p.lastFrameMs = pkt.TimestampMs
	p.mu.Unlock()

	chunks, err := p.writer.PackFrame(pkt, fps, bps)
	if err != nil {
		p.reportError(err)
		return
	}
	if p.hooks.SendVideo == nil {
		return
	}
	for _, chunk := range chunks {
		if err := p.hooks.SendVideo(chunk); err != nil {
			p.mu.Lock()
			p.sendBlocked, p.needKeyFrame = true, true
			p.mu.Unlock()
			// The receiver will need a configuration and keyframe after a drop.
			p.writer.invalidateConfiguration()
			return
		}
	}
}

func (p *SenderPipeline) captureLoop(ctx context.Context) {
	defer close(p.doneCh)
	var lastCursor protocol.RemoteCursorState
	var haveCursor bool
	var ready <-chan struct{}
	if p.output != nil {
		ready = p.output.FrameReady()
	}

	for ctx.Err() == nil {
		started := time.Now()
		p.captureMu.Lock()
		select {
		case <-ready:
		default:
		}
		changed, pacing, err := p.capture(ctx, &lastCursor, &haveCursor)
		p.captureMu.Unlock()
		if err != nil {
			if ctx.Err() != nil {
				return
			}
			if p.output != nil {
				p.reportError(err)
				return
			}
			pacing = 25 * time.Millisecond
		}
		wait := max(0, pacing-time.Since(started))
		timer := time.NewTimer(wait)
		idleReady := ready
		if changed {
			idleReady = nil // Native callbacks cannot exceed the active pacing limit.
		}
		select {
		case <-ctx.Done():
		case <-p.wake:
		case <-idleReady:
		case <-timer.C:
		}
		timer.Stop()
	}
}

func (p *SenderPipeline) capture(ctx context.Context, lastCursor *protocol.RemoteCursorState, haveCursor *bool) (bool, time.Duration, error) {
	p.mu.Lock()
	profile := p.bc.profile
	scale := p.bc.ScalePercent()
	fps := profile.TargetFPS
	if p.wasIdle && profile.IdleFPS != 0 {
		fps = profile.IdleFPS
	}
	pacing := p.bc.Pressure().PacingInterval(time.Second / time.Duration(max(1, fps)))
	p.mu.Unlock()

	if p.output != nil {
		w, h := profile.MaxWidth, profile.MaxHeight
		if scale < 100 {
			w, h = w*scale/100, h*scale/100
		}
		output := CaptureOutput{Width: w, Height: h, FPS: profile.TargetFPS, EmbeddedCursor: p.hooks.EmbeddedCursor}
		if output != p.applied {
			geometryChanged, err := p.output.SetCaptureOutput(output)
			if err != nil {
				return false, pacing, err
			}
			p.applied = output
			if geometryChanged {
				p.latest.ResetCapture()
				p.configured = false
				p.writer.invalidateConfiguration()
			} else if p.configured {
				p.mu.Lock()
				bitrate := p.bc.BitrateBps()
				p.needKeyFrame = true
				p.mu.Unlock()
				p.latest.UpdateBitrate(bitrate)
			}
		}
	}
	frame, cursor, changed, err := p.capturer.CaptureFrame(ctx)
	if err != nil {
		frame.Release()
		return false, pacing, err
	}
	if hook := p.hooks.SendCursor; hook != nil && !p.hooks.EmbeddedCursor &&
		(!*haveCursor || cursor.Visible != lastCursor.Visible || cursor.NormX != lastCursor.NormX ||
			cursor.NormY != lastCursor.NormY || cursor.Shape != lastCursor.Shape || cursor.ImageID != lastCursor.ImageID) {
		_ = hook(cursor)
		*lastCursor, *haveCursor = cursor, true
	}

	now := time.Now()
	changed = changed && frame != nil
	p.mu.Lock()
	wasIdle := p.wasIdle
	var cfg *EncoderConfig
	if changed {
		if !p.configured || frame.Width != p.width || frame.Height != p.height {
			p.width, p.height = frame.Width, frame.Height
			if p.output == nil {
				p.bc.SetPreset(p.preset, p.width, p.height, now)
			}
			next := p.encoderConfigLocked()
			cfg = &next
			p.configured = true
		}
		p.motionSinceSample++
		p.recovery.RecordMotionFrame(now)
		p.wasIdle = false
	} else if p.lastFrameMs > 0 && now.Sub(p.recovery.lastMotionAt) >= StaticIdleThreshold {
		p.wasIdle = true
	}

	if changed || now.After(p.refineExpires) {
		p.refineRemaining = 0
	}
	refresh := p.configured && (p.needKeyFrame || p.refineRemaining > 0) &&
		now.Sub(p.lastRefresh) >= 100*time.Millisecond &&
		(p.hooks.PendingVideoBytes == nil || p.hooks.PendingVideoBytes() < 128*1024)
	if refresh {
		p.needKeyFrame, p.lastRefresh = false, now
		if p.refineRemaining > 0 {
			p.refineRemaining--
		}
	}
	activity := protocol.VideoSenderActivity{Idle: p.wasIdle, LastFrameTimestampMs: p.lastFrameMs}
	p.mu.Unlock()
	if cfg != nil {
		p.latest.Reconfigure(*cfg)
	}
	if wasIdle != activity.Idle && p.hooks.SendActivity != nil {
		_ = p.hooks.SendActivity(activity)
	}
	if changed {
		p.latest.submit(frame, refresh)
	} else {
		frame.Release()
		if refresh {
			p.latest.RequestKeyFrame()
		}
	}
	return changed, pacing, nil
}
