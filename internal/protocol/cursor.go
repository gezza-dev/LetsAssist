package protocol

import (
	"bytes"
	"encoding/binary"
	"fmt"
)

const (
	CursorWireV2Size = 16
	CursorWireV3Size = 32
	CursorWireV2     = 2
	CursorWireV3     = 3
	MaxCursorDim     = 96
)

// CursorShape enumerates standard fallback OS cursor shapes (0..12).
type CursorShape uint8

const (
	CursorShapeArrow       CursorShape = 0
	CursorShapeIBeam       CursorShape = 1
	CursorShapeWait        CursorShape = 2
	CursorShapeCross       CursorShape = 3
	CursorShapeUpArrow     CursorShape = 4
	CursorShapeSizeNWSE    CursorShape = 5
	CursorShapeSizeNESW    CursorShape = 6
	CursorShapeSizeWE      CursorShape = 7
	CursorShapeSizeNS      CursorShape = 8
	CursorShapeSizeAll     CursorShape = 9
	CursorShapeNo          CursorShape = 10
	CursorShapeHand        CursorShape = 11
	CursorShapeAppStarting CursorShape = 12
	MaxCursorShape                     = CursorShapeAppStarting
	MaxCursorBaseDim                   = 512
)

// RemoteCursorState represents a remote cursor position, shape, and optional
// 96x96 BGRA pixel image (LAC2 v2 = 16 bytes, v3 = 32 bytes + optional BGRA).
type RemoteCursorState struct {
	Visible     bool
	Shape       CursorShape
	NormX       uint16
	NormY       uint16
	Width       uint16
	Height      uint16
	HotspotX    uint16
	HotspotY    uint16
	ImageID     uint64
	ImageWidth  uint16
	ImageHeight uint16
	ImageHotX   uint16
	ImageHotY   uint16
	ImageBGRA   []byte // Empty on cached v3 hit; 4*ImageWidth*ImageHeight on new image
}

// CursorImageFingerprint computes the exact FNV-1a 64-bit fingerprint seeded
// with geometry matching LetsAssistCursorProtocol.pas.
func CursorImageFingerprint(width, height, hotX, hotY uint16, bgra []byte) uint64 {
	h := uint64(0xCBF29CE484222325) ^
		uint64(width) ^
		(uint64(height) << 16) ^
		(uint64(hotX) << 32) ^
		(uint64(hotY) << 48)
	for _, b := range bgra {
		h = (h ^ uint64(b)) * 0x100000001B3
	}
	if h == 0 {
		return 1
	}
	return h
}

// ValidateRemoteCursorState validates v2 and v3 cursor fields.
func ValidateRemoteCursorState(c RemoteCursorState, v3 bool) error {
	if c.Shape > MaxCursorShape {
		return fmt.Errorf("%w: invalid cursor shape %d", ErrProtocol, c.Shape)
	}
	if c.Width == 0 || c.Width > MaxCursorBaseDim ||
		c.Height == 0 || c.Height > MaxCursorBaseDim ||
		c.HotspotX >= c.Width || c.HotspotY >= c.Height {
		return fmt.Errorf("%w: invalid cursor base geometry %dx%d hot(%d,%d)",
			ErrProtocol, c.Width, c.Height, c.HotspotX, c.HotspotY)
	}
	if !v3 {
		if c.ImageID != 0 || len(c.ImageBGRA) != 0 {
			return fmt.Errorf("%w: v2 cursor cannot carry image data", ErrProtocol)
		}
		return nil
	}
	if c.ImageID == 0 {
		if c.ImageWidth != 0 || c.ImageHeight != 0 || c.ImageHotX != 0 || c.ImageHotY != 0 || len(c.ImageBGRA) != 0 {
			return fmt.Errorf("%w: zero ImageID with non-zero image metadata", ErrProtocol)
		}
		return nil
	}
	if c.ImageWidth == 0 || c.ImageWidth > MaxCursorDim ||
		c.ImageHeight == 0 || c.ImageHeight > MaxCursorDim ||
		c.ImageHotX >= c.ImageWidth || c.ImageHotY >= c.ImageHeight {
		return fmt.Errorf("%w: invalid cursor image geometry %dx%d hot(%d,%d)",
			ErrProtocol, c.ImageWidth, c.ImageHeight, c.ImageHotX, c.ImageHotY)
	}
	expectedBytes := int(c.ImageWidth) * int(c.ImageHeight) * 4
	if len(c.ImageBGRA) != 0 && len(c.ImageBGRA) != expectedBytes {
		return fmt.Errorf("%w: cursor BGRA length %d != %d", ErrProtocol, len(c.ImageBGRA), expectedBytes)
	}
	return nil
}

// EncodeRemoteCursorState encodes a v2 (16-byte) or v3 (32 + pixels) cursor payload.
func EncodeRemoteCursorState(c RemoteCursorState, allowImages bool) ([]byte, error) {
	if c.Width == 0 || c.Height == 0 {
		if c.ImageWidth > 0 && c.ImageWidth <= MaxCursorBaseDim && c.ImageHeight > 0 && c.ImageHeight <= MaxCursorBaseDim {
			c.Width = c.ImageWidth
			c.Height = c.ImageHeight
			c.HotspotX = c.ImageHotX
			c.HotspotY = c.ImageHotY
		} else {
			c.Width = 16
			c.Height = 16
			c.HotspotX = 0
			c.HotspotY = 0
		}
	}
	useV3 := allowImages && c.ImageID != 0
	if !useV3 {
		c.ImageID = 0
		c.ImageWidth = 0
		c.ImageHeight = 0
		c.ImageHotX = 0
		c.ImageHotY = 0
		c.ImageBGRA = nil
	}
	if err := ValidateRemoteCursorState(c, useV3); err != nil {
		return nil, err
	}
	if !useV3 {
		var out [CursorWireV2Size]byte
		out[0] = CursorWireV2
		if c.Visible {
			out[1] = 1
		}
		out[2] = byte(c.Shape)
		out[3] = 0
		binary.BigEndian.PutUint16(out[4:6], c.NormX)
		binary.BigEndian.PutUint16(out[6:8], c.NormY)
		binary.BigEndian.PutUint16(out[8:10], c.Width)
		binary.BigEndian.PutUint16(out[10:12], c.Height)
		binary.BigEndian.PutUint16(out[12:14], c.HotspotX)
		binary.BigEndian.PutUint16(out[14:16], c.HotspotY)
		return out[:], nil
	}

	out := make([]byte, CursorWireV3Size+len(c.ImageBGRA))
	out[0] = CursorWireV3
	if c.Visible {
		out[1] = 1
	}
	out[2] = byte(c.Shape)
	out[3] = 0
	binary.BigEndian.PutUint16(out[4:6], c.NormX)
	binary.BigEndian.PutUint16(out[6:8], c.NormY)
	binary.BigEndian.PutUint16(out[8:10], c.Width)
	binary.BigEndian.PutUint16(out[10:12], c.Height)
	binary.BigEndian.PutUint16(out[12:14], c.HotspotX)
	binary.BigEndian.PutUint16(out[14:16], c.HotspotY)
	binary.BigEndian.PutUint64(out[16:24], c.ImageID)
	binary.BigEndian.PutUint16(out[24:26], c.ImageWidth)
	binary.BigEndian.PutUint16(out[26:28], c.ImageHeight)
	binary.BigEndian.PutUint16(out[28:30], c.ImageHotX)
	binary.BigEndian.PutUint16(out[30:32], c.ImageHotY)
	copy(out[CursorWireV3Size:], c.ImageBGRA)
	return out, nil
}

// DecodeRemoteCursorState parses a v2 or v3 cursor payload.
func DecodeRemoteCursorState(data []byte) (RemoteCursorState, error) {
	if len(data) < CursorWireV2Size {
		return RemoteCursorState{}, fmt.Errorf("%w: cursor payload too short (%d)", ErrProtocol, len(data))
	}
	ver := data[0]
	if data[1] > 1 || data[3] != 0 {
		return RemoteCursorState{}, fmt.Errorf("%w: invalid cursor header flags", ErrProtocol)
	}
	c := RemoteCursorState{
		Visible:  data[1] == 1,
		Shape:    CursorShape(data[2]),
		NormX:    binary.BigEndian.Uint16(data[4:6]),
		NormY:    binary.BigEndian.Uint16(data[6:8]),
		Width:    binary.BigEndian.Uint16(data[8:10]),
		Height:   binary.BigEndian.Uint16(data[10:12]),
		HotspotX: binary.BigEndian.Uint16(data[12:14]),
		HotspotY: binary.BigEndian.Uint16(data[14:16]),
	}
	switch ver {
	case CursorWireV2:
		if len(data) != CursorWireV2Size {
			return RemoteCursorState{}, fmt.Errorf("%w: v2 cursor length %d != 16", ErrProtocol, len(data))
		}
		if err := ValidateRemoteCursorState(c, false); err != nil {
			return RemoteCursorState{}, err
		}
		return c, nil
	case CursorWireV3:
		if len(data) < CursorWireV3Size {
			return RemoteCursorState{}, fmt.Errorf("%w: v3 cursor length %d < 32", ErrProtocol, len(data))
		}
		c.ImageID = binary.BigEndian.Uint64(data[16:24])
		c.ImageWidth = binary.BigEndian.Uint16(data[24:26])
		c.ImageHeight = binary.BigEndian.Uint16(data[26:28])
		c.ImageHotX = binary.BigEndian.Uint16(data[28:30])
		c.ImageHotY = binary.BigEndian.Uint16(data[30:32])
		if len(data) > CursorWireV3Size {
			c.ImageBGRA = bytes.Clone(data[CursorWireV3Size:])
		}
		if err := ValidateRemoteCursorState(c, true); err != nil {
			return RemoteCursorState{}, err
		}
		if len(c.ImageBGRA) > 0 {
			fp := CursorImageFingerprint(c.ImageWidth, c.ImageHeight, c.ImageHotX, c.ImageHotY, c.ImageBGRA)
			if fp != c.ImageID {
				return RemoteCursorState{}, fmt.Errorf("%w: cursor ImageID mismatch", ErrProtocol)
			}
		}
		return c, nil
	default:
		return RemoteCursorState{}, fmt.Errorf("%w: unsupported cursor wire version %d", ErrProtocol, ver)
	}
}
