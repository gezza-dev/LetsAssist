package media

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

func TestProgressiveStartupStepUpAndRollback(t *testing.T) {
	t0 := time.Now()
	ps := NewProgressiveStartup(3_000_000, 8_000_000, t0)

	goodSample := func(at time.Time) StartupWindowSample {
		return StartupWindowSample{
			Now:          at,
			Window:       1 * time.Second,
			MotionFrames: 24,
			SentBytes:    256 * 1024,
			DoneBytes:    250 * 1024,
			PendingBytes: 8 * 1024,
		}
	}

	// 1st good window -> hold
	if dec, _ := ps.Observe(goodSample(t0.Add(1 * time.Second))); dec != StartupHold {
		t.Fatalf("expected StartupHold on 1st good window, got %v", dec)
	}
	// 2nd consecutive good window -> +50% step-up to 4.5 Mbps!
	dec, bps := ps.Observe(goodSample(t0.Add(2 * time.Second)))
	if dec != StartupStepUp || bps != 4_500_000 {
		t.Fatalf("expected StartupStepUp to 4500000, got dec=%v bps=%d", dec, bps)
	}

	// Simulate 2 consecutive bad congested windows -> permanent rollback to 3.0 Mbps!
	bad := StartupWindowSample{
		Now:          t0.Add(3 * time.Second),
		Window:       1 * time.Second,
		MotionFrames: 20,
		SentBytes:    512 * 1024,
		DoneBytes:    200 * 1024,
		PendingBytes: 400 * 1024, // > 350ms drain at 4.5 Mbps
	}
	if dec, _ := ps.Observe(bad); dec != StartupHold {
		t.Fatalf("expected hold on 1st bad window, got %v", dec)
	}
	bad.Now = t0.Add(4 * time.Second)
	dec, bps = ps.Observe(bad)
	if dec != StartupRollback || bps != 3_000_000 || !ps.Finished() {
		t.Fatalf("expected permanent rollback to 3000000, got dec=%v bps=%d finished=%v", dec, bps, ps.Finished())
	}
}

func TestSenderPressureAndStaticDesktopRecovery(t *testing.T) {
	var sp SenderPressure
	base := 16 * time.Millisecond
	sp.RecordEncodeDuration(40 * time.Millisecond)
	if got := sp.PacingInterval(base); got < 46*time.Millisecond {
		t.Fatalf("expected pacing >= ceil(40*1.15)=46ms, got %v", got)
	}
	if got := sp.pacingInterval(base, false); got != base {
		t.Fatalf("encode latency should not pace async capture: got %v, want %v", got, base)
	}
	sp.SetCPUPercentTenths(960) // 96% CPU -> 2x scale + CongestionSevere
	if got := sp.pacingInterval(base, false); got != 2*base {
		t.Fatalf("CPU pressure should still pace async capture: got %v, want %v", got, 2*base)
	}
	if sp.Congestion(0) != CongestionSevere {
		t.Fatal("expected CongestionSevere at 96% CPU")
	}

	// StaticDesktopRecovery: InitialVideoRefinement + StaticVideoRecovery after >= 8 motion frames
	var rec StaticDesktopRecovery
	t0 := time.Now()
	rec.RecordMotionFrame(t0)
	if rec.ObserveIdle(t0.Add(1500*time.Millisecond), true) {
		t.Fatal("expected 1st healthy idle sample not to trigger yet")
	}
	if !rec.ObserveIdle(t0.Add(2000*time.Millisecond), true) {
		t.Fatal("expected 2nd healthy idle sample within 10s to trigger InitialVideoRefinement")
	}

	// Feed 8 motion frames to arm StaticVideoRecovery
	for i := 0; i < 8; i++ {
		rec.RecordMotionFrame(t0.Add(time.Duration(3+i) * 100 * time.Millisecond))
	}
	lastMotion := t0.Add(1000 * time.Millisecond)
	if rec.ObserveIdle(lastMotion.Add(1200*time.Millisecond), true) {
		t.Fatal("expected 1st post-motion idle sample to wait for 2nd confirmation")
	}
	if !rec.ObserveIdle(lastMotion.Add(1500*time.Millisecond), true) {
		t.Fatal("expected 2nd post-motion idle sample to trigger StaticVideoRecovery")
	}
	if rec.ObserveIdle(lastMotion.Add(2000*time.Millisecond), true) {
		t.Fatal("expected StaticVideoRecovery to fire only once until re-armed by 8 motion frames")
	}
}

type mockEncoder struct {
	profile   protocol.VideoCodecProfile
	hw        bool
	failEnc   bool
	delay     time.Duration
	encodedID atomic.Uint64
}

func (m *mockEncoder) Configure(_ EncoderConfig) error     { return nil }
func (m *mockEncoder) UpdateBitrate(_ uint32) error        { return nil }
func (m *mockEncoder) Profile() protocol.VideoCodecProfile { return m.profile }
func (m *mockEncoder) IsHardware() bool                    { return m.hw }
func (m *mockEncoder) Close() error                        { return nil }
func (m *mockEncoder) Encode(f *RawFrame, forceIDR bool) (*EncodedPacket, error) {
	if m.delay > 0 {
		time.Sleep(m.delay)
	}
	if m.failEnc {
		return nil, errors.New("simulated hardware encoder failure")
	}
	m.encodedID.Add(1)
	return &EncodedPacket{
		Codec:       protocol.VideoCodecH264,
		KeyFrame:    forceIDR,
		Payload:     []byte{0x00, 0x00, 0x00, 0x01, 0x65},
		Width:       f.Width,
		Height:      f.Height,
		TimestampMs: f.TimestampMs,
		Hardware:    m.hw,
	}, nil
}

func TestFallbackAndLatestFrameEncoder(t *testing.T) {
	hw := &mockEncoder{profile: protocol.CodecProfileH264Hardware, hw: true, failEnc: true}
	sw := &mockEncoder{profile: protocol.CodecProfileH264Software, hw: false}
	fb := NewFallbackEncoder(hw, func() (VideoEncoder, error) { return sw, nil })
	if err := fb.Configure(EncoderConfig{Codec: protocol.VideoCodecH264, Width: 1920, Height: 1080, FPS: 30, BitrateBps: 3_000_000}); err != nil {
		t.Fatal(err)
	}
	pkt, err := fb.Encode(&RawFrame{Width: 1920, Height: 1080, TimestampMs: 10}, false)
	if err != nil || pkt == nil || !pkt.KeyFrame || !fb.FellBack() || fb.IsHardware() {
		t.Fatalf("expected seamless HW->SW fallback with forced keyframe, err=%v pkt=%+v", err, pkt)
	}

	// LatestFrameEncoder stale frame replacement & zero leaks
	slowEnc := &mockEncoder{profile: protocol.CodecProfileH264Software, delay: 35 * time.Millisecond}
	var gotPkts int32
	lfe := NewLatestFrameEncoder(slowEnc, func(p *EncodedPacket, err error) {
		if err == nil && p != nil {
			atomic.AddInt32(&gotPkts, 1)
		}
	})
	var released atomic.Int32
	for i := 0; i < 10; i++ {
		lfe.Submit(&RawFrame{
			Width:       1280,
			Height:      720,
			TimestampMs: uint64(i * 16),
			ReleaseFn:   func() { released.Add(1) },
		})
	}
	time.Sleep(120 * time.Millisecond)
	_ = lfe.Close()

	if released.Load() != 10 {
		t.Fatalf("expected all 10 RawFrames to be released cleanly, got %d", released.Load())
	}
	if lfe.DroppedStaleFrames() == 0 {
		t.Fatal("expected stale frames to be replaced while slow encoder was busy")
	}
}

type callbackEncoder struct {
	mockEncoder
	complete chan func()
	ready    func()
	output   atomic.Pointer[EncodedPacket]
}

func (e *callbackEncoder) SetOutputReady(wake func()) { e.ready = wake }
func (e *callbackEncoder) DiscardOutput()             { e.output.Store(nil) }
func (e *callbackEncoder) PollOutput() ([]*EncodedPacket, error) {
	if packet := e.output.Swap(nil); packet != nil {
		return []*EncodedPacket{packet}, nil
	}
	return nil, nil
}

func (e *callbackEncoder) Encode(frame *RawFrame, keyFrame bool) (*EncodedPacket, error) {
	packet, err := e.mockEncoder.Encode(frame, keyFrame)
	if err == nil {
		e.complete <- func() {
			e.output.Store(packet)
			e.ready()
		}
	}
	return nil, err
}

func TestLatestFrameEncoderPublishesCallbackOutputWithoutAnotherInput(t *testing.T) {
	encoder := &callbackEncoder{complete: make(chan func(), 1)}
	output := make(chan *EncodedPacket, 1)
	worker := newLatestFrameEncoder(NewFallbackEncoder(encoder, nil), func(packet *EncodedPacket, err error) {
		if err == nil && packet != nil {
			output <- packet
		}
	}, true)
	defer worker.Close()
	worker.submit(&RawFrame{Width: 320, Height: 180, TimestampMs: 100}, true)
	timeout := time.NewTimer(time.Second)
	defer timeout.Stop()
	select {
	case complete := <-encoder.complete:
		complete()
	case <-timeout.C:
		t.Fatal("encoder did not accept the isolated input")
	}
	select {
	case packet := <-output:
		if packet.TimestampMs != 100 || !packet.KeyFrame {
			t.Fatalf("wrong callback packet: %+v", packet)
		}
	case <-timeout.C:
		t.Fatal("callback did not publish the isolated packet")
	}
}

type bufferedHardwareEncoder struct {
	strictTimestampEncoder
	pending []*EncodedPacket
}

func (*bufferedHardwareEncoder) NeedsIdleFrameDrain() bool { return true }

func (e *bufferedHardwareEncoder) Encode(frame *RawFrame, keyFrame bool) (*EncodedPacket, error) {
	packet, err := e.strictTimestampEncoder.Encode(frame, keyFrame)
	if err != nil {
		return nil, err
	}
	e.pending = append(e.pending, packet)
	if len(e.pending) <= 2 {
		return nil, nil
	}
	packet = e.pending[0]
	e.pending = e.pending[1:]
	return packet, nil
}

type singleFrameCapture struct {
	ScreenCapturer
	frame *RawFrame
}

func (c *singleFrameCapture) CaptureFrame(context.Context) (*RawFrame, protocol.RemoteCursorState, bool, error) {
	frame := c.frame
	c.frame = nil
	return frame, protocol.RemoteCursorState{}, frame != nil, nil
}

func (*singleFrameCapture) Close() error { return nil }

type cursorProbeCapture struct {
	singleFrameCapture
	videoCaptures atomic.Int32
	cursorX       atomic.Uint32
}

func (c *cursorProbeCapture) CaptureVideoFrame(context.Context) (*RawFrame, bool, error) {
	c.videoCaptures.Add(1)
	return nil, false, nil
}

func (c *cursorProbeCapture) SampleCursor() protocol.RemoteCursorState {
	return protocol.RemoteCursorState{Visible: true, NormX: uint16(c.cursorX.Load())}
}

func TestSenderTracksCursorBetweenIdleVideoCaptures(t *testing.T) {
	capture := &cursorProbeCapture{}
	updates := make(chan protocol.RemoteCursorState, 4)
	sender := NewSenderPipeline(capture, &strictTimestampEncoder{}, protocol.VideoCodecH264,
		QualityBalanced, 1280, 720, SenderPipelineHooks{SendCursor: func(cur protocol.RemoteCursorState) error {
			select {
			case updates <- cur:
			default:
				return errors.New("unexpected cursor updates")
			}
			return nil
		}})
	sender.bc.profile.IdleFPS = 1
	sender.wasIdle = true
	sender.Start(t.Context())
	t.Cleanup(func() { _ = sender.Close() })

	deadline := time.NewTimer(500 * time.Millisecond)
	defer deadline.Stop()
	for _, x := range []uint16{0, 12000, 13000, 15000} {
		capture.cursorX.Store(uint32(x))
		select {
		case cur := <-updates:
			if !cur.Visible || cur.NormX != x {
				t.Fatalf("want visible cursor at %d, got %+v", x, cur)
			}
		case <-deadline.C:
			t.Fatalf("cursor update at %d waited for the next video capture", x)
		}
	}
	if got := capture.videoCaptures.Load(); got != 1 {
		t.Fatalf("cursor motion triggered extra video captures: got %d, want 1", got)
	}
}

func TestSenderEmitsBufferedHardwareFrameOnStaticDesktop(t *testing.T) {
	hardware := &bufferedHardwareEncoder{}
	videoSent := make(chan struct{}, 2)
	sender := NewSenderPipeline(
		&singleFrameCapture{frame: &RawFrame{Width: 1280, Height: 720, TimestampMs: 100}},
		NewFallbackEncoder(hardware, nil), protocol.VideoCodecH264, QualityBalanced, 1280, 720,
		SenderPipelineHooks{SendVideo: func([]byte) error {
			select {
			case videoSent <- struct{}{}:
			default:
			}
			return nil
		}},
	)
	sender.Start(t.Context())
	defer sender.Close()
	select {
	case <-videoSent:
	case <-time.After(time.Second):
		t.Fatal("the isolated capture remained buffered in the hardware encoder")
	}
	if got := hardware.encodedID.Load(); got != 3 {
		t.Fatalf("encoder received %d inputs, want the original and two copies", got)
	}
	select {
	case <-videoSent:
		t.Fatal("static capture continued to send video after emitting its update")
	case <-time.After(100 * time.Millisecond):
	}
}

func TestSenderSendsLatestFrameWhenVideoQueueDrains(t *testing.T) {
	var pending atomic.Uint64
	var staleReleased, latestReleased bool
	capture := &singleFrameCapture{}
	progress := make(chan struct{}, 1)
	sampled := make(chan struct{}, 1)
	sent := make(chan []byte, 2)
	sender := NewSenderPipeline(capture, &mockEncoder{}, protocol.VideoCodecH264, QualityBalanced, 1280, 720,
		SenderPipelineHooks{
			PendingVideoBytes: func() uint64 {
				bytes := pending.Load()
				select {
				case sampled <- struct{}{}:
				default:
				}
				return bytes
			},
			VideoQueueProgress: progress,
			SendVideo: func(wire []byte) error {
				select {
				case sent <- wire:
				default:
				}
				return nil
			},
		})
	defer sender.Close()

	pending.Store(1 << 20)
	var cursor protocol.RemoteCursorState
	var haveCursor bool
	for _, frame := range []*RawFrame{
		{Width: 1280, Height: 720, TimestampMs: 100, ReleaseFn: func() { staleReleased = true }},
		{Width: 1280, Height: 720, TimestampMs: 200, ReleaseFn: func() { latestReleased = true }},
	} {
		capture.frame = frame
		if submitted, _, err := sender.capture(t.Context(), &cursor, &haveCursor); err != nil || submitted {
			t.Fatalf("capture with a full queue: submitted=%t err=%v", submitted, err)
		}
	}
	if !staleReleased || latestReleased {
		t.Fatalf("retention with a full queue: stale released=%t latest released=%t", staleReleased, latestReleased)
	}

	<-sampled
	sender.bc.Pressure().RecordEncodeDuration(PressureMaxInterval)
	sender.Start(t.Context())
	select {
	case <-sampled:
	case <-time.After(time.Second):
		t.Fatal("sender did not sample the full queue")
	}
	pending.Store(0)
	progress <- struct{}{}
	select {
	case wire := <-sent:
		var parser protocol.VideoStreamParser
		parser.Append(wire)
		if _, ok, err := parser.TryRead(); err != nil || !ok {
			t.Fatalf("video configuration missing: %v", err)
		}
		frame, ok, err := parser.TryRead()
		if err != nil || !ok || frame.MessageType != protocol.VideoMsgFrame || frame.TimestampMs != 200 {
			t.Fatalf("expected the newest frame after queue progress, got %+v: %v", frame, err)
		}
	case <-time.After(PressureMaxInterval / 2):
		t.Fatal("queue progress did not wake the sender on a static desktop")
	}
	if err := sender.Close(); err != nil {
		t.Fatal(err)
	}
	if !latestReleased {
		t.Fatal("the submitted frame was not released on shutdown")
	}
}

type slowMockDecoder struct {
	delay time.Duration
}

func (d *slowMockDecoder) Configure(_ protocol.VideoEncoderConfiguration) error { return nil }
func (d *slowMockDecoder) Profile() protocol.VideoCodecProfile {
	return protocol.CodecProfileH264Software
}
func (d *slowMockDecoder) IsHardware() bool { return false }
func (d *slowMockDecoder) Close() error     { return nil }
func (d *slowMockDecoder) Decode(msg protocol.VideoWireMessage) (*DecodedFrame, error) {
	if d.delay > 0 {
		time.Sleep(d.delay)
	}
	return &DecodedFrame{
		Width:       1280,
		Height:      720,
		Format:      FormatRGBA,
		TimestampMs: msg.TimestampMs,
		Codec:       msg.Codec,
	}, nil
}

type countingPresenter struct {
	mu    sync.Mutex
	count uint64
}

func (p *countingPresenter) Present(f *DecodedFrame) {
	p.mu.Lock()
	p.count++
	p.mu.Unlock()
	f.Release()
}
func (p *countingPresenter) Stats() PresenterStats {
	p.mu.Lock()
	defer p.mu.Unlock()
	return PresenterStats{PresentedFrames: p.count, DisplayedFPSTenths: 300}
}
func (p *countingPresenter) Close() {}

func TestAsyncVideoDecoderOverflowAndKeyFrameRecovery(t *testing.T) {
	var idrRequests atomic.Int32
	pres := &countingPresenter{}
	dec := NewAsyncVideoDecoder(
		&slowMockDecoder{delay: 25 * time.Millisecond},
		pres,
		func() { idrRequests.Add(1) },
	)
	defer dec.Close()

	var writer VideoStreamWriter
	// Send initial keyframe + 35 P-frames rapidly (> MaxDecodeQueueItems=24) -> triggers overflow drop + IDR request!
	for i := 0; i < 36; i++ {
		chunks, err := writer.PackFrame(&EncodedPacket{
			Codec:       protocol.VideoCodecH264,
			KeyFrame:    i == 0,
			Payload:     []byte{0x00, 0x00, 0x00, 0x01, byte(i + 1)},
			Width:       1280,
			Height:      720,
			TimestampMs: uint64(i * 16),
		}, 60, 4_000_000)
		if err != nil {
			t.Fatal(err)
		}
		for _, c := range chunks {
			if err := dec.FeedStreamBytes(c); err != nil {
				t.Fatal(err)
			}
		}
	}

	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) && idrRequests.Load() == 0 {
		time.Sleep(10 * time.Millisecond)
	}
	if idrRequests.Load() == 0 || dec.OverflowDrops() == 0 || !dec.AwaitingKeyFrame() {
		t.Fatalf("expected overflow recovery to request IDR, idrReq=%d drops=%d awaiting=%v",
			idrRequests.Load(), dec.OverflowDrops(), dec.AwaitingKeyFrame())
	}

	// Feed a fresh IDR and wait for it to finish decoding.
	presentedBefore := pres.Stats().PresentedFrames
	idrChunks, err := writer.PackFrame(&EncodedPacket{
		Codec:       protocol.VideoCodecH264,
		KeyFrame:    true,
		Payload:     []byte{0x00, 0x00, 0x00, 0x01, 0x65},
		Width:       1280,
		Height:      720,
		TimestampMs: 1000,
	}, 60, 4_000_000)
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range idrChunks {
		if err := dec.FeedStreamBytes(c); err != nil {
			t.Fatal(err)
		}
	}
	recoverDeadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(recoverDeadline) && (dec.AwaitingKeyFrame() || pres.Stats().PresentedFrames <= presentedBefore) {
		time.Sleep(10 * time.Millisecond)
	}
	fb := dec.SnapshotFeedback(250)
	if fb.CpuPercentTenths != 250 || dec.AwaitingKeyFrame() || pres.Stats().PresentedFrames <= presentedBefore {
		t.Fatalf("expected decoded frames after IDR recovery, decoded=%d fb=%+v", dec.DecodedFrames(), fb)
	}
}

type feedbackPresenter struct{ stats PresenterStats }

func (*feedbackPresenter) Present(frame *DecodedFrame) { frame.Release() }
func (p *feedbackPresenter) Stats() PresenterStats     { return p.stats }
func (*feedbackPresenter) Close()                      {}

func TestVideoFeedbackReportsOnlyNewLossAndReplacements(t *testing.T) {
	presenter := &feedbackPresenter{stats: PresenterStats{StaleFramesReplaced: 17, DisplayQueueMs: 40}}
	decoder := NewAsyncVideoDecoder(&slowMockDecoder{}, presenter, nil)
	defer decoder.Close()
	decoder.queueHighWaterMs.Store(20)
	decoder.lostPackets.Store(1)
	decoder.overflowDrops.Store(2)
	decoder.recoveryDrops.Store(1)
	first := decoder.SnapshotFeedback(123)
	if first.StaleFramesReplaced != 21 || first.DisplayQueueMs != 60 || first.CpuPercentTenths != 123 {
		t.Fatalf("first report = %+v", first)
	}

	idle := decoder.SnapshotFeedback(100)
	if idle.StaleFramesReplaced != 0 || idle.DisplayQueueMs != 40 || idle.DisplayedFPSTenths != 0 {
		t.Fatalf("idle report = %+v", idle)
	}

	presenter.stats.StaleFramesReplaced += 2
	decoder.recoveryDrops.Add(1)
	if got := decoder.SnapshotFeedback(100).StaleFramesReplaced; got != 3 {
		t.Fatalf("next report counted %d losses and replacements, want 3", got)
	}
}

func TestRefreshReusesStaticFrameUntilCaptureReset(t *testing.T) {
	encoded := make(chan *EncodedPacket, 4)
	encodeErrors := make(chan error, 1)
	encoder := NewLatestFrameEncoder(&strictTimestampEncoder{}, func(pkt *EncodedPacket, err error) {
		if err == nil && pkt != nil {
			encoded <- pkt
		} else if err != nil {
			encodeErrors <- err
		}
	})
	defer encoder.Close()
	receive := func(width int, key bool) *EncodedPacket {
		t.Helper()
		select {
		case err := <-encodeErrors:
			t.Fatalf("encoder rejected frame: %v", err)
			return nil
		case pkt := <-encoded:
			if pkt.Width != width || pkt.KeyFrame != key {
				t.Fatalf("got width=%d key=%t, want width=%d key=%t", pkt.Width, pkt.KeyFrame, width, key)
			}
			return pkt
		case <-time.After(time.Second):
			t.Fatal("encoder did not produce a packet")
			return nil
		}
	}

	var released atomic.Int32
	encoder.Submit(&RawFrame{Width: 2560, Height: 1440, TimestampMs: 50, ReleaseFn: func() { released.Add(1) }})
	first := receive(2560, false)
	encoder.RequestKeyFrame()
	refresh := receive(2560, true)
	encoder.RequestKeyFrame()
	secondRefresh := receive(2560, true)
	if refresh.TimestampMs <= first.TimestampMs || secondRefresh.TimestampMs <= refresh.TimestampMs || released.Load() != 0 {
		t.Fatalf("refresh lost the retained surface or reused its timestamp")
	}

	encoder.ResetCapture()
	if got := released.Load(); got != 1 {
		t.Fatalf("capture reset released the previous frame %d times", got)
	}
	encoder.RequestKeyFrame()
	encoder.Submit(&RawFrame{Width: 1920, Height: 1080, TimestampMs: 51})
	receive(1920, true)
}

type strictTimestampEncoder struct {
	mockEncoder
	lastTimestamp uint64
}

func (e *strictTimestampEncoder) Encode(frame *RawFrame, forceIDR bool) (*EncodedPacket, error) {
	if e.encodedID.Load() != 0 && frame.TimestampMs <= e.lastTimestamp {
		return nil, errors.New("non-increasing input timestamp")
	}
	e.lastTimestamp = frame.TimestampMs
	return e.mockEncoder.Encode(frame, forceIDR)
}

func TestDesktopReceiverPressureTreatsIdleAndStallDifferently(t *testing.T) {
	for _, sample := range []struct {
		feedback protocol.VideoReceiverFeedback
		want     CongestionLevel
	}{
		{protocol.VideoReceiverFeedback{}, CongestionClear},
		{protocol.VideoReceiverFeedback{DecodedFPSTenths: 600, DisplayedFPSTenths: 600, StaleFramesReplaced: 5}, CongestionClear},
		{protocol.VideoReceiverFeedback{DecodedFPSTenths: 600, DisplayedFPSTenths: 350, StaleFramesReplaced: 6}, CongestionElevated},
		{protocol.VideoReceiverFeedback{StaleFramesReplaced: 10}, CongestionSevere},
	} {
		if got := receiverPressure(sample.feedback); got != sample.want {
			t.Errorf("feedback %+v: pressure=%d, want %d", sample.feedback, got, sample.want)
		}
	}
}

type outputProbeCapture struct {
	ScreenCapturer
	output CaptureOutput
}

func (c *outputProbeCapture) SetCaptureOutput(output CaptureOutput) (bool, error) {
	changed := output != c.output
	c.output = output
	return changed, nil
}
func (*outputProbeCapture) RestartCapture() error       { return nil }
func (*outputProbeCapture) FrameReady() <-chan struct{} { return nil }
func (*outputProbeCapture) Close() error                { return nil }
func (*outputProbeCapture) CaptureFrame(context.Context) (*RawFrame, protocol.RemoteCursorState, bool, error) {
	return nil, protocol.RemoteCursorState{}, false, nil
}

func TestDesktopFeedbackResizesNativeCapture(t *testing.T) {
	capture := &outputProbeCapture{}
	sender := NewSenderPipeline(capture, &mockEncoder{}, protocol.VideoCodecH264, QualityHigh, 5120, 2880, SenderPipelineHooks{})
	defer sender.Close()

	var lastCursor protocol.RemoteCursorState
	var haveCursor bool
	checkOutput := func(width, height int) {
		t.Helper()
		if _, _, err := sender.capture(context.Background(), &lastCursor, &haveCursor); err != nil {
			t.Fatal(err)
		}
		want := CaptureOutput{Width: width, Height: height, FPS: 60}
		if capture.output != want {
			t.Fatalf("capture output = %+v, want %+v", capture.output, want)
		}
	}
	checkOutput(2560, 1440)
	for range 4 {
		sender.OnReceiverFeedback(protocol.VideoReceiverFeedback{DisplayQueueMs: 550})
	}
	checkOutput(1920, 1080)
	for range 3 {
		sender.OnReceiverFeedback(protocol.VideoReceiverFeedback{DisplayQueueMs: 550})
	}
	checkOutput(1280, 720)
}

type resizingProbeEncoder struct {
	mockEncoder
	cfg EncoderConfig
}

func (e *resizingProbeEncoder) Configure(cfg EncoderConfig) error {
	e.cfg = cfg
	return nil
}

func (e *resizingProbeEncoder) Encode(frame *RawFrame, keyFrame bool) (*EncodedPacket, error) {
	if frame.Width != 2560 || frame.Height != 1600 || frame.GPUHandle != 1 {
		return nil, errors.New("resize discarded the original GPU frame")
	}
	packet, err := e.mockEncoder.Encode(frame, keyFrame)
	if err == nil {
		packet.Width, packet.Height = e.cfg.Width, e.cfg.Height
	}
	return packet, err
}

func TestDesktopResizesEncodedVideoWithStaticGPUFrame(t *testing.T) {
	t.Run("Linux", func(t *testing.T) { testResizesEncodedVideoWithStaticGPUFrame(t, false) })
	t.Run("Windows", func(t *testing.T) { testResizesEncodedVideoWithStaticGPUFrame(t, true) })
}

func testResizesEncodedVideoWithStaticGPUFrame(t *testing.T, windows bool) {
	var pending uint64
	capture := &singleFrameCapture{frame: &RawFrame{Width: 2560, Height: 1600, GPUHandle: 1, TimestampMs: 100}}
	sent := make(chan []byte, 8)
	sender := NewSenderPipeline(capture, &resizingProbeEncoder{}, protocol.VideoCodecH264, QualityBalanced, 1280, 800,
		SenderPipelineHooks{
			ResizeInEncoder: true, UsePascalResolutionLimits: windows,
			PendingVideoBytes: func() uint64 { return pending },
			SendVideo: func(wire []byte) error {
				sent <- wire
				return nil
			},
		})
	defer sender.Close()
	var cursor protocol.RemoteCursorState
	var haveCursor bool
	var parser protocol.VideoStreamParser
	readWire := func() protocol.VideoWireMessage {
		t.Helper()
		if parser.BufferedByteCount() == 0 {
			select {
			case wire := <-sent:
				parser.Append(wire)
			case <-time.After(time.Second):
				t.Fatal("timed out waiting for resized video")
			}
		}
		msg, ok, err := parser.TryRead()
		if err != nil || !ok {
			t.Fatalf("invalid video message: %v", err)
		}
		return msg
	}
	checkOutput := func(width, height uint32) {
		t.Helper()
		sender.mu.Lock()
		sender.lastRefresh = time.Time{} // Allow a refresh of the retained frame now.
		sender.mu.Unlock()
		if _, _, err := sender.capture(t.Context(), &cursor, &haveCursor); err != nil {
			t.Fatal(err)
		}
		cfg, err := protocol.DecodeVideoConfiguration(readWire())
		if err != nil || cfg.Width != width || cfg.Height != height {
			t.Fatalf("video configuration = %+v, want %dx%d: %v", cfg, width, height, err)
		}
		if msg := readWire(); msg.MessageType != protocol.VideoMsgFrame || !msg.KeyFrame {
			t.Fatal("resolution change must start with a keyframe")
		}
	}
	checkOutput(1920, 1200)
	feedback := protocol.VideoReceiverFeedback{DisplayQueueMs: 550}
	if windows {
		pending = 1 << 20
		for range 2 {
			sender.OnReceiverFeedback(feedback)
		}
		pending = 0
		checkOutput(1432, 896)
		pending = 1 << 20
		sender.OnReceiverFeedback(feedback)
		pending = 0
		checkOutput(946, 592)
	} else {
		for range 4 {
			sender.OnReceiverFeedback(feedback)
		}
		checkOutput(1440, 900)
	}
	sender.SetQualityPreset(QualityDataSaver, 1280, 800)
	checkOutput(1152, 720)
}

func TestWindowsResolutionRecoveryThresholds(t *testing.T) {
	now := time.Now()
	controller := NewBitrateController(QualityHigh, 3840, 2160, now)
	controller.desktop, controller.constrained, controller.usePascalResolutionLimits = true, true, true
	controller.SetPreset(QualityHigh, 3840, 2160, now)
	if controller.profile.MaxBitrateBps != 8_000_000 || controller.TargetFPS() != 60 {
		t.Fatal("the Windows quality preset must use the Pascal limits")
	}
	controller.bitrateBps = 2_800_000
	feedback := protocol.VideoReceiverFeedback{DisplayQueueMs: 550}
	controller.ObserveFeedback(feedback, 0, 0)
	if controller.ScalePercent() != 100 {
		t.Fatal("receiver pressure alone reduced the full resolution")
	}
	controller.ObserveFeedback(feedback, 1<<20, 0)
	if controller.ScalePercent() != 50 {
		t.Fatal("combined severe pressure must reduce resolution at the bitrate floor")
	}
	for _, step := range []struct {
		bitrate uint32
		scale   int
	}{{4_399_999, 50}, {4_400_000, 75}, {6_799_999, 75}, {6_800_000, 100}} {
		controller.bitrateBps = step.bitrate
		controller.updatePascalResolution(false)
		if got := controller.ScalePercent(); got != step.scale {
			t.Fatalf("resolution scale at %d bit/s = %d, want %d", step.bitrate, got, step.scale)
		}
	}
}

type fallbackResolutionProbe struct {
	mockEncoder
	cfg EncoderConfig
}

func (e *fallbackResolutionProbe) Configure(cfg EncoderConfig) error {
	e.cfg = cfg
	return nil
}

func TestResolutionChangePreservesEncoderFallbackCodec(t *testing.T) {
	primary := &mockEncoder{profile: protocol.CodecProfileHEVCHardware, failEnc: true}
	software := &fallbackResolutionProbe{mockEncoder: mockEncoder{profile: protocol.CodecProfileH264Software}}
	encoder := NewFallbackEncoder(primary, func() (VideoEncoder, error) { return software, nil })
	defer encoder.Close()
	cfg := EncoderConfig{Codec: protocol.VideoCodecHEVC, Width: 1920, Height: 1080}
	if err := encoder.Configure(cfg); err != nil {
		t.Fatal(err)
	}
	if _, err := encoder.Encode(&RawFrame{Width: 2560, Height: 1440}, true); err != nil {
		t.Fatal(err)
	}
	cfg.Width, cfg.Height = 1280, 720
	if err := encoder.Configure(cfg); err != nil {
		t.Fatal(err)
	}
	cfg.Codec = protocol.VideoCodecH264
	if software.cfg != cfg {
		t.Fatalf("encoder config = %+v, want %+v", software.cfg, cfg)
	}
}

func TestVideoPresetChangeKeepsOldFrameConfigurationUntilKeyframe(t *testing.T) {
	var parser protocol.VideoStreamParser
	sender := NewSenderPipeline(&singleFrameCapture{}, &mockEncoder{}, protocol.VideoCodecH264, QualityHigh, 2560, 1440,
		SenderPipelineHooks{ResizeInEncoder: true, UsePascalResolutionLimits: true, SendVideo: func(wire []byte) error {
			parser.Append(wire)
			return nil
		}})
	defer sender.Close()
	sender.onEncodedPacket(&EncodedPacket{Width: 2560, Height: 1440, FPS: 60, KeyFrame: true,
		Payload: []byte{1}, TimestampMs: 100, DurationMs: 16}, nil)
	sender.SetQualityPreset(QualityDataSaver, 2560, 1440)
	sender.onEncodedPacket(&EncodedPacket{Width: 2560, Height: 1440, FPS: 60,
		Payload: []byte{2}, TimestampMs: 116, DurationMs: 16}, nil)
	sender.onEncodedPacket(&EncodedPacket{Width: 1280, Height: 720, FPS: 12, KeyFrame: true,
		Payload: []byte{3}, TimestampMs: 200, DurationMs: 83}, nil)

	validator := protocol.VideoStreamStateValidator{AllowCodecChanges: true}
	var rates []uint32
	for parser.BufferedByteCount() > 0 {
		msg, ok, err := parser.TryRead()
		if err != nil || !ok {
			t.Fatalf("failed to parse video: %v", err)
		}
		if err := validator.Accept(msg); err != nil {
			t.Fatal(err)
		}
		if msg.MessageType == protocol.VideoMsgConfiguration {
			cfg, err := protocol.DecodeVideoConfiguration(msg)
			if err != nil {
				t.Fatal(err)
			}
			rates = append(rates, cfg.FPSNum)
		}
	}
	if len(rates) != 2 || rates[0] != 60 || rates[1] != 12 {
		t.Fatalf("configuration framerates = %v, want [60 12]", rates)
	}
}

type restartProbeCapture struct {
	singleFrameCapture
	stopped  bool
	restarts int
}

func (c *restartProbeCapture) Close() error {
	c.stopped = true
	return nil
}

func (c *restartProbeCapture) RestartCapture() error {
	if !c.stopped {
		return errors.New("capture restarted while still open")
	}
	c.stopped = false
	c.restarts++
	return nil
}

func TestDisplayChangeRestartsPollingCaptureOnRejectedMode(t *testing.T) {
	capture := &restartProbeCapture{}
	sender := NewSenderPipeline(capture, &mockEncoder{}, protocol.VideoCodecH264, QualityHigh, 1920, 1080, SenderPipelineHooks{
		PendingVideoBytes: func() uint64 { return 1 << 20 },
	})
	defer sender.Close()
	pendingReleased := false
	capture.frame = &RawFrame{Width: 1920, Height: 1080, ReleaseFn: func() { pendingReleased = true }}
	var cursor protocol.RemoteCursorState
	var haveCursor bool
	if submitted, _, err := sender.capture(t.Context(), &cursor, &haveCursor); err != nil || submitted || pendingReleased {
		t.Fatalf("expected a retained frame before display change: submitted=%t released=%t err=%v", submitted, pendingReleased, err)
	}
	rejected := errors.New("display mode rejected")
	ready, err := sender.ChangeDisplayMode(func() error {
		if !capture.stopped {
			t.Fatal("display changed before capture stopped")
		}
		if !pendingReleased {
			t.Fatal("old display surface was still retained after capture stopped")
		}
		return rejected
	})
	if !ready || !errors.Is(err, rejected) || capture.restarts != 1 || capture.stopped || !sender.needKeyFrame || sender.configured {
		t.Fatalf("unexpected display recovery ready=%v err=%v restarts=%d stopped=%v", ready, err, capture.restarts, capture.stopped)
	}
	if err := sender.Close(); err != nil {
		t.Fatal(err)
	}
	if ready, _ := sender.ChangeDisplayMode(func() error { t.Fatal("changed display after shutdown"); return nil }); ready {
		t.Fatal("closed capture reported ready")
	}
}

type failOnceHWDecoder struct {
	failConfigure bool
}

func (d *failOnceHWDecoder) Configure(_ protocol.VideoEncoderConfiguration) error {
	if d.failConfigure {
		return errors.New("hw configure failed")
	}
	return nil
}
func (d *failOnceHWDecoder) Profile() protocol.VideoCodecProfile {
	return protocol.CodecProfileH264Hardware
}
func (d *failOnceHWDecoder) IsHardware() bool { return true }
func (d *failOnceHWDecoder) Close() error     { return nil }
func (d *failOnceHWDecoder) Decode(_ protocol.VideoWireMessage) (*DecodedFrame, error) {
	return nil, errors.New("hw decode failed")
}

func TestFallbackDecoderSwitchRequestsKeyFrameInAsyncDecoder(t *testing.T) {
	var idrRequests atomic.Int32
	pres := &countingPresenter{}
	fb := NewFallbackDecoder(&failOnceHWDecoder{failConfigure: true}, &slowMockDecoder{})
	dec := NewAsyncVideoDecoder(fb, pres, func() { idrRequests.Add(1) })
	defer dec.Close()

	var writer VideoStreamWriter
	// Send a P-frame with new config -> FallbackDecoder falls back to software on Configure and sets NeedsKeyFrame().
	chunks, err := writer.PackFrame(&EncodedPacket{
		Codec:       protocol.VideoCodecH264,
		KeyFrame:    false,
		Payload:     []byte{0x00, 0x00, 0x00, 0x01, 0x41},
		Width:       1280,
		Height:      720,
		TimestampMs: 16,
	}, 60, 4_000_000)
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range chunks {
		if err := dec.FeedStreamBytes(c); err != nil {
			t.Fatal(err)
		}
	}

	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) && idrRequests.Load() == 0 {
		time.Sleep(10 * time.Millisecond)
	}
	if idrRequests.Load() == 0 {
		t.Fatal("expected FallbackDecoder software switch to request an IDR keyframe")
	}
	if fb.Profile() != protocol.CodecProfileH264Software {
		t.Fatalf("expected active profile H264Software after fallback, got %v", fb.Profile())
	}
}
