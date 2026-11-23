package media

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

// idleFrameDrainer identifies encoders that need more inputs to emit buffered output.
type idleFrameDrainer interface {
	NeedsIdleFrameDrain() bool
}

// liveOutputEncoder publishes packets independently of new capture input.
// Its notifier can run on a native callback thread and should only wake the worker.
type liveOutputEncoder interface {
	SetOutputReady(func())
	PollOutput() ([]*EncodedPacket, error)
	DiscardOutput()
}

var errLiveEncoderFallback = errors.New("live encoder switched backend")

const maxIdleFrameCopies = 4

// FallbackEncoder wraps a primary (typically hardware) VideoEncoder and falls back
// automatically to a software VideoEncoder if Configure or Encode fails.
type FallbackEncoder struct {
	mu            sync.Mutex
	current       VideoEncoder
	swFactory     func() (VideoEncoder, error)
	lastCfg       EncoderConfig
	hasConfigured bool
	fellBack      bool
	outputReady   func()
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
		if sw.Profile() != protocol.CodecProfileHEVCHardware && sw.Profile() != protocol.CodecProfileHEVCSoftware {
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
	if live, ok := sw.(liveOutputEncoder); ok && f.outputReady != nil {
		live.SetOutputReady(f.outputReady)
	}
	f.fellBack = true
	if f.OnFallback != nil {
		go f.OnFallback(sw.Profile(), cause)
	}
	return nil
}

func (f *FallbackEncoder) Configure(cfg EncoderConfig) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.fellBack {
		// Resolution changes reopen the active backend. An explicit codec
		// selection installs a new FallbackEncoder through SwitchEncoder.
		cfg.Codec = f.lastCfg.Codec
	}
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

func (f *FallbackEncoder) TakeEncodedPackets() []*EncodedPacket {
	f.mu.Lock()
	defer f.mu.Unlock()
	if encoder, ok := f.current.(interface{ TakeEncodedPackets() []*EncodedPacket }); ok {
		return encoder.TakeEncodedPackets()
	}
	return nil
}

func (f *FallbackEncoder) SetOutputReady(wake func()) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.outputReady = wake
	if live, ok := f.current.(liveOutputEncoder); ok {
		live.SetOutputReady(wake)
	}
}

func (f *FallbackEncoder) PollOutput() ([]*EncodedPacket, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	live, ok := f.current.(liveOutputEncoder)
	if !ok {
		return nil, nil
	}
	packets, err := live.PollOutput()
	if err != nil && !errors.Is(err, errLiveEncoderFallback) {
		if err = f.switchLocked(err); err == nil {
			return nil, errLiveEncoderFallback
		}
	}
	return packets, err
}

func (f *FallbackEncoder) DiscardOutput() {
	f.mu.Lock()
	defer f.mu.Unlock()
	if live, ok := f.current.(liveOutputEncoder); ok {
		live.DiscardOutput()
	}
}

func (f *FallbackEncoder) NeedsIdleFrameDrain() bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	encoder, ok := f.current.(idleFrameDrainer)
	return ok && encoder.NeedsIdleFrameDrain()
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
	live      bool

	mu            sync.Mutex
	cond          *sync.Cond
	latest        *RawFrame
	pendingEnc    VideoEncoder
	pendingSwitch chan error
	pendingCfg    *EncoderConfig
	pendingBps    uint32
	hasPendingBps bool
	forceIDR      bool
	refresh       bool
	drainIdle     bool
	outputReady   bool
	resetCapture  chan struct{}
	closed        bool
	encodeStartNs atomic.Int64
	droppedStale  atomic.Uint64
	idlePending   atomic.Bool
	doneCh        chan struct{}
}

func NewLatestFrameEncoder(enc VideoEncoder, onEncoded func(pkt *EncodedPacket, err error)) *LatestFrameEncoder {
	return newLatestFrameEncoder(enc, onEncoded, false)
}

func newLatestFrameEncoder(enc VideoEncoder, onEncoded func(pkt *EncodedPacket, err error), live bool) *LatestFrameEncoder {
	l := &LatestFrameEncoder{
		encoder:   enc,
		onEncoded: onEncoded,
		live:      live,
		doneCh:    make(chan struct{}),
	}
	l.cond = sync.NewCond(&l.mu)
	go l.worker()
	return l
}

func (l *LatestFrameEncoder) wakeOutput() {
	l.mu.Lock()
	l.outputReady = true
	l.cond.Signal()
	l.mu.Unlock()
}

// Submit takes ownership of frame, releasing and replacing any unencoded frame.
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

// RequestRefresh re-encodes the last retained frame as a normal P-frame
// (unless a keyframe is already pending), used for static desktop quality refinement.
func (l *LatestFrameEncoder) RequestRefresh() {
	l.mu.Lock()
	l.refresh = true
	l.cond.Signal()
	l.mu.Unlock()
}

func (l *LatestFrameEncoder) drainIdleFrame() {
	if !l.idlePending.Load() {
		return
	}
	l.mu.Lock()
	l.drainIdle = true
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
	l.hasPendingBps = false
	l.forceIDR = true
	l.cond.Signal()
	l.mu.Unlock()
}

// SwitchEncoder swaps the underlying VideoEncoder on the worker goroutine and reconfigures it.
// If configuring the replacement encoder fails, the existing encoder stays active and the error is returned.
func (l *LatestFrameEncoder) SwitchEncoder(enc VideoEncoder, cfg EncoderConfig) error {
	if enc == nil {
		return errors.New("nil replacement encoder")
	}
	cp := cfg
	done := make(chan error, 1)
	var prevPending VideoEncoder
	var prevDone chan error
	l.mu.Lock()
	if l.closed {
		l.mu.Unlock()
		_ = enc.Close()
		return errors.New("encoder closed")
	}
	prevPending = l.pendingEnc
	prevDone = l.pendingSwitch
	l.pendingEnc = enc
	l.pendingSwitch = done
	l.pendingCfg = &cp
	l.hasPendingBps = false
	l.forceIDR = true
	l.cond.Signal()
	l.mu.Unlock()

	if prevPending != nil {
		_ = prevPending.Close()
	}
	if prevDone != nil {
		prevDone <- errors.New("superseded by newer codec switch")
	}
	select {
	case err := <-done:
		return err
	case <-l.doneCh:
		return errors.New("encoder closed during switch")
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
	var live liveOutputEncoder
	bindOutput := func() {
		if l.live {
			live, _ = l.encoder.(liveOutputEncoder)
			if live != nil {
				live.SetOutputReady(l.wakeOutput)
			}
		}
	}
	bindOutput()
	var retained *RawFrame
	defer func() { retained.Release() }()
	var lastInputTimestamp uint64
	var haveInputTimestamp bool
	var lastTimestamp uint64
	var haveTimestamp bool
	var idleTarget uint64
	var idleAttempts int
	for {
		l.mu.Lock()
		for !l.closed && l.latest == nil && l.pendingEnc == nil && l.pendingCfg == nil && !l.hasPendingBps &&
			l.resetCapture == nil && !l.drainIdle && !l.outputReady && !(l.refresh && retained != nil) {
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
			l.drainIdle = false
			l.outputReady = false
			idleAttempts = 0
			l.idlePending.Store(false)
			l.forceIDR = true
			l.mu.Unlock()
			if live != nil {
				live.DiscardOutput()
			}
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
		switchDone := l.pendingSwitch
		l.pendingSwitch = nil
		cfg := l.pendingCfg
		l.pendingCfg = nil
		hasBps := l.hasPendingBps
		bps := l.pendingBps
		l.hasPendingBps = false
		frame := l.latest
		l.latest = nil
		isNewFrame := frame != nil
		if newEnc != nil || cfg != nil {
			idleAttempts = 0
			l.idlePending.Store(false)
			if newEnc != nil && retained != nil {
				retained.Release()
				retained = nil
			}
		}
		isIdleCopy := frame == nil && !l.refresh && l.drainIdle && idleAttempts > 0
		l.drainIdle = false
		l.outputReady = false
		if frame == nil && (l.refresh || isIdleCopy) {
			frame = retained
		}
		forceIDR := l.forceIDR
		if frame != nil {
			l.forceIDR, l.refresh = false, false
		}
		l.mu.Unlock()

		if newEnc != nil && cfg != nil {
			if err := newEnc.Configure(*cfg); err != nil {
				_ = newEnc.Close()
				if switchDone != nil {
					switchDone <- err
				}
				if isNewFrame {
					frame.Release()
				}
				continue
			}
			if l.encoder != nil {
				_ = l.encoder.Close()
			}
			l.encoder = newEnc
			bindOutput()
			if switchDone != nil {
				switchDone <- nil
			}
		} else {
			if newEnc != nil {
				if l.encoder != nil {
					_ = l.encoder.Close()
				}
				l.encoder = newEnc
				bindOutput()
				if switchDone != nil {
					switchDone <- nil
				}
			}
			if cfg != nil {
				if err := l.encoder.Configure(*cfg); err != nil {
					if isNewFrame {
						frame.Release()
					}
					if l.onEncoded != nil {
						l.onEncoded(nil, err)
					}
					continue
				}
			}
		}
		if hasBps {
			_ = l.encoder.UpdateBitrate(bps)
		}
		var packets []*EncodedPacket
		var err error
		if frame != nil {
			// A keyframe refresh can reuse a retained surface. Native encoders
			// require increasing input timestamps even before they emit a packet.
			if haveInputTimestamp && frame.TimestampMs <= lastInputTimestamp {
				frame.TimestampMs = lastInputTimestamp + 1
			}
			lastInputTimestamp, haveInputTimestamp = frame.TimestampMs, true
			if isIdleCopy {
				idleAttempts--
			} else {
				idleAttempts = 0
				if encoder, ok := l.encoder.(idleFrameDrainer); ok && encoder.NeedsIdleFrameDrain() {
					// A DXGI update can be the final input before the desktop becomes
					// static. Submit bounded copies until that input is emitted.
					idleTarget, idleAttempts = frame.TimestampMs, maxIdleFrameCopies
				}
			}
			l.encodeStartNs.Store(time.Now().UnixNano())
			t0 := time.Now()
			var pkt *EncodedPacket
			pkt, err = l.encoder.Encode(frame, forceIDR)
			encDur := time.Since(t0)
			l.encodeStartNs.Store(0)
			if isNewFrame {
				retained.Release()
				retained = frame
			}
			if pkt != nil {
				packets = append(packets, pkt)
			}
			if err == nil {
				if encoder, ok := l.encoder.(interface{ TakeEncodedPackets() []*EncodedPacket }); ok {
					packets = append(packets, encoder.TakeEncodedPackets()...)
				}
			}
			for _, pkt := range packets {
				if pkt.EncodeDuration == 0 {
					pkt.EncodeDuration = encDur
				}
			}
		}
		if live != nil && err == nil {
			var ready []*EncodedPacket
			ready, err = live.PollOutput()
			if errors.Is(err, errLiveEncoderFallback) {
				err = nil
				l.RequestKeyFrame()
			}
			packets = append(packets, ready...)
		}
		for _, pkt := range packets {
			if pkt.TimestampMs >= idleTarget {
				idleAttempts = 0
			}
			if haveTimestamp && pkt.TimestampMs <= lastTimestamp {
				pkt.TimestampMs = lastTimestamp + 1
			}
			lastTimestamp, haveTimestamp = pkt.TimestampMs, true
			if l.onEncoded != nil {
				l.onEncoded(pkt, nil)
			}
		}
		if frame != nil {
			l.idlePending.Store(err == nil && idleAttempts > 0)
		}
		if l.onEncoded != nil && (err != nil || (frame != nil && len(packets) == 0)) {
			l.onEncoded(nil, err)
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
	return w.packFrame(pkt, fps, bitrateBps, nil)
}

// packFrame commits framing state only after the entire submission is admitted.
func (w *VideoStreamWriter) packFrame(pkt *EncodedPacket, fps, bitrateBps uint32, submit func([][]byte) error) ([][]byte, error) {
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
	seq := w.seq
	needConfig := !w.configured ||
		w.lastCfg.Codec != cfg.Codec ||
		w.lastCfg.Width != cfg.Width ||
		w.lastCfg.Height != cfg.Height ||
		w.lastCfg.FPSNum != cfg.FPSNum
	if needConfig {
		cfgBytes, err := protocol.EncodeVideoConfiguration(cfg, seq)
		if err != nil {
			return nil, err
		}
		seq++
		out = append(out, cfgBytes)
	}

	frameBytes, err := protocol.EncodeVideoWireMessage(protocol.VideoWireMessage{
		MessageType: protocol.VideoMsgFrame,
		Codec:       pkt.Codec,
		KeyFrame:    pkt.KeyFrame,
		Sequence:    seq,
		TimestampMs: pkt.TimestampMs,
		DurationMs:  pkt.DurationMs,
		Payload:     pkt.Payload,
	})
	if err != nil {
		return nil, err
	}
	out = append(out, frameBytes)
	if submit != nil {
		if err := submit(out); err != nil {
			return nil, err
		}
	}
	w.seq = seq + 1
	if needConfig {
		w.configured = true
		w.lastCfg = cfg
	}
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
	SendVideo                  func(wire []byte) error
	PendingVideoBytes          func() uint64
	VideoQueueProgress         <-chan struct{}
	SendCursor                 func(cur protocol.RemoteCursorState) error
	SendActivity               func(act protocol.VideoSenderActivity) error
	TransportSample            func() SenderTransportSample
	CPUPercentTenths           func() uint16
	OnError                    func(error)
	ConstrainedRelay           bool
	LiveEncoderOutput          bool
	KeepEncoderOnBitrateChange bool
	EmbeddedCursor             bool
	ResizeInEncoder            bool // The encoder accepts full-size capture frames and scales its output.
	UsePascalResolutionLimits  bool // Follow Windows Pascal's bitrate thresholds and aligned profile limits.
}

type SenderPipeline struct {
	capturer         ScreenCapturer
	cursorCapture    IndependentCursorCapture
	output           OutputControlledCapture
	captureEvents    <-chan struct{}
	latest           *LatestFrameEncoder
	writer           VideoStreamWriter
	hooks            SenderPipelineHooks
	awaitingKeyFrame bool             // owned by the encoder worker
	admission        captureAdmission // protected by mu, shared by capture and feedback

	captureMu     sync.Mutex
	captureClosed bool
	applied       CaptureOutput
	configured    bool
	pendingFrame  *RawFrame // newest desktop update waiting for transport admission

	mu                sync.Mutex
	bc                *BitrateController
	recovery          StaticDesktopRecovery
	codec             protocol.VideoCodec
	preset            QualityPreset
	width             int
	height            int
	lastFrameMs       uint64
	wasIdle           bool
	liveEncoding      bool
	encoderBitrateBps uint32
	cancel            context.CancelFunc
	doneCh            chan struct{}
	wake              chan struct{}
	fail              sync.Once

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
	p.cursorCapture, _ = capturer.(IndependentCursorCapture)
	if source, ok := capturer.(CaptureEventSource); ok {
		p.captureEvents = source.CaptureEvents()
	}
	p.bc.usePascalResolutionLimits = hooks.UsePascalResolutionLimits
	if p.output != nil || hooks.ResizeInEncoder {
		p.bc.desktop, p.bc.constrained = true, hooks.ConstrainedRelay
		p.bc.SetPreset(preset, initW, initH, now)
	}
	if hooks.TransportSample != nil {
		p.lastSample = hooks.TransportSample()
	}
	p.latest = newLatestFrameEncoder(encoder, p.onEncodedPacket, hooks.LiveEncoderOutput)
	if p.output == nil && !hooks.ResizeInEncoder {
		p.latest.Reconfigure(p.encoderConfigLocked())
		p.configured = true
	}
	return p
}

func (p *SenderPipeline) encoderConfigLocked() EncoderConfig {
	w, h := p.width, p.height
	if p.hooks.ResizeInEncoder && w > 0 && h > 0 {
		scale := p.bc.ScalePercent()
		maxW := p.bc.profile.MaxWidth * scale / 100
		maxH := p.bc.profile.MaxHeight * scale / 100
		if p.hooks.UsePascalResolutionLimits {
			// Pascal aligns the caps to 16 pixels, and the fitted picture to 2.
			maxW, maxH = maxW&^15, maxH&^15
		}
		if w > maxW {
			w, h = maxW, h*maxW/w
		}
		if h > maxH {
			w, h = w*maxH/h, maxH
		}
	}
	return EncoderConfig{Codec: p.codec, Width: int(evenDim(w)), Height: int(evenDim(h)),
		FPS: p.bc.TargetFPS(), BitrateBps: p.bc.BitrateBps(), KeepEncoderOnBitrateChange: p.hooks.KeepEncoderOnBitrateChange}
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
	if p.output == nil && !p.hooks.ResizeInEncoder && width > 0 && height > 0 {
		p.width, p.height = width, height
	}
	p.preset = preset
	p.bc.SetPreset(preset, p.width, p.height, time.Now())
	cfg := p.encoderConfigLocked()
	p.mu.Unlock()

	if p.output == nil && !p.hooks.ResizeInEncoder {
		p.latest.Reconfigure(cfg)
		p.RequestKeyFrame()
	} else {
		p.applied = CaptureOutput{}
		p.wakeCapture()
	}
}

func (p *SenderPipeline) SwitchEncoder(enc VideoEncoder, codec protocol.VideoCodec) error {
	p.captureMu.Lock()
	defer p.captureMu.Unlock()
	p.mu.Lock()
	prevCodec := p.codec
	p.codec = codec
	cfg := p.encoderConfigLocked()
	p.mu.Unlock()
	if err := p.latest.SwitchEncoder(enc, cfg); err != nil {
		p.mu.Lock()
		p.codec = prevCodec
		p.mu.Unlock()
		return err
	}
	p.RequestKeyFrame()
	return nil
}

func (p *SenderPipeline) OnReceiverFeedback(fb protocol.VideoReceiverFeedback) {
	var cpu uint16
	if p.hooks.CPUPercentTenths != nil {
		cpu = p.hooks.CPUPercentTenths()
	}

	p.mu.Lock()
	var stats SenderTransportSample
	if p.hooks.TransportSample != nil {
		stats = p.hooks.TransportSample()
	} else if p.hooks.PendingVideoBytes != nil {
		stats.PendingBytes = p.hooks.PendingVideoBytes()
	}
	now := time.Now()
	p.bc.Pressure().SetCPUPercentTenths(cpu)
	initial := p.bc.BitrateBps()
	before := p.encoderConfigLocked()
	network := CongestionClear
	if p.hooks.TransportSample != nil {
		p.admission.observe(now, stats.PendingBytes, stats.CompletedBytes)
		network = p.admission.congestion(stats.PendingBytes)
		if stats.SubmittedBytes >= p.lastSample.SubmittedBytes && stats.CompletedBytes >= p.lastSample.CompletedBytes {
			p.bc.ObserveStartup(StartupWindowSample{
				Now: now, Window: now.Sub(p.lastSampleAt), MotionFrames: p.motionSinceSample,
				SentBytes: stats.SubmittedBytes - p.lastSample.SubmittedBytes,
				DoneBytes: stats.CompletedBytes - p.lastSample.CompletedBytes, PendingBytes: stats.PendingBytes,
				Blocked: p.sendBlocked || stats.CanceledSends != p.lastSample.CanceledSends ||
					receiverPressure(fb) != CongestionClear || network != CongestionClear,
			})
		}
	} else {
		p.bc.ObserveStartup(StartupWindowSample{
			Now: now, Window: now.Sub(p.lastSampleAt), MotionFrames: p.motionSinceSample,
			PendingBytes: stats.PendingBytes,
			Blocked:      p.sendBlocked || receiverPressure(fb) != CongestionClear,
		})
	}
	p.lastSampleAt, p.lastSample = now, stats
	p.motionSinceSample, p.sendBlocked = 0, false

	_, resized := p.bc.observeFeedback(fb, stats.PendingBytes, p.latest.RunningEncodeDuration(), network)
	newBps := p.bc.BitrateBps()
	healthy := receiverPressure(fb) == CongestionClear && stats.PendingBytes == 0 &&
		p.bc.Pressure().Congestion(p.latest.RunningEncodeDuration()) == CongestionClear
	refresh := p.recovery.ObserveIdle(now, healthy)
	if refresh && p.refineRemaining == 0 {
		p.refineRemaining, p.refineExpires = 3, now.Add(5*time.Second)
	}
	after := p.encoderConfigLocked()
	if newBps != initial && (!resized || (before.Width == after.Width && before.Height == after.Height)) {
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

	p.resetCapturedFrames()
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

func (p *SenderPipeline) resetCapturedFrames() {
	p.pendingFrame.Release()
	p.pendingFrame = nil
	p.latest.ResetCapture()
	p.writer.invalidateConfiguration()
	p.configured = false
	if p.hooks.ResizeInEncoder {
		p.applied = CaptureOutput{}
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
	p.captureMu.Lock()
	defer p.captureMu.Unlock()
	if p.captureClosed {
		return nil
	}
	p.captureClosed = true
	p.pendingFrame.Release()
	p.pendingFrame = nil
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
	if p.awaitingKeyFrame && !pkt.KeyFrame {
		return
	}
	p.mu.Lock()
	// The worker measures synchronous calls. Callback packets arrive separately;
	// their completion latency is not a limit on the submission rate.
	liveEncoding := p.hooks.LiveEncoderOutput && pkt.EncodeDuration == 0
	if liveEncoding && !p.liveEncoding {
		pressure := p.bc.Pressure()
		*pressure = SenderPressure{cpuPercentTenths: pressure.cpuPercentTenths}
	}
	p.liveEncoding = liveEncoding
	if !p.liveEncoding {
		p.bc.Pressure().RecordEncodeDuration(pkt.EncodeDuration)
	}
	fps := pkt.FPS
	if fps == 0 {
		fps = p.bc.TargetFPS()
	}
	bps := p.bc.BitrateBps()
	if p.hooks.KeepEncoderOnBitrateChange {
		p.encoderBitrateBps = pkt.BitrateBps
		if pkt.BitrateBps != 0 {
			bps = pkt.BitrateBps
		}
	}
	p.lastFrameMs = pkt.TimestampMs
	p.mu.Unlock()

	var sendErr error
	_, err = p.writer.packFrame(pkt, fps, bps, func(chunks [][]byte) error {
		if p.hooks.SendVideo == nil {
			return nil
		}
		wire := chunks[0]
		if len(chunks) == 2 {
			wire = append(wire, chunks[1]...)
		}
		sendErr = p.hooks.SendVideo(wire)
		return sendErr
	})
	if err != nil {
		if sendErr == nil {
			p.reportError(err)
			return
		}
		p.mu.Lock()
		p.sendBlocked, p.needKeyFrame = true, true
		p.mu.Unlock()
		p.awaitingKeyFrame = true
		return
	}
	p.awaitingKeyFrame = false
}

func (p *SenderPipeline) captureLoop(ctx context.Context) {
	defer close(p.doneCh)
	var lastCursor protocol.RemoteCursorState
	var haveCursor bool
	var ready <-chan struct{}
	if p.output != nil {
		ready = p.output.FrameReady()
	}
	events := p.captureEvents
	if events != nil {
		ready = events
	}
	timer := time.NewTimer(0)
	timer.Stop()

	var cursorTicks <-chan time.Time
	if p.cursorCapture != nil && p.hooks.SendCursor != nil && !p.hooks.EmbeddedCursor {
		// Cursor motion can continue while the video sleeps or waits for a new frame.
		ticker := time.NewTicker(time.Second / 60)
		defer ticker.Stop()
		cursorTicks = ticker.C
	}
	waitForCapture := func(wait time.Duration, wake, ready, progress <-chan struct{}) {
		timer.Reset(wait)
		defer timer.Stop()
		for ctx.Err() == nil {
			select {
			case <-cursorTicks:
				p.captureMu.Lock()
				cursor := p.cursorCapture.SampleCursor()
				p.captureMu.Unlock()
				p.sendCursorIfChanged(cursor, &lastCursor, &haveCursor)
				continue
			case <-ctx.Done():
			case <-wake:
			case <-ready:
			case <-progress:
			case <-timer.C:
			}
			return
		}
	}

	for ctx.Err() == nil {
		started := time.Now()
		p.captureMu.Lock()
		select {
		case <-ready:
		default:
		}
		// Admission samples account for progress before this capture. Wait
		// for later completions only while a desktop update is queued.
		select {
		case <-p.hooks.VideoQueueProgress:
		default:
		}
		submitted, pacing, err := p.capture(ctx, &lastCursor, &haveCursor)
		var progress <-chan struct{}
		buffered := p.pendingFrame != nil
		if buffered {
			progress = p.hooks.VideoQueueProgress
		}
		p.captureMu.Unlock()
		if err != nil {
			if ctx.Err() != nil {
				return
			}
			if p.output != nil || errors.Is(err, ErrCaptureStopped) {
				p.reportError(err)
				return
			}
			pacing = 25 * time.Millisecond
		}
		wait := max(0, pacing-time.Since(started))
		idleReady := ready
		if events != nil && err == nil {
			if submitted || buffered {
				// Keep notifications and queue progress pending until the active
				// frame interval has elapsed. Neither can bypass the FPS cap.
				waitForCapture(wait, nil, nil, nil)
			}
			// Periodic maintenance also services retained-frame refreshes and
			// catches a stalled native stream even if no events arrive.
			wait = 250 * time.Millisecond
		} else if submitted {
			idleReady = nil // Native callbacks cannot exceed the active pacing limit.
		}
		waitForCapture(wait, p.wake, idleReady, progress)
	}
}

func (p *SenderPipeline) sendCursorIfChanged(cursor protocol.RemoteCursorState, lastCursor *protocol.RemoteCursorState, haveCursor *bool) {
	if hook := p.hooks.SendCursor; hook != nil && !p.hooks.EmbeddedCursor &&
		(!*haveCursor || cursor.Visible != lastCursor.Visible || cursor.NormX != lastCursor.NormX ||
			cursor.NormY != lastCursor.NormY || cursor.Shape != lastCursor.Shape || cursor.ImageID != lastCursor.ImageID) {
		if hook(cursor) == nil {
			*lastCursor, *haveCursor = cursor, true
		}
	}
}

func (p *SenderPipeline) capture(ctx context.Context, lastCursor *protocol.RemoteCursorState, haveCursor *bool) (bool, time.Duration, error) {
	p.mu.Lock()
	profile := p.bc.profile
	scale := p.bc.ScalePercent()
	fps := profile.TargetFPS
	if p.captureEvents == nil && p.wasIdle && profile.IdleFPS != 0 {
		fps = profile.IdleFPS
	}
	pacing := p.bc.Pressure().pacingInterval(time.Second/time.Duration(max(1, fps)), !p.liveEncoding)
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
				p.resetCapturedFrames()
			} else if p.configured {
				p.mu.Lock()
				bitrate := p.bc.BitrateBps()
				p.needKeyFrame = true
				p.mu.Unlock()
				p.latest.UpdateBitrate(bitrate)
			}
		}
	}
	var frame *RawFrame
	var changed bool
	var err error
	if p.cursorCapture != nil {
		frame, changed, err = p.cursorCapture.CaptureVideoFrame(ctx)
	} else {
		var cursor protocol.RemoteCursorState
		frame, cursor, changed, err = p.capturer.CaptureFrame(ctx)
		if err == nil {
			p.sendCursorIfChanged(cursor, lastCursor, haveCursor)
		}
	}
	if err != nil {
		frame.Release()
		return false, pacing, err
	}

	now := time.Now()
	changed = changed && frame != nil
	if changed {
		p.pendingFrame.Release()
		p.pendingFrame = frame
	} else {
		frame.Release()
	}
	p.mu.Lock()
	var pending uint64
	var sample SenderTransportSample
	if p.hooks.TransportSample != nil {
		sample = p.hooks.TransportSample()
		pending = sample.PendingBytes
	} else if p.hooks.PendingVideoBytes != nil {
		pending = p.hooks.PendingVideoBytes()
	}
	wasIdle := p.wasIdle
	queueBitrate := p.bc.BitrateBps()
	if p.encoderBitrateBps != 0 {
		queueBitrate = min(queueBitrate, p.encoderBitrateBps)
	}
	budget := videoQueueBudget(queueBitrate, p.hooks.ConstrainedRelay)
	if p.hooks.TransportSample != nil {
		budget = p.admission.budget(time.Now(), pending, sample.CompletedBytes, budget)
	}
	admit := pending <= budget
	var cfg *EncoderConfig
	var submit *RawFrame
	if admit {
		submit, p.pendingFrame = p.pendingFrame, nil
		if submit != nil && (!p.configured || submit.Width != p.width || submit.Height != p.height) {
			p.width, p.height = submit.Width, submit.Height
			if p.output == nil && !p.hooks.ResizeInEncoder {
				p.bc.SetPreset(p.preset, p.width, p.height, now)
			}
			if !p.hooks.ResizeInEncoder {
				next := p.encoderConfigLocked()
				cfg = &next
			}
			p.configured = true
		}
		if p.hooks.ResizeInEncoder && p.configured {
			next := p.encoderConfigLocked()
			output := CaptureOutput{Width: next.Width, Height: next.Height, FPS: next.FPS}
			if output != p.applied {
				p.applied = output
				p.needKeyFrame = true
				cfg = &next
			}
		}
	}
	if changed {
		p.motionSinceSample++
		p.recovery.RecordMotionFrame(now)
		p.wasIdle = false
	} else if p.lastFrameMs > 0 && now.Sub(p.recovery.lastMotionAt) >= StaticIdleThreshold {
		p.wasIdle = true
	}

	if changed || now.After(p.refineExpires) {
		p.refineRemaining = 0
	}
	keyRefresh := p.configured && p.needKeyFrame &&
		now.Sub(p.lastRefresh) >= 100*time.Millisecond && admit && pending < 128*1024
	qualityRefresh := p.configured && !keyRefresh && p.refineRemaining > 0 &&
		now.Sub(p.lastRefresh) >= 250*time.Millisecond && admit && pending == 0
	if keyRefresh {
		p.needKeyFrame = false
		p.refineRemaining = 0
		p.lastRefresh = now
	} else if qualityRefresh {
		p.refineRemaining--
		p.lastRefresh = now
	}
	activity := protocol.VideoSenderActivity{Idle: p.wasIdle, LastFrameTimestampMs: p.lastFrameMs}
	if cfg != nil {
		// Keep the configuration ordered with bitrate updates from receiver feedback.
		p.latest.Reconfigure(*cfg)
	}
	p.mu.Unlock()
	if wasIdle != activity.Idle && p.hooks.SendActivity != nil {
		_ = p.hooks.SendActivity(activity)
	}
	if submit != nil {
		p.latest.submit(submit, keyRefresh)
	} else if keyRefresh {
		p.latest.RequestKeyFrame()
	} else if qualityRefresh {
		p.latest.RequestRefresh()
	} else if admit {
		p.latest.drainIdleFrame()
	}
	return submit != nil, pacing, nil
}
