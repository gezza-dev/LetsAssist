package media

import (
	"sync"
	"sync/atomic"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

const (
	MaxDecodeQueueItems = 24
	MaxDecodeQueueBytes = 4 * 1024 * 1024
	DecodeQueueBudget   = 250 * time.Millisecond
	MinBudgetQueueItems = 3

	recoveryPictureTimeout = 500 * time.Millisecond
)

type decodeCommand struct {
	enqueuedAt time.Time
	isConfig   bool
	cfg        protocol.VideoEncoderConfiguration
	msg        protocol.VideoWireMessage
	generation uint64
}

func (c decodeCommand) byteCost() int {
	if c.isConfig {
		return protocol.VideoWireConfigurationSize
	}
	return len(c.msg.Payload)
}

// AsyncVideoDecoder implements LetsAssistAsyncVideoDecoder.pas:
// parses incoming LAV1 stream chunks, enforces the 250ms / 24-item / 4 MiB queue budget,
// automatically recovers from queue overflow by dropping stale P-frames until the next
// IDR KeyFrame while requesting an immediate keyframe from the sender, and delivers
// decoded frames to VideoPresenter on a single FIFO worker goroutine.
type AsyncVideoDecoder struct {
	decoder          VideoDecoder
	presenter        VideoPresenter
	onKeyFrameNeeded func()

	streamMu    sync.Mutex
	parser      protocol.VideoStreamParser
	haveSeq     bool
	expectedSeq uint64

	mu                sync.Mutex
	cond              *sync.Cond
	queue             []decodeCommand
	queuedBytes       int
	awaitingKeyFrame  bool
	generation        uint64
	keyFramePending   bool // queued or accepted by the decoder
	keyFrameInFlight  bool
	keyFrameRequested bool
	recoveryTimer     *time.Timer
	closed            bool

	lostPackets      atomic.Uint64
	overflowDrops    atomic.Uint64
	recoveryDrops    atomic.Uint64
	decodedFrames    atomic.Uint64
	receivedBytes    atomic.Uint64
	decoderMonitor   atomic.Pointer[string]
	queueHighWaterMs atomic.Uint32

	feedbackMu                                 sync.Mutex
	lastFeedbackAt                             time.Time
	lastFeedbackDecoded, lastFeedbackPresented uint64
	lastFeedbackStale, lastFeedbackLost        uint64

	doneCh chan struct{}
}

func NewAsyncVideoDecoder(
	decoder VideoDecoder,
	presenter VideoPresenter,
	onKeyFrameNeeded func(),
) *AsyncVideoDecoder {
	d := &AsyncVideoDecoder{
		decoder:          decoder,
		presenter:        presenter,
		onKeyFrameNeeded: onKeyFrameNeeded,
		lastFeedbackAt:   time.Now(),
		doneCh:           make(chan struct{}),
	}
	d.cond = sync.NewCond(&d.mu)
	go d.worker()
	return d
}

// FeedStreamBytes appends raw QUIC video stream bytes and enqueues complete LAV1 messages.
func (d *AsyncVideoDecoder) FeedStreamBytes(data []byte) error {
	if len(data) == 0 {
		return nil
	}
	d.streamMu.Lock()
	defer d.streamMu.Unlock()

	d.receivedBytes.Add(uint64(len(data)))
	d.parser.Append(data)
	for {
		msg, ok, err := d.parser.TryRead()
		if err != nil {
			d.parser.Clear()
			return err
		}
		if !ok {
			return nil
		}
		d.enqueueMessage(msg)
	}
}

// EnqueueMessage enqueues an already parsed LAV1 VideoWireMessage directly.
func (d *AsyncVideoDecoder) EnqueueMessage(msg protocol.VideoWireMessage) {
	d.streamMu.Lock()
	defer d.streamMu.Unlock()
	d.enqueueMessage(msg)
}

func (d *AsyncVideoDecoder) enqueueMessage(msg protocol.VideoWireMessage) {
	now := time.Now()
	gap := d.haveSeq && msg.Sequence > d.expectedSeq
	if gap {
		d.lostPackets.Add(msg.Sequence - d.expectedSeq)
	}
	d.haveSeq = true
	d.expectedSeq = msg.Sequence + 1

	cmd := decodeCommand{enqueuedAt: now}
	switch msg.MessageType {
	case protocol.VideoMsgConfiguration:
		cfg, err := protocol.DecodeVideoConfiguration(msg)
		if err != nil {
			if gap {
				d.noteSequenceGap()
			}
			return
		}
		cmd.isConfig, cmd.cfg = true, cfg
	case protocol.VideoMsgFrame:
		cmd.msg = msg
	default:
		if gap {
			d.noteSequenceGap()
		}
		return
	}
	d.pushCommand(cmd, gap)
}

func (d *AsyncVideoDecoder) noteSequenceGap() {
	d.mu.Lock()
	if !d.closed {
		d.recoveryDrops.Add(d.discardQueuedFrames(false))
	}
	askIDR := d.needKeyFrame()
	d.mu.Unlock()
	d.requestKeyFrame(askIDR)
}

// needKeyFrame is called with d.mu held. A keyframe being decoded gets to
// finish before another is requested, even if a newer loss made it obsolete.
func (d *AsyncVideoDecoder) needKeyFrame() bool {
	if d.closed || !d.awaitingKeyFrame || d.keyFramePending || d.keyFrameInFlight || d.keyFrameRequested {
		return false
	}
	d.keyFrameRequested = true
	return true
}

func (d *AsyncVideoDecoder) requestKeyFrame(needed bool) {
	if needed && d.onKeyFrameNeeded != nil {
		go d.onKeyFrameNeeded()
	}
}

// discardQueuedFrames is called with d.mu held and preserves configuration
// order. A pre-overflow keyframe can still supply a picture, but its generation
// no longer matches and it cannot restore continuity past the dropped frames.
func (d *AsyncVideoDecoder) discardQueuedFrames(keepPreview bool) uint64 {
	keep := -1
	if keepPreview && !d.awaitingKeyFrame {
		for i := len(d.queue) - 1; i >= 0; i-- {
			if !d.queue[i].isConfig && d.queue[i].msg.KeyFrame {
				keep = i
				break
			}
		}
	}
	d.generation++
	d.awaitingKeyFrame, d.keyFramePending = true, false
	d.stopRecoveryTimer()

	retained := d.queue[:0]
	var dropped uint64
	d.queuedBytes = 0
	for i, cmd := range d.queue {
		if cmd.isConfig || i == keep {
			retained = append(retained, cmd)
			d.queuedBytes += cmd.byteCost()
		} else {
			cmd.msg.Clear()
			dropped++
		}
	}
	clear(d.queue[len(retained):])
	d.queue = retained
	return dropped
}

func (d *AsyncVideoDecoder) pushCommand(cmd decodeCommand, gap bool) {
	d.mu.Lock()
	if d.closed {
		d.mu.Unlock()
		cmd.msg.Clear()
		return
	}
	if gap {
		d.recoveryDrops.Add(d.discardQueuedFrames(false))
	}
	if !cmd.isConfig {
		if d.awaitingKeyFrame && !d.keyFramePending && !cmd.msg.KeyFrame {
			askIDR := d.needKeyFrame()
			d.recoveryDrops.Add(1)
			d.mu.Unlock()
			cmd.msg.Clear()
			d.requestKeyFrame(askIDR)
			return
		}
		oldestAge := time.Duration(0)
		if len(d.queue) > 0 {
			oldestAge = cmd.enqueuedAt.Sub(d.queue[0].enqueuedAt)
		}
		budgetExceeded := len(d.queue) >= MaxDecodeQueueItems ||
			d.queuedBytes+cmd.byteCost() > MaxDecodeQueueBytes ||
			(len(d.queue) >= MinBudgetQueueItems && oldestAge > DecodeQueueBudget)

		if budgetExceeded {
			d.overflowDrops.Add(d.discardQueuedFrames(!cmd.msg.KeyFrame))
			if !cmd.msg.KeyFrame {
				askIDR := d.needKeyFrame()
				d.overflowDrops.Add(1)
				d.mu.Unlock()
				cmd.msg.Clear()
				d.requestKeyFrame(askIDR)
				return
			}
		}
		if d.awaitingKeyFrame && cmd.msg.KeyFrame {
			d.keyFramePending, d.keyFrameRequested = true, false
			d.stopRecoveryTimer()
		}
	}

	cmd.generation = d.generation
	d.queue = append(d.queue, cmd)
	d.queuedBytes += cmd.byteCost()
	d.cond.Signal()
	askIDR := d.needKeyFrame()
	d.mu.Unlock()
	d.requestKeyFrame(askIDR)
}

func (d *AsyncVideoDecoder) stopRecoveryTimer() {
	if d.recoveryTimer != nil {
		d.recoveryTimer.Stop()
		d.recoveryTimer = nil
	}
}

func (d *AsyncVideoDecoder) hasQueuedKeyFrame() bool {
	for _, cmd := range d.queue {
		if !cmd.isConfig && cmd.msg.KeyFrame && cmd.generation == d.generation {
			return true
		}
	}
	return false
}

// A decoder can accept an IDR and buffer its output. Let subsequent pictures
// advance that decoder, even on a static desktop where the sender may go idle.
func (d *AsyncVideoDecoder) waitForRecoveryPicture() {
	if d.recoveryTimer != nil || d.onKeyFrameNeeded == nil {
		return
	}
	var timer *time.Timer
	timer = time.AfterFunc(recoveryPictureTimeout, func() {
		d.mu.Lock()
		if d.recoveryTimer != timer {
			d.mu.Unlock()
			return
		}
		d.recoveryTimer = nil
		askIDR := !d.closed && d.awaitingKeyFrame && !d.keyFrameRequested && !d.keyFrameInFlight && !d.hasQueuedKeyFrame()
		if askIDR {
			d.keyFrameRequested = true
		}
		d.mu.Unlock()
		d.requestKeyFrame(askIDR)
	})
	d.recoveryTimer = timer
}

func (d *AsyncVideoDecoder) recordQueueAge(age time.Duration) {
	ms := uint32(max(0, age.Milliseconds()))
	for {
		cur := d.queueHighWaterMs.Load()
		if ms <= cur {
			return
		}
		if d.queueHighWaterMs.CompareAndSwap(cur, ms) {
			return
		}
	}
}

// ConsumeQueueAgeHighWaterMs atomically reads and resets the maximum decode queue wait in ms.
func (d *AsyncVideoDecoder) ConsumeQueueAgeHighWaterMs() uint16 {
	v := d.queueHighWaterMs.Swap(0)
	if v > 65535 {
		return 65535
	}
	return uint16(v)
}

func (d *AsyncVideoDecoder) OverflowDrops() uint64 { return d.overflowDrops.Load() }
func (d *AsyncVideoDecoder) DecodedFrames() uint64 { return d.decodedFrames.Load() }

// MonitorStats reports the counters and decoder backend used by the session monitor.
func (d *AsyncVideoDecoder) MonitorStats() (videoBytes, presentedFrames uint64, backend string) {
	if d.presenter != nil {
		presentedFrames = d.presenter.Stats().PresentedFrames
	}
	if label := d.decoderMonitor.Load(); label != nil {
		backend = *label
	}
	return d.receivedBytes.Load(), presentedFrames, backend
}

func (d *AsyncVideoDecoder) updateDecoderMonitor(codec protocol.VideoCodec, hardware bool) {
	label := "H.264"
	if codec == protocol.VideoCodecHEVC {
		label = "H.265"
	}
	if hardware {
		label += " hw"
	} else {
		label += " sw"
	}
	d.decoderMonitor.Store(&label)
}

func (d *AsyncVideoDecoder) AwaitingKeyFrame() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.awaitingKeyFrame
}

// SnapshotFeedback builds a 10-byte MsgVideoReceiverFeedback report combining decoder and presenter stats.
func (d *AsyncVideoDecoder) SnapshotFeedback(cpuPercentTenths uint16) protocol.VideoReceiverFeedback {
	if cpuPercentTenths > 1000 {
		cpuPercentTenths = 1000
	}
	d.feedbackMu.Lock()
	defer d.feedbackMu.Unlock()

	now := time.Now()
	elapsed := now.Sub(d.lastFeedbackAt).Seconds()
	var stats PresenterStats
	if d.presenter != nil {
		stats = d.presenter.Stats()
	}
	decoded := d.DecodedFrames()
	lost := d.lostPackets.Load() + d.OverflowDrops() + d.recoveryDrops.Load()
	delta := func(current, previous uint64) uint64 {
		if current < previous {
			return 0
		}
		return current - previous
	}
	rate := func(current, previous uint64) uint16 {
		if elapsed <= 0 {
			return 0
		}
		return uint16(min(65535, float64(delta(current, previous))*10/elapsed+0.5))
	}
	queueMs := uint64(d.ConsumeQueueAgeHighWaterMs()) + uint64(stats.DisplayQueueMs)
	stale := min(65535, delta(stats.StaleFramesReplaced, d.lastFeedbackStale))
	stale += min(65535, delta(lost, d.lastFeedbackLost))
	feedback := protocol.VideoReceiverFeedback{
		DisplayQueueMs:      uint16(min(65535, queueMs)),
		DecodedFPSTenths:    rate(decoded, d.lastFeedbackDecoded),
		DisplayedFPSTenths:  rate(stats.PresentedFrames, d.lastFeedbackPresented),
		StaleFramesReplaced: uint16(min(65535, stale)),
		CpuPercentTenths:    cpuPercentTenths,
	}
	d.lastFeedbackAt = now
	d.lastFeedbackDecoded = decoded
	d.lastFeedbackPresented = stats.PresentedFrames
	d.lastFeedbackStale = stats.StaleFramesReplaced
	d.lastFeedbackLost = lost
	return feedback
}

func (d *AsyncVideoDecoder) Close() error {
	d.mu.Lock()
	if !d.closed {
		d.closed = true
		d.stopRecoveryTimer()
		for i := range d.queue {
			d.queue[i].msg.Clear()
		}
		d.queue = nil
		d.queuedBytes = 0
		d.cond.Broadcast()
	}
	d.mu.Unlock()
	<-d.doneCh
	if d.presenter != nil {
		d.presenter.Close()
	}
	if d.decoder != nil {
		return d.decoder.Close()
	}
	return nil
}

func (d *AsyncVideoDecoder) worker() {
	defer close(d.doneCh)
	var hardware bool
	var recoveryGeneration, recoveryTimestamp uint64
	var recoveryCodec protocol.VideoCodec
	for {
		d.mu.Lock()
		for !d.closed && len(d.queue) == 0 {
			d.cond.Wait()
		}
		if d.closed {
			d.mu.Unlock()
			return
		}
		cmd := d.queue[0]
		copy(d.queue, d.queue[1:])
		d.queue[len(d.queue)-1] = decodeCommand{}
		d.queue = d.queue[:len(d.queue)-1]
		d.queuedBytes -= cmd.byteCost()
		startedGeneration := d.generation
		skip := d.awaitingKeyFrame && !cmd.isConfig && !cmd.msg.KeyFrame && recoveryGeneration != startedGeneration
		d.keyFrameInFlight = cmd.msg.KeyFrame
		d.mu.Unlock()

		if cmd.isConfig {
			d.recordQueueAge(time.Since(cmd.enqueuedAt))
			if err := d.decoder.Configure(cmd.cfg); err != nil {
				d.decoderMonitor.Store(nil)
				d.mu.Lock()
				d.recoveryDrops.Add(d.discardQueuedFrames(false))
				askIDR := d.needKeyFrame()
				d.mu.Unlock()
				d.requestKeyFrame(askIDR)
			} else {
				d.mu.Lock()
				if d.awaitingKeyFrame && recoveryGeneration == d.generation {
					// Configuring the backend discards its buffered pictures.
					d.keyFramePending = d.hasQueuedKeyFrame()
					d.stopRecoveryTimer()
				}
				if kw, ok := d.decoder.(interface{ NeedsKeyFrame() bool }); ok && kw.NeedsKeyFrame() {
					d.awaitingKeyFrame = true
					d.keyFramePending = d.hasQueuedKeyFrame()
				}
				askIDR := d.needKeyFrame()
				d.mu.Unlock()
				d.requestKeyFrame(askIDR)
				hardware = d.decoder.IsHardware()
				d.updateDecoderMonitor(cmd.cfg.Codec, hardware)
			}
			recoveryGeneration = 0
			continue
		}

		if skip {
			cmd.msg.Clear()
			d.recoveryDrops.Add(1)
			continue
		}
		d.recordQueueAge(time.Since(cmd.enqueuedAt))
		frame, err := d.decoder.Decode(cmd.msg)

		d.mu.Lock()
		d.keyFrameInFlight = false
		isCurrent := cmd.generation == d.generation
		preview := cmd.msg.KeyFrame && !isCurrent && startedGeneration == d.generation
		present := frame != nil && err == nil && !d.closed && (isCurrent || preview)
		switch {
		case d.closed:
		case err != nil:
			d.recoveryDrops.Add(1)
			if isCurrent {
				d.recoveryDrops.Add(d.discardQueuedFrames(false))
			}
		case !isCurrent && !preview:
			d.recoveryDrops.Add(1)
		case isCurrent && d.awaitingKeyFrame:
			if cmd.msg.KeyFrame && (recoveryGeneration != d.generation || recoveryCodec != cmd.msg.Codec) {
				recoveryGeneration = d.generation
				recoveryTimestamp, recoveryCodec = cmd.msg.TimestampMs, cmd.msg.Codec
			}
			// Submitting an IDR can drain an older buffered picture. Only
			// output from the recovered reference chain can end the wait.
			present = frame != nil && recoveryGeneration == d.generation &&
				frame.Codec == recoveryCodec && frame.TimestampMs >= recoveryTimestamp
			if present {
				d.awaitingKeyFrame, d.keyFramePending, d.keyFrameRequested = false, false, false
				d.stopRecoveryTimer()
			} else if cmd.msg.KeyFrame {
				d.waitForRecoveryPicture()
			}
		}
		askIDR := d.needKeyFrame()
		d.mu.Unlock()
		cmd.msg.Clear()
		d.requestKeyFrame(askIDR)

		if present {
			if hardware != frame.Hardware {
				hardware = frame.Hardware
				d.updateDecoderMonitor(frame.Codec, hardware)
			}
			d.decodedFrames.Add(1)
			if d.presenter != nil {
				d.presenter.Present(frame)
				continue
			}
		}
		frame.Release()
	}
}
