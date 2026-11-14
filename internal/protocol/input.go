package protocol

import (
	"bytes"
	"encoding/binary"
	"fmt"
)

const (
	InputEventWireSize = 32
	InputWireVersion   = 1
	MaxWheelDelta      = 12000
)

var inputMagic = [4]byte{'L', 'A', 'I', '1'}

type InputKind uint8

const (
	InputKindMouseMove   InputKind = 1
	InputKindMouseButton InputKind = 2
	InputKindMouseWheel  InputKind = 3
	InputKindKey         InputKind = 4
	InputKindText        InputKind = 5
)

type InputAction uint8

const (
	InputActionNone    InputAction = 0
	InputActionPress   InputAction = 1
	InputActionRelease InputAction = 2
)

type MouseButton uint8

const (
	MouseButtonNone    MouseButton = 0
	MouseButtonLeft    MouseButton = 1
	MouseButtonRight   MouseButton = 2
	MouseButtonMiddle  MouseButton = 3
	MouseButtonBack    MouseButton = 4
	MouseButtonForward MouseButton = 5
)

// RemoteInputEvent represents the fixed 32-byte LAI1 input payload.
type RemoteInputEvent struct {
	Kind         InputKind
	Action       InputAction
	Button       MouseButton
	Sequence     uint64
	NormX        uint16 // 0..65535 normalized coordinate
	NormY        uint16 // 0..65535 normalized coordinate
	WheelDelta   int32  // -12000..12000 (non-zero for MouseWheel)
	HIDUsagePage uint16 // 0x0007 Keyboard/Keypad for InputKindKey
	HIDUsageID   uint16
	CodePoint    uint32 // Unicode scalar >= 0x20, != 0x7F for InputKindText
}

// ValidateRemoteInputEvent checks all field cross-invariants matching Pascal.
func ValidateRemoteInputEvent(ev RemoteInputEvent) error {
	switch ev.Kind {
	case InputKindMouseMove:
		if ev.Action != InputActionNone || ev.Button != MouseButtonNone ||
			ev.WheelDelta != 0 || ev.HIDUsagePage != 0 || ev.HIDUsageID != 0 || ev.CodePoint != 0 {
			return fmt.Errorf("%w: invalid mouse move fields", ErrProtocol)
		}
	case InputKindMouseButton:
		if (ev.Action != InputActionPress && ev.Action != InputActionRelease) ||
			ev.Button < MouseButtonLeft || ev.Button > MouseButtonForward ||
			ev.NormX != 0 || ev.NormY != 0 ||
			ev.WheelDelta != 0 || ev.HIDUsagePage != 0 || ev.HIDUsageID != 0 || ev.CodePoint != 0 {
			return fmt.Errorf("%w: invalid mouse button fields", ErrProtocol)
		}
	case InputKindMouseWheel:
		if ev.Action != InputActionNone || ev.Button != MouseButtonNone ||
			ev.NormX != 0 || ev.NormY != 0 ||
			ev.WheelDelta == 0 || ev.WheelDelta < -MaxWheelDelta || ev.WheelDelta > MaxWheelDelta ||
			ev.HIDUsagePage != 0 || ev.HIDUsageID != 0 || ev.CodePoint != 0 {
			return fmt.Errorf("%w: invalid mouse wheel fields", ErrProtocol)
		}
	case InputKindKey:
		if (ev.Action != InputActionPress && ev.Action != InputActionRelease) ||
			ev.Button != MouseButtonNone || ev.NormX != 0 || ev.NormY != 0 ||
			ev.WheelDelta != 0 || ev.HIDUsagePage == 0 || ev.HIDUsageID == 0 || ev.CodePoint != 0 {
			return fmt.Errorf("%w: invalid key event fields", ErrProtocol)
		}
	case InputKindText:
		if ev.Action != InputActionNone || ev.Button != MouseButtonNone ||
			ev.NormX != 0 || ev.NormY != 0 || ev.WheelDelta != 0 ||
			ev.HIDUsagePage != 0 || ev.HIDUsageID != 0 || !isValidInputCodePoint(ev.CodePoint) {
			return fmt.Errorf("%w: invalid text input fields", ErrProtocol)
		}
	default:
		return fmt.Errorf("%w: unknown input kind %d", ErrProtocol, ev.Kind)
	}
	return nil
}

func isValidInputCodePoint(cp uint32) bool {
	if cp < 0x20 || cp == 0x7F || cp > 0x10FFFF {
		return false
	}
	if cp >= 0xD800 && cp <= 0xDFFF {
		return false
	}
	return true
}

// EncodeRemoteInputEvent encodes a 32-byte LAI1 payload.
func EncodeRemoteInputEvent(ev RemoteInputEvent) ([]byte, error) {
	if err := ValidateRemoteInputEvent(ev); err != nil {
		return nil, err
	}
	var out [InputEventWireSize]byte
	copy(out[0:4], inputMagic[:])
	out[4] = InputWireVersion
	out[5] = byte(ev.Kind)
	out[6] = byte(ev.Action)
	out[7] = byte(ev.Button)
	binary.BigEndian.PutUint64(out[8:16], ev.Sequence)
	binary.BigEndian.PutUint16(out[16:18], ev.NormX)
	binary.BigEndian.PutUint16(out[18:20], ev.NormY)
	binary.BigEndian.PutUint32(out[20:24], uint32(ev.WheelDelta))
	binary.BigEndian.PutUint16(out[24:26], ev.HIDUsagePage)
	binary.BigEndian.PutUint16(out[26:28], ev.HIDUsageID)
	binary.BigEndian.PutUint32(out[28:32], ev.CodePoint)
	return out[:], nil
}

// EncodeRemoteInputFrame wraps an encoded LAI1 payload inside a LAS1 MsgRemoteInputEvent frame.
func EncodeRemoteInputFrame(ev RemoteInputEvent) ([]byte, error) {
	payload, err := EncodeRemoteInputEvent(ev)
	if err != nil {
		return nil, err
	}
	return EncodeFrame(MsgRemoteInputEvent, payload)
}

// DecodeRemoteInputEvent parses a 32-byte LAI1 payload.
func DecodeRemoteInputEvent(data []byte) (RemoteInputEvent, error) {
	if len(data) != InputEventWireSize {
		return RemoteInputEvent{}, fmt.Errorf("%w: LAI1 length %d != 32", ErrProtocol, len(data))
	}
	if !bytes.Equal(data[0:4], inputMagic[:]) || data[4] != InputWireVersion {
		return RemoteInputEvent{}, fmt.Errorf("%w: invalid LAI1 header", ErrProtocol)
	}
	ev := RemoteInputEvent{
		Kind:         InputKind(data[5]),
		Action:       InputAction(data[6]),
		Button:       MouseButton(data[7]),
		Sequence:     binary.BigEndian.Uint64(data[8:16]),
		NormX:        binary.BigEndian.Uint16(data[16:18]),
		NormY:        binary.BigEndian.Uint16(data[18:20]),
		WheelDelta:   int32(binary.BigEndian.Uint32(data[20:24])),
		HIDUsagePage: binary.BigEndian.Uint16(data[24:26]),
		HIDUsageID:   binary.BigEndian.Uint16(data[26:28]),
		CodePoint:    binary.BigEndian.Uint32(data[28:32]),
	}
	if ev.Kind != InputKindText && ev.CodePoint != 0 {
		return RemoteInputEvent{}, fmt.Errorf("%w: non-zero text reserved bytes for non-text input", ErrProtocol)
	}
	if err := ValidateRemoteInputEvent(ev); err != nil {
		return RemoteInputEvent{}, err
	}
	return ev, nil
}

// InputSequenceValidator ensures strictly contiguous input sequence numbers starting at 0.
type InputSequenceValidator struct {
	expectedSequence uint64
}

func (v *InputSequenceValidator) ExpectedSequence() uint64 {
	return v.expectedSequence
}

func (v *InputSequenceValidator) Reset() {
	v.expectedSequence = 0
}

func (v *InputSequenceValidator) Accept(sequence uint64) error {
	if sequence != v.expectedSequence {
		return fmt.Errorf("%w: unexpected input sequence %d (expected %d)", ErrProtocol, sequence, v.expectedSequence)
	}
	v.expectedSequence++
	return nil
}
