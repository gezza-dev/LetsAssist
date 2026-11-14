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
)

type decodeCommand struct {
	enqueuedAt time.Time
	isConfig   bool
	cfg        protocol.VideoEncoderConfiguration
	msg        protocol.VideoWireMessage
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

	streamMu         sync.Mutex
	parser           protocol.VideoStreamParser
	haveSeq          bool
	expectedSeq      uint64

	mu               sync.Mutex
	cond             *sync.Cond
	queue            []decodeCommand
	queuedBytes      int
	awaitingKeyFrame bool
	closed           bool

	lostPackets      atomic.Uint64
	overflowDrops    atomic.Uint64
	decodedFrames    atomic.Uint64
	queueHighWaterMs atomic.Uint32

	fpsMu            sync.Mutex
	windowStart      time.Time
	windowDecoded    uint32
	lastFPSTenths    uint16

	doneCh           chan struct{}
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
		windowStart:      time.Now(),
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
	if !d.haveSeq {
		d.haveSeq = true
		d.expectedSeq = msg.Sequence + 1
	} else {
		if msg.Sequence > d.expectedSeq {
			gap := msg.Sequence - d.expectedSeq
			d.lostPackets.Add(gap)
			d.triggerRecovery()
		}
		d.expectedSeq = msg.Sequence + 1
	}

	switch msg.MessageType {
	case protocol.VideoMsgConfiguration:
		cfg, err := protocol.DecodeVideoConfiguration(msg)
		if err != nil {
			return
		}
		d.pushCommand(decodeCommand{
			enqueuedAt: now,
			isConfig:   true,
			cfg:        cfg,
		})

	case protocol.VideoMsgFrame:
		d.pushCommand(decodeCommand{
			enqueuedAt: now,
			msg:        msg,
		})

	case protocol.VideoMsgEndOfStream:
		// EOS requires no decoder work.
	}
}

func (d *AsyncVideoDecoder) triggerRecovery() {
	var askIDR bool
	d.mu.Lock()
	if !d.awaitingKeyFrame {
		d.awaitingKeyFrame = true
		askIDR = true
	}
	d.mu.Unlock()
	if askIDR && d.onKeyFrameNeeded != nil {
		go d.onKeyFrameNeeded()
	}
}

func (d *AsyncVideoDecoder) pushCommand(cmd decodeCommand) {
	var askIDR bool

	d.mu.Lock()
	if d.closed {
		d.mu.Unlock()
		return
	}

	if !cmd.isConfig {
		if d.awaitingKeyFrame {
			if !cmd.msg.KeyFrame {
				d.mu.Unlock()
				return
			}
			d.awaitingKeyFrame = false
		}

		// Check queue overflow budget before appending a new video frame!
		oldestAge := time.Duration(0)
		if len(d.queue) > 0 {
			oldestAge = cmd.enqueuedAt.Sub(d.queue[0].enqueuedAt)
		}
		budgetExceeded := len(d.queue) >= MaxDecodeQueueItems ||
			d.queuedBytes+cmd.byteCost() > MaxDecodeQueueBytes ||
			(len(d.queue) >= MinBudgetQueueItems && oldestAge > DecodeQueueBudget)

		if budgetExceeded {
			// Retain any queued configuration messages (and, if the new frame is not itself a
			// KeyFrame, the latest already-queued KeyFrame so initial/latest IDR still renders
			// immediately while stale P-frames are shed!).
			keepKeyIdx := -1
			if !cmd.msg.KeyFrame {
				for i, existing := range d.queue {
					if !existing.isConfig && existing.msg.KeyFrame {
						keepKeyIdx = i
					}
				}
			}
			retained := d.queue[:0]
			newBytes := 0
			var dropped uint64
			for i, existing := range d.queue {
				if existing.isConfig || i == keepKeyIdx {
					retained = append(retained, existing)
					newBytes += existing.byteCost()
				} else {
					existing.msg.Clear()
					dropped++
				}
			}
			d.queue = retained
			d.queuedBytes = newBytes
			d.overflowDrops.Add(dropped)

			if cmd.msg.KeyFrame {
				// Current arrival is already a clean IDR keyframe -> accept it immediately!
				d.awaitingKeyFrame = false
			} else {
				cmd.msg.Clear()
				d.overflowDrops.Add(1)
				if !d.awaitingKeyFrame {
					d.awaitingKeyFrame = true
					askIDR = true
				}
				d.mu.Unlock()
				if askIDR && d.onKeyFrameNeeded != nil {
					go d.onKeyFrameNeeded()
				}
				return
			}
		}
	}

	d.queue = append(d.queue, cmd)
	d.queuedBytes += cmd.byteCost()
	d.cond.Signal()
	d.mu.Unlock()

	if askIDR && d.onKeyFrameNeeded != nil {
		go d.onKeyFrameNeeded()
	}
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

func (d *AsyncVideoDecoder) recordDecodedFrame(now time.Time) {
	d.decodedFrames.Add(1)
	d.fpsMu.Lock()
	d.windowDecoded++
	elapsed := now.Sub(d.windowStart)
	if elapsed >= 500*time.Millisecond {
		fpsTenths := float64(d.windowDecoded) * 10.0 / elapsed.Seconds()
		if fpsTenths > 65535 {
			fpsTenths = 65535
		}
		d.lastFPSTenths = uint16(fpsTenths + 0.5)
		d.windowDecoded = 0
		d.windowStart = now
	}
	d.fpsMu.Unlock()
}

// ConsumeLostPacketCount atomically reads and resets the detected LAV1 sequence gap count.
func (d *AsyncVideoDecoder) ConsumeLostPacketCount() uint64 {
	return d.lostPackets.Swap(0)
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
	qMs := d.ConsumeQueueAgeHighWaterMs()
	d.fpsMu.Lock()
	if time.Since(d.windowStart) > 1500*time.Millisecond && d.windowDecoded == 0 {
		d.lastFPSTenths = 0
	}
	decFPS := d.lastFPSTenths
	d.fpsMu.Unlock()

	var pStats PresenterStats
	if d.presenter != nil {
		pStats = d.presenter.Stats()
	}
	dispQueue := qMs
	if pStats.DisplayQueueMs > dispQueue {
		dispQueue = pStats.DisplayQueueMs
	}
	stale := pStats.StaleFramesReplaced
	if stale > 65535 {
		stale = 65535
	}
	return protocol.VideoReceiverFeedback{
		DisplayQueueMs:      dispQueue,
		DecodedFPSTenths:    decFPS,
		DisplayedFPSTenths:  pStats.DisplayedFPSTenths,
		StaleFramesReplaced: uint16(stale),
		CpuPercentTenths:    cpuPercentTenths,
	}
}

func (d *AsyncVideoDecoder) Close() error {
	d.mu.Lock()
	if !d.closed {
		d.closed = true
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
		d.mu.Unlock()

		now := time.Now()
		d.recordQueueAge(now.Sub(cmd.enqueuedAt))

		if cmd.isConfig {
			if err := d.decoder.Configure(cmd.cfg); err != nil {
				d.triggerRecovery()
			}
			continue
		}

		frame, err := d.decoder.Decode(cmd.msg)
		cmd.msg.Clear()
		if err != nil {
			d.triggerRecovery()
			continue
		}
		if frame != nil {
			d.recordDecodedFrame(time.Now())
			if d.presenter != nil {
				d.presenter.Present(frame)
			} else {
				frame.Release()
			}
		}
	}
}
