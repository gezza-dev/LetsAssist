package media

import (
	"math"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

const (
	// ProgressiveStartup constants (LetsAssistVideoProgressiveStartup.pas)
	StartupHorizon       = 30 * time.Second
	StartupMinWindow     = 750 * time.Millisecond
	StartupMaxWindowGap  = 1500 * time.Millisecond
	StartupStepCooldown  = 3 * time.Second
	StartupMinMotionFPS  = 8.0
	StartupMinSentBytes  = 16 * 1024
	StartupGoodPendingMs = 150
	StartupBadPendingMs  = 350

	// SenderPressure constants (LetsAssistVideoSenderPressure.pas)
	PressureElevatedCPUTenths = 850 // 85.0%
	PressureSevereCPUTenths   = 950 // 95.0%
	PressureRunningSevereMs   = 2000
	PressureEncodeElevatedMs  = 200
	PressureEncodeSevereMs    = 500
	PressureMaxInterval       = 1000 * time.Millisecond

	// StaticDesktopRecovery constants (LetsAssistStaticVideoRecovery.pas)
	InitialRefineHorizon  = 10 * time.Second
	StaticIdleThreshold   = 1 * time.Second
	StaticArmMotionFrames = 8
)

// StartupWindowSample feeds one transport/motion telemetry window into ProgressiveStartup.
type StartupWindowSample struct {
	Now          time.Time
	Window       time.Duration
	MotionFrames int
	SentBytes    uint64
	DoneBytes    uint64
	PendingBytes uint64
	Blocked      bool
}

// StartupDecision describes an exploratory bitrate step-up or rollback.
type StartupDecision int

const (
	StartupHold StartupDecision = iota
	StartupStepUp
	StartupRollback
)

// ProgressiveStartup implements LetsAssistVideoProgressiveStartup.pas:
// explores +50% bitrate steps during the first 30 seconds on 2 consecutive healthy motion windows,
// and rolls back permanently on 2 consecutive congested windows.
type ProgressiveStartup struct {
	startedAt       time.Time
	lastStepAt      time.Time
	currentBitrate  uint32
	previousBitrate uint32
	maxBitrate      uint32
	goodStreak      int
	badStreak       int
	steppedOnce     bool
	finished        bool
}

func NewProgressiveStartup(initialBps, maxBps uint32, now time.Time) *ProgressiveStartup {
	if maxBps < initialBps {
		maxBps = initialBps
	}
	return &ProgressiveStartup{
		startedAt:       now,
		currentBitrate:  initialBps,
		previousBitrate: initialBps,
		maxBitrate:      maxBps,
	}
}

func (p *ProgressiveStartup) CurrentBitrate() uint32 { return p.currentBitrate }
func (p *ProgressiveStartup) Finished() bool         { return p.finished }

func (p *ProgressiveStartup) Observe(s StartupWindowSample) (StartupDecision, uint32) {
	if p.finished {
		return StartupHold, p.currentBitrate
	}
	if !p.startedAt.IsZero() && s.Now.Sub(p.startedAt) > StartupHorizon {
		p.finished = true
		return StartupHold, p.currentBitrate
	}
	if s.Window < StartupMinWindow {
		return StartupHold, p.currentBitrate
	}
	if s.Window > StartupMaxWindowGap {
		p.goodStreak = 0
		p.badStreak = 0
		return StartupHold, p.currentBitrate
	}

	// Estimate pending drain time in ms at current bitrate (bytes * 8000 / bps).
	var pendingDrainMs uint64
	if p.currentBitrate > 0 && s.PendingBytes > 0 {
		pendingDrainMs = (s.PendingBytes * 8000) / uint64(p.currentBitrate)
	}

	isBad := s.Blocked || pendingDrainMs > StartupBadPendingMs
	if isBad {
		p.goodStreak = 0
		p.badStreak++
		if p.badStreak >= 2 {
			p.finished = true
			if p.steppedOnce && p.previousBitrate < p.currentBitrate {
				p.currentBitrate = p.previousBitrate
				return StartupRollback, p.currentBitrate
			}
		}
		return StartupHold, p.currentBitrate
	}
	p.badStreak = 0

	fps := float64(s.MotionFrames) / s.Window.Seconds()
	doneHealthy := s.SentBytes >= StartupMinSentBytes &&
		s.DoneBytes >= StartupMinSentBytes &&
		s.DoneBytes*10 >= s.SentBytes*9
	isGood := fps >= StartupMinMotionFPS && doneHealthy && pendingDrainMs <= StartupGoodPendingMs
	if !isGood {
		p.goodStreak = 0
		return StartupHold, p.currentBitrate
	}

	p.goodStreak++
	if p.goodStreak >= 2 && (p.lastStepAt.IsZero() || s.Now.Sub(p.lastStepAt) >= StartupStepCooldown) {
		p.goodStreak = 0
		if p.currentBitrate >= p.maxBitrate {
			p.finished = true
			return StartupHold, p.currentBitrate
		}
		next := uint64(p.currentBitrate) * 3 / 2 // +50%
		if next > uint64(p.maxBitrate) {
			next = uint64(p.maxBitrate)
		}
		p.previousBitrate = p.currentBitrate
		p.currentBitrate = uint32(next)
		p.steppedOnce = true
		p.lastStepAt = s.Now
		if p.currentBitrate >= p.maxBitrate {
			p.finished = true
		}
		return StartupStepUp, p.currentBitrate
	}
	return StartupHold, p.currentBitrate
}

// CongestionLevel classifies sender or receiver overload severity.
type CongestionLevel uint8

const (
	CongestionClear CongestionLevel = iota
	CongestionElevated
	CongestionSevere
)

// SenderPressure implements LetsAssistVideoSenderPressure.pas:
// adaptive frame-capture pacing floor and encoder/CPU overload classification.
type SenderPressure struct {
	ewmaEncodeMs      float64
	initialized       bool
	elevatedEncStreak int
	severeEncStreak   int
	cpuPercentTenths  uint16
}

func (sp *SenderPressure) SetCPUPercentTenths(cpuTenths uint16) {
	if cpuTenths > 1000 {
		cpuTenths = 1000
	}
	sp.cpuPercentTenths = cpuTenths
}

func (sp *SenderPressure) RecordEncodeDuration(d time.Duration) {
	ms := float64(d.Microseconds()) / 1000.0
	if !sp.initialized {
		sp.ewmaEncodeMs = ms
		sp.initialized = true
	} else {
		sp.ewmaEncodeMs = sp.ewmaEncodeMs*0.75 + ms*0.25
	}
	if d >= PressureEncodeSevereMs*time.Millisecond {
		sp.severeEncStreak++
		sp.elevatedEncStreak++
	} else if d >= PressureEncodeElevatedMs*time.Millisecond {
		sp.elevatedEncStreak++
		sp.severeEncStreak = 0
	} else {
		sp.elevatedEncStreak = 0
		sp.severeEncStreak = 0
	}
}

// PacingInterval returns the minimum capture interval clamped to [profileInterval, 1000ms].
func (sp *SenderPressure) PacingInterval(profileInterval time.Duration) time.Duration {
	return sp.pacingInterval(profileInterval, true)
}

func (sp *SenderPressure) pacingInterval(profileInterval time.Duration, includeEncodeCost bool) time.Duration {
	if profileInterval <= 0 {
		profileInterval = 16 * time.Millisecond
	}
	interval := profileInterval
	if includeEncodeCost && sp.initialized && sp.ewmaEncodeMs > 0 {
		floorMs := math.Ceil(sp.ewmaEncodeMs * 1.15)
		floorDur := time.Duration(floorMs) * time.Millisecond
		if floorDur > interval {
			interval = floorDur
		}
	}
	if sp.cpuPercentTenths >= PressureSevereCPUTenths {
		interval *= 2
	} else if sp.cpuPercentTenths >= PressureElevatedCPUTenths {
		interval = (interval * 3) / 2
	}
	if interval > PressureMaxInterval {
		interval = PressureMaxInterval
	}
	if interval < profileInterval {
		interval = profileInterval
	}
	return interval
}

// Congestion evaluates CPU load, an optional in-flight encode call duration, and encode latency streaks.
func (sp *SenderPressure) Congestion(runningEncode time.Duration) CongestionLevel {
	if sp.cpuPercentTenths >= PressureSevereCPUTenths ||
		runningEncode >= PressureRunningSevereMs*time.Millisecond ||
		sp.severeEncStreak >= 2 {
		return CongestionSevere
	}
	if sp.cpuPercentTenths >= PressureElevatedCPUTenths || sp.elevatedEncStreak >= 2 {
		return CongestionElevated
	}
	return CongestionClear
}

// StaticDesktopRecovery implements LetsAssistStaticVideoRecovery.pas:
// InitialVideoRefinement (once within 10s of first frame) and StaticVideoRecovery
// (arms after >= 8 motion frames, triggers a single crispness refinement frame after >= 1s + 2 healthy idle reports).
type StaticDesktopRecovery struct {
	firstFrameAt      time.Time
	lastMotionAt      time.Time
	initialDone       bool
	initialClearCount int

	motionRun      int
	armed          bool
	idleClearCount int
}

func (r *StaticDesktopRecovery) RecordMotionFrame(now time.Time) {
	if r.firstFrameAt.IsZero() {
		r.firstFrameAt = now
	}
	r.lastMotionAt = now
	r.initialClearCount = 0
	r.idleClearCount = 0
	r.motionRun++
	if r.motionRun >= StaticArmMotionFrames {
		r.armed = true
	}
}

// ObserveIdle evaluates whether a static-desktop refinement frame/keyframe should be emitted.
func (r *StaticDesktopRecovery) ObserveIdle(now time.Time, healthy bool) bool {
	if r.firstFrameAt.IsZero() || r.lastMotionAt.IsZero() {
		return false
	}
	if !healthy {
		r.initialClearCount = 0
		r.idleClearCount = 0
		return false
	}
	if now.Sub(r.lastMotionAt) < StaticIdleThreshold {
		return false
	}

	// 1. InitialVideoRefinement within 10s of first frame
	if !r.initialDone && now.Sub(r.firstFrameAt) <= InitialRefineHorizon {
		r.initialClearCount++
		if r.initialClearCount >= 2 {
			r.initialDone = true
			r.initialClearCount = 0
			return true
		}
	} else {
		r.initialDone = true
	}

	// 2. StaticVideoRecovery after >= 8 motion frames
	if r.armed {
		r.idleClearCount++
		if r.idleClearCount >= 2 {
			r.armed = false
			r.motionRun = 0
			r.idleClearCount = 0
			return true
		}
	}
	return false
}

// BitrateController coordinates QualityPreset, ProgressiveStartup, SenderPressure,
// receiver feedback, and dynamic resolution scaling (100% / 75% / 50%).
type BitrateController struct {
	preset                    QualityPreset
	desktop                   bool
	constrained               bool
	usePascalResolutionLimits bool
	profile                   QualityProfile
	startup                   *ProgressiveStartup
	pressure                  SenderPressure
	bitrateBps                uint32
	scalePercent              int // 100, 75, or 50
	clearStreak               int
	severeStreak              int
}

func NewBitrateController(preset QualityPreset, width, height int, now time.Time) *BitrateController {
	prof := ProfileForPreset(preset, width, height)
	return &BitrateController{
		preset:       preset,
		profile:      prof,
		startup:      NewProgressiveStartup(prof.InitialBitrateBps, prof.MaxBitrateBps, now),
		bitrateBps:   prof.InitialBitrateBps,
		scalePercent: 100,
	}
}

func (bc *BitrateController) BitrateBps() uint32        { return bc.bitrateBps }
func (bc *BitrateController) ScalePercent() int         { return bc.scalePercent }
func (bc *BitrateController) TargetFPS() uint32         { return bc.profile.TargetFPS }
func (bc *BitrateController) Preset() QualityPreset     { return bc.preset }
func (bc *BitrateController) Pressure() *SenderPressure { return &bc.pressure }

func (bc *BitrateController) SetPreset(preset QualityPreset, width, height int, now time.Time) uint32 {
	bc.preset = preset
	bc.profile = ProfileForPreset(preset, width, height)
	if bc.desktop {
		bc.profile = desktopProfile(preset, bc.constrained && !bc.usePascalResolutionLimits)
	}
	bc.startup = NewProgressiveStartup(bc.profile.InitialBitrateBps, bc.profile.MaxBitrateBps, now)
	bc.bitrateBps = bc.profile.InitialBitrateBps
	bc.scalePercent = 100
	bc.clearStreak = 0
	bc.severeStreak = 0
	return bc.bitrateBps
}

func (bc *BitrateController) ObserveStartup(s StartupWindowSample) (changed bool, newBps uint32) {
	dec, bps := bc.startup.Observe(s)
	if dec != StartupHold && bps != bc.bitrateBps {
		bc.bitrateBps = bps
		return true, bc.bitrateBps
	}
	return false, bc.bitrateBps
}

// An idle decoder is healthy when no pictures were lost in the current interval.
func receiverPressure(fb protocol.VideoReceiverFeedback) CongestionLevel {
	decoded, displayed := uint32(fb.DecodedFPSTenths), uint32(fb.DisplayedFPSTenths)
	stale, queue, cpu := fb.StaleFramesReplaced, fb.DisplayQueueMs, fb.CpuPercentTenths
	switch {
	case decoded < 50 && stale >= 10, queue >= 500, cpu >= 950,
		stale >= 15 && decoded >= 50 && displayed*3 < decoded*2,
		decoded >= 50 && queue >= 250 && displayed*2 < decoded:
		return CongestionSevere
	case queue >= 250, cpu >= 850,
		stale >= 5 && decoded >= 50 && displayed*4 < decoded*3,
		decoded >= 50 && queue >= 150 && displayed*4 < decoded*3,
		stale >= 5 && queue >= 100, decoded < 50 && stale >= 5:
		return CongestionElevated
	default:
		return CongestionClear
	}
}

func desktopProfile(preset QualityPreset, constrained bool) QualityProfile {
	var profile QualityProfile
	switch preset {
	case QualityHigh:
		profile = QualityProfile{MaxWidth: 2560, MaxHeight: 1440, TargetFPS: 60, IdleFPS: 10, MaxBitrateBps: 8_000_000}
	case QualityDataSaver:
		profile = QualityProfile{MaxWidth: 1280, MaxHeight: 720, TargetFPS: 12, IdleFPS: 5, MaxBitrateBps: 2_000_000}
	default:
		profile = QualityProfile{MaxWidth: 1920, MaxHeight: 1200, TargetFPS: 30, IdleFPS: 8, MaxBitrateBps: 5_000_000}
	}
	if constrained {
		switch preset {
		case QualityHigh:
			profile.TargetFPS, profile.MaxBitrateBps = 30, 2_000_000
		case QualityBalanced:
			profile.TargetFPS, profile.MaxBitrateBps = 15, 1_500_000
		case QualityDataSaver:
			profile.MaxBitrateBps = 1_000_000
		}
		profile.IdleFPS, profile.InitialBitrateBps, profile.MinBitrateBps = 5, 800_000, 300_000
	} else {
		profile.InitialBitrateBps = min(6_000_000, profile.MaxBitrateBps)
		profile.MinBitrateBps = max(300_000, profile.MaxBitrateBps/4)
	}
	return profile
}

// ObserveFeedback adjusts bitrate and scale factor based on receiver feedback and sender congestion.
func (bc *BitrateController) ObserveFeedback(
	fb protocol.VideoReceiverFeedback,
	pendingBytes uint64,
	runningEncode time.Duration,
) (bitrateChanged bool, scaleChanged bool) {
	return bc.observeFeedback(fb, pendingBytes, runningEncode, CongestionClear)
}

func (bc *BitrateController) observeFeedback(
	fb protocol.VideoReceiverFeedback,
	pendingBytes uint64,
	runningEncode time.Duration,
	network CongestionLevel,
) (bitrateChanged bool, scaleChanged bool) {
	prevBps := bc.bitrateBps
	prevScale := bc.scalePercent

	cong := bc.pressure.Congestion(runningEncode)
	receiver := receiverPressure(fb)
	if bc.desktop {
		cong = max(cong, receiver)
	} else {
		if fb.CpuPercentTenths >= PressureSevereCPUTenths || fb.DisplayQueueMs >= 300 {
			cong = CongestionSevere
		} else if cong == CongestionClear &&
			(fb.CpuPercentTenths >= PressureElevatedCPUTenths || fb.DisplayQueueMs >= 160 || fb.StaleFramesReplaced > 4) {
			cong = CongestionElevated
		}
	}
	if bc.bitrateBps > 0 && pendingBytes > uint64(bc.bitrateBps)*StartupBadPendingMs/8000 {
		network = CongestionSevere
	}
	cong = max(cong, network)

	switch cong {
	case CongestionSevere:
		bc.clearStreak = 0
		bc.severeStreak++
		// Multiplicative cut (-30%)
		cut := uint64(bc.bitrateBps) * 70 / 100
		if cut < uint64(bc.profile.MinBitrateBps) {
			cut = uint64(bc.profile.MinBitrateBps)
		}
		bc.bitrateBps = uint32(cut)
		if !bc.usePascalResolutionLimits && bc.severeStreak >= 3 && bc.bitrateBps <= bc.profile.MinBitrateBps*3/2 {
			if bc.scalePercent == 100 {
				bc.scalePercent = 75
				bc.severeStreak = 0
			} else if bc.scalePercent == 75 {
				bc.scalePercent = 50
				bc.severeStreak = 0
			}
		}

	case CongestionElevated:
		bc.clearStreak = 0
		bc.severeStreak = 0
		cut := uint64(bc.bitrateBps) * 85 / 100
		if cut < uint64(bc.profile.MinBitrateBps) {
			cut = uint64(bc.profile.MinBitrateBps)
		}
		bc.bitrateBps = uint32(cut)

	case CongestionClear:
		bc.severeStreak = 0
		bc.clearStreak++
		// Gentle additive recovery (+8% every 3 clear reports) after startup finishes
		if bc.startup.Finished() && bc.clearStreak >= 3 {
			bc.clearStreak = 0
			if !bc.usePascalResolutionLimits && bc.scalePercent < 100 && bc.bitrateBps >= bc.profile.InitialBitrateBps {
				if bc.scalePercent == 50 {
					bc.scalePercent = 75
				} else {
					bc.scalePercent = 100
				}
			} else if bc.bitrateBps < bc.profile.MaxBitrateBps {
				next := uint64(bc.bitrateBps) * 108 / 100
				if next > uint64(bc.profile.MaxBitrateBps) {
					next = uint64(bc.profile.MaxBitrateBps)
				}
				bc.bitrateBps = uint32(next)
			}
		}
	}

	allowReduction := network == CongestionSevere && receiver == CongestionSevere
	if bc.usePascalResolutionLimits && (bc.bitrateBps != prevBps || allowReduction) {
		bc.updatePascalResolution(allowReduction)
	}
	return bc.bitrateBps != prevBps, bc.scalePercent != prevScale
}

// The Windows Pascal sender changes resolution as bitrate crosses these bands.
// Entry from full resolution requires severe pressure on both ends.
func (bc *BitrateController) updatePascalResolution(allowReduction bool) {
	if bc.profile.MaxBitrateBps == 0 {
		return
	}
	ratio := uint64(bc.bitrateBps) * 100 / uint64(bc.profile.MaxBitrateBps)
	switch bc.scalePercent {
	case 100:
		if allowReduction && ratio <= 35 {
			bc.scalePercent = 50
		} else if allowReduction && ratio <= 60 {
			bc.scalePercent = 75
		}
	case 75:
		if ratio <= 35 {
			bc.scalePercent = 50
		} else if ratio >= 85 {
			bc.scalePercent = 100
		}
	case 50:
		if ratio >= 55 {
			bc.scalePercent = 75
		}
	}
}
