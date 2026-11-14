package protocol

import (
	"bytes"
	"encoding/binary"
	"testing"
)

func TestControlFramingUnknownSkipAndMessages(t *testing.T) {
	var dec ControlDecoder

	verWire, err := EncodeProtocolVersionFrame()
	if err != nil {
		t.Fatal(err)
	}
	capsWire, err := EncodeSessionCapabilitiesFrame(KnownCapabilities)
	if err != nil {
		t.Fatal(err)
	}
	// Craft an unknown future frame type 99 (4 bytes payload) in between!
	unknownFrame := make([]byte, FrameHeaderSize+4)
	copy(unknownFrame[0:4], "LAS1")
	unknownFrame[4] = 1
	unknownFrame[5] = 2
	binary.BigEndian.PutUint16(unknownFrame[6:8], 99)
	binary.BigEndian.PutUint32(unknownFrame[8:12], 4)
	copy(unknownFrame[12:16], "futr")

	pingWire, _ := EncodeNonceMessage(MsgPing, 0x0102030405060708)
	fbWire, _ := EncodeVideoReceiverFeedbackFrame(VideoReceiverFeedback{
		DisplayQueueMs:      18,
		DecodedFPSTenths:    600,
		DisplayedFPSTenths:  598,
		StaleFramesReplaced: 2,
		CpuPercentTenths:    425,
	})
	actWire, _ := EncodeVideoSenderActivityFrame(VideoSenderActivity{
		Idle:                 true,
		LastFrameTimestampMs: 123456,
	})

	stream := bytes.Join([][]byte{verWire, unknownFrame, capsWire, pingWire, fbWire, actWire}, nil)
	// Feed 7 bytes at a time to test incremental buffering.
	for i := 0; i < len(stream); i += 7 {
		end := min(i+7, len(stream))
		dec.Append(stream[i:end])
	}

	f1, ok, err := dec.TryReadFrame()
	if err != nil || !ok {
		t.Fatalf("f1 err=%v ok=%v", err, ok)
	}
	pv, err := DecodeProtocolVersionFrame(f1)
	if err != nil || !IsCompatibleProtocolVersion(pv) || pv.String() != "1.0.0" {
		t.Fatalf("pv=%v err=%v", pv, err)
	}

	f2, ok, err := dec.TryReadFrame()
	if err != nil || !ok {
		t.Fatalf("f2 err=%v ok=%v", err, ok)
	}
	if dec.SkippedFrameCount() != 1 || dec.LastSkippedType() != 99 {
		t.Fatalf("expected skipped count=1 type=99, got %d / %d", dec.SkippedFrameCount(), dec.LastSkippedType())
	}
	caps, err := DecodeSessionCapabilitiesFrame(f2)
	if err != nil || caps != KnownCapabilities {
		t.Fatalf("caps=%x err=%v", caps, err)
	}

	f3, ok, err := dec.TryReadFrame()
	if err != nil || !ok {
		t.Fatal(err)
	}
	nonce, err := DecodeNonceFrame(f3)
	if err != nil || nonce != 0x0102030405060708 {
		t.Fatalf("nonce=%x err=%v", nonce, err)
	}

	f4, ok, err := dec.TryReadFrame()
	if err != nil || !ok {
		t.Fatal(err)
	}
	fb, err := DecodeVideoReceiverFeedbackFrame(f4)
	if err != nil || fb.CpuPercentTenths != 425 || fb.DecodedFPSTenths != 600 {
		t.Fatalf("fb=%+v err=%v", fb, err)
	}

	f5, ok, err := dec.TryReadFrame()
	if err != nil || !ok {
		t.Fatal(err)
	}
	act, err := DecodeVideoSenderActivityFrame(f5)
	if err != nil || !act.Idle || act.LastFrameTimestampMs != 123456 {
		t.Fatalf("act=%+v err=%v", act, err)
	}
}

func TestCodecNegotiationAndAuthContext(t *testing.T) {
	local := CapVideoCodecSelection | CapH264Hardware | CapH264Software | CapHEVCHardware
	peer := CapVideoCodecSelection | CapH264Hardware | CapHEVCHardware
	if got := DefaultCodecProfile(local, peer); got != CodecProfileHEVCHardware {
		t.Fatalf("expected HEVCHardware default, got %v", got)
	}
	if got := DefaultCodecProfile(local|CapVideoPreferH264, peer); got != CodecProfileH264Hardware {
		t.Fatalf("expected H264Hardware when PreferH264 set, got %v", got)
	}
	cmdStr, err := EncodeCodecCommand(CodecCmdRequest, 3, CodecProfileH264Software)
	if err != nil || cmdStr != "request:3:2" {
		t.Fatalf("cmdStr=%q err=%v", cmdStr, err)
	}
	cmd, rev, prof, ok := DecodeCodecCommand(cmdStr)
	if !ok || cmd != CodecCmdRequest || rev != 3 || prof != CodecProfileH264Software {
		t.Fatalf("decoded=%v %d %v %v", cmd, rev, prof, ok)
	}

	var rNonce, aNonce [32]byte
	rNonce[0] = 0xAA
	aNonce[0] = 0xBB
	ctxBytes, err := BuildAuthenticationContext(
		AdmissionChannelBinding(),
		AuthPeerTranscript{
			DisplayName:  "Workstation-IT",
			Nonce:        rNonce,
			Capabilities: local,
			Version:      ProtocolVersion{1, 0, 0},
		},
		AuthPeerTranscript{
			DisplayName:  "Support-Mac",
			Nonce:        aNonce,
			Capabilities: peer,
			Version:      ProtocolVersion{1, 0, 0},
		},
	)
	if err != nil || !bytes.HasPrefix(ctxBytes, []byte("LetsAssist OPAQUE transcript v4\x00")) {
		t.Fatalf("BuildAuthenticationContext err=%v", err)
	}
}

func TestVideoInputCursorAndResolutionWire(t *testing.T) {
	// Video LAV1
	cfgWire, err := EncodeVideoConfiguration(VideoEncoderConfiguration{
		Codec:      VideoCodecH264,
		Width:      1920,
		Height:     1080,
		FPSNum:     60,
		FPSDen:     1,
		BitrateBps: 4_000_000,
	}, 0)
	if err != nil {
		t.Fatal(err)
	}
	frameWire, err := EncodeVideoWireMessage(VideoWireMessage{
		MessageType: VideoMsgFrame,
		Codec:       VideoCodecH264,
		KeyFrame:    true,
		Sequence:    1,
		TimestampMs: 33,
		DurationMs:  16,
		Payload:     []byte{0x00, 0x00, 0x00, 0x01, 0x65},
	})
	if err != nil {
		t.Fatal(err)
	}
	if seq, ts, ok := TryReadVideoFrameTrace(frameWire); !ok || seq != 1 || ts != 33 {
		t.Fatalf("trace=%d %d %v", seq, ts, ok)
	}
	var vp VideoStreamParser
	var val VideoStreamStateValidator
	val.AllowCodecChanges = true
	vp.Append(cfgWire)
	vp.Append(frameWire)
	for i := 0; i < 2; i++ {
		msg, ok, err := vp.TryRead()
		if err != nil || !ok {
			t.Fatalf("iter %d: %v %v", i, ok, err)
		}
		if err := val.Accept(msg); err != nil {
			t.Fatalf("validator iter %d: %v", i, err)
		}
	}

	// Input LAI1
	inWire, err := EncodeRemoteInputEvent(RemoteInputEvent{
		Kind:         InputKindKey,
		Action:       InputActionPress,
		Sequence:     1,
		HIDUsagePage: 0x0007,
		HIDUsageID:   0x0004,
	})
	if err != nil {
		t.Fatal(err)
	}
	inDec, err := DecodeRemoteInputEvent(inWire)
	if err != nil || inDec.HIDUsageID != 0x0004 {
		t.Fatalf("inDec=%+v err=%v", inDec, err)
	}
	var seqVal InputSequenceValidator
	if seqVal.ExpectedSequence() != 0 {
		t.Fatalf("initial ExpectedSequence = %d; want 0", seqVal.ExpectedSequence())
	}
	if err := seqVal.Accept(0); err != nil {
		t.Fatal(err)
	}
	if err := seqVal.Accept(1); err != nil {
		t.Fatal(err)
	}
	if err := seqVal.Accept(1); err == nil {
		t.Fatal("duplicate input sequence accepted")
	}
	if err := seqVal.Accept(3); err == nil {
		t.Fatal("skipped input sequence accepted")
	}
	seqVal.Reset()
	if seqVal.ExpectedSequence() != 0 {
		t.Fatalf("ExpectedSequence after Reset = %d; want 0", seqVal.ExpectedSequence())
	}
	if err := seqVal.Accept(0); err != nil {
		t.Fatalf("Accept(0) after Reset failed: %v", err)
	}

	// Cursor LAC2 v3
	pixels := bytes.Repeat([]byte{0x10, 0x20, 0x30, 0xFF}, 4*4)
	fp := CursorImageFingerprint(4, 4, 1, 2, pixels)
	curWire, err := EncodeRemoteCursorState(RemoteCursorState{
		Visible:     true,
		Shape:       CursorShapeHand,
		NormX:       32768,
		NormY:       16384,
		Width:       24,
		Height:      24,
		HotspotX:    4,
		HotspotY:    2,
		ImageID:     fp,
		ImageWidth:  4,
		ImageHeight: 4,
		ImageHotX:   1,
		ImageHotY:   2,
		ImageBGRA:   pixels,
	}, true)
	if err != nil {
		t.Fatal(err)
	}
	curDec, err := DecodeRemoteCursorState(curWire)
	if err != nil || curDec.ImageID != fp || !bytes.Equal(curDec.ImageBGRA, pixels) {
		t.Fatalf("curDec=%+v err=%v", curDec, err)
	}

	// Resolution
	resTxt, err := EncodeResolutionMessage(ResolutionMessage{
		Kind:      ResMsgCatalog,
		Sequence:  7,
		CatalogID: 2,
		Selected:  1,
		Modes: []ResolutionMode{
			{Width: 1920, Height: 1080, PhysicalWidth: 3840, PhysicalHeight: 2160},
			{Width: 1280, Height: 720, PhysicalWidth: 1280, PhysicalHeight: 720},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	resDec, err := DecodeResolutionMessage(resTxt)
	if err != nil || resDec.Selected != 1 || len(resDec.Modes) != 2 || resDec.Modes[0].PhysicalWidth != 3840 {
		t.Fatalf("resDec=%+v err=%v", resDec, err)
	}
}

func TestProtocolWireStrictness(t *testing.T) {
	// 1. LAI1 rejects non-zero coordinates on MouseButton/MouseWheel and non-zero reserved bytes on non-Text.
	if _, err := EncodeRemoteInputEvent(RemoteInputEvent{
		Kind:   InputKindMouseButton,
		Action: InputActionPress,
		Button: MouseButtonLeft,
		NormX:  100,
	}); err == nil {
		t.Fatal("expected MouseButton with non-zero NormX to be rejected")
	}
	if _, err := EncodeRemoteInputEvent(RemoteInputEvent{
		Kind:       InputKindMouseWheel,
		NormY:      50,
		WheelDelta: 120,
	}); err == nil {
		t.Fatal("expected MouseWheel with non-zero NormY to be rejected")
	}
	if InputKindMouseMove != 1 || InputKindMouseButton != 2 || InputKindMouseWheel != 3 || InputKindKey != 4 || InputKindText != 5 {
		t.Fatalf("unexpected InputKind ordinals: %d %d %d %d %d", InputKindMouseMove, InputKindMouseButton, InputKindMouseWheel, InputKindKey, InputKindText)
	}
	if InputActionNone != 0 || InputActionPress != 1 || InputActionRelease != 2 {
		t.Fatalf("unexpected InputAction ordinals: %d %d %d", InputActionNone, InputActionPress, InputActionRelease)
	}
	if MouseButtonNone != 0 || MouseButtonLeft != 1 || MouseButtonRight != 2 || MouseButtonMiddle != 3 || MouseButtonBack != 4 || MouseButtonForward != 5 {
		t.Fatalf("unexpected MouseButton ordinals: %d %d %d %d %d %d", MouseButtonNone, MouseButtonLeft, MouseButtonRight, MouseButtonMiddle, MouseButtonBack, MouseButtonForward)
	}

	moveWire, err := EncodeRemoteInputEvent(RemoteInputEvent{
		Kind:  InputKindMouseMove,
		NormX: 1234,
		NormY: 5678,
	})
	if err != nil {
		t.Fatalf("Encode MouseMove failed: %v", err)
	}
	if moveWire[5] != 1 {
		t.Fatalf("moveWire[5] = %d; want 1", moveWire[5])
	}
	zeroKindWire := append([]byte(nil), moveWire...)
	zeroKindWire[5] = 0
	if _, err := DecodeRemoteInputEvent(zeroKindWire); err == nil {
		t.Fatal("expected DecodeRemoteInputEvent to reject zeroed kind byte")
	}
	binary.BigEndian.PutUint32(moveWire[28:32], 0x41)
	if _, err := DecodeRemoteInputEvent(moveWire); err == nil {
		t.Fatal("expected DecodeRemoteInputEvent to reject non-zero reserved text bytes on MouseMove")
	}

	// 2. LAC2 CursorShape ordinals must match Pascal LetsAssistCursorProtocol.pas exactly.
	if CursorShapeArrow != 0 || CursorShapeIBeam != 1 || CursorShapeWait != 2 ||
		CursorShapeCross != 3 || CursorShapeUpArrow != 4 || CursorShapeSizeNWSE != 5 ||
		CursorShapeSizeNESW != 6 || CursorShapeSizeWE != 7 || CursorShapeSizeNS != 8 ||
		CursorShapeSizeAll != 9 || CursorShapeNo != 10 || CursorShapeHand != 11 ||
		CursorShapeAppStarting != 12 {
		t.Fatal("CursorShape ordinals drifted from Pascal wire spec")
	}
	if err := ValidateRemoteCursorState(RemoteCursorState{Visible: true, Shape: CursorShapeArrow}, false); err == nil {
		t.Fatal("expected ValidateRemoteCursorState to reject 0x0 base dimensions")
	}
	if err := ValidateRemoteCursorState(RemoteCursorState{Visible: true, Width: 513, Height: 16}, false); err == nil {
		t.Fatal("expected ValidateRemoteCursorState to reject Width > 512")
	}
	if err := ValidateRemoteCursorState(RemoteCursorState{Visible: true, Width: 16, Height: 16, HotspotX: 16}, false); err == nil {
		t.Fatal("expected ValidateRemoteCursorState to reject HotspotX >= Width")
	}
	autoV2Wire, err := EncodeRemoteCursorState(RemoteCursorState{Visible: true, Shape: CursorShapeHand}, false)
	if err != nil {
		t.Fatalf("EncodeRemoteCursorState auto-fill failed: %v", err)
	}
	autoV2Dec, err := DecodeRemoteCursorState(autoV2Wire)
	if err != nil || autoV2Dec.Width != 16 || autoV2Dec.Height != 16 {
		t.Fatalf("unexpected auto-filled v2 cursor: %+v err=%v", autoV2Dec, err)
	}

	// 3. Resolution protocol strictness: 1-based Selected, Seq >= 1, Cat >= 1, Layout bounds, max 64 modes.
	noneCat, err := EncodeResolutionMessage(ResolutionMessage{
		Kind:      ResMsgCatalog,
		Sequence:  1,
		CatalogID: 1,
		Selected:  0,
		Modes:     []ResolutionMode{{Width: 1920, Height: 1080}},
	})
	if err != nil {
		t.Fatalf("Catalog with Selected=0 (none) failed: %v", err)
	}
	if _, err := DecodeResolutionMessage(noneCat); err != nil {
		t.Fatalf("Decode Catalog Selected=0 failed: %v", err)
	}
	badRes := []ResolutionMessage{
		{Kind: ResMsgList, Sequence: 0},
		{Kind: ResMsgSet, Sequence: 1, CatalogID: 0, Selected: 1},
		{Kind: ResMsgSet, Sequence: 1, CatalogID: 1, Selected: 0},
		{Kind: ResMsgLayout, Sequence: 1, Height: 0, TopInset: 0},
		{Kind: ResMsgLayout, Sequence: 1, Height: MaxLayoutHeight + 1, TopInset: 0},
		{Kind: ResMsgLayout, Sequence: 1, Height: 1000, TopInset: 251},
		{Kind: ResMsgCatalog, Sequence: 1, CatalogID: 1, Selected: 0, Modes: make([]ResolutionMode, MaxResolutionModes+1)},
	}
	for i, msg := range badRes {
		if _, err := EncodeResolutionMessage(msg); err == nil {
			t.Fatalf("case %d (%+v): expected EncodeResolutionMessage error", i, msg)
		}
	}
	for _, raw := range []string{"list|0", "set|1|0|1", "set|1|1|0", "layout|1|1000|300", "catalog|1|0|0"} {
		if _, err := DecodeResolutionMessage(raw); err == nil {
			t.Fatalf("expected DecodeResolutionMessage(%q) to fail", raw)
		}
	}
}
