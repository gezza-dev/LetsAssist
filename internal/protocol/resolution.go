package protocol

import (
	"fmt"
	"strconv"
	"strings"
)

const MaxResolutionWireBytes = 8192

// ResolutionMode describes one available remote display mode.
type ResolutionMode struct {
	Width          uint32
	Height         uint32
	PhysicalWidth  uint32
	PhysicalHeight uint32
}

type ResolutionMessageKind uint8

const (
	ResMsgList ResolutionMessageKind = iota + 1
	ResMsgSet
	ResMsgError
	ResMsgLayout
	ResMsgCatalog
)

// ResolutionMessage represents a parsed MsgScreenResolution (type 31) payload.
type ResolutionMessage struct {
	Kind      ResolutionMessageKind
	Sequence  uint32
	CatalogID uint32
	Selected  uint32 // 1-based mode index for Catalog (0 = none) / Set (>= 1)
	Height    uint32
	TopInset  uint32
	Modes     []ResolutionMode
}

const (
	MaxResolutionModes = 64
	MaxLayoutHeight    = 32768
)

// EncodeResolutionMessage formats pipe-delimited screen resolution messages
// matching LetsAssistDisplayResolutionProtocol.pas.
func EncodeResolutionMessage(m ResolutionMessage) (string, error) {
	if m.Sequence == 0 {
		return "", fmt.Errorf("%w: resolution sequence must be >= 1", ErrProtocol)
	}
	var out string
	switch m.Kind {
	case ResMsgList:
		out = fmt.Sprintf("list|%d", m.Sequence)
	case ResMsgSet:
		if m.CatalogID == 0 {
			return "", fmt.Errorf("%w: resolution catalog id must be >= 1", ErrProtocol)
		}
		if m.Selected == 0 {
			return "", fmt.Errorf("%w: resolution selection must be >= 1", ErrProtocol)
		}
		out = fmt.Sprintf("set|%d|%d|%d", m.Sequence, m.CatalogID, m.Selected)
	case ResMsgError:
		out = fmt.Sprintf("error|%d", m.Sequence)
	case ResMsgLayout:
		if m.Height == 0 || m.Height > MaxLayoutHeight || m.TopInset > m.Height/4 {
			return "", fmt.Errorf("%w: invalid layout geometry h=%d inset=%d", ErrProtocol, m.Height, m.TopInset)
		}
		out = fmt.Sprintf("layout|%d|%d|%d", m.Sequence, m.Height, m.TopInset)
	case ResMsgCatalog:
		if m.CatalogID == 0 {
			return "", fmt.Errorf("%w: catalog id must be >= 1", ErrProtocol)
		}
		if len(m.Modes) > MaxResolutionModes {
			return "", fmt.Errorf("%w: too many catalog modes %d", ErrProtocol, len(m.Modes))
		}
		if int(m.Selected) > len(m.Modes) {
			return "", fmt.Errorf("%w: invalid catalog selected index %d", ErrProtocol, m.Selected)
		}
		var b strings.Builder
		fmt.Fprintf(&b, "catalog|%d|%d|%d", m.Sequence, m.CatalogID, m.Selected)
		for _, mode := range m.Modes {
			if mode.Width == 0 || mode.Height == 0 {
				return "", fmt.Errorf("%w: zero display mode dimension", ErrProtocol)
			}
			pw, ph := mode.PhysicalWidth, mode.PhysicalHeight
			if pw == 0 {
				pw = mode.Width
			}
			if ph == 0 {
				ph = mode.Height
			}
			fmt.Fprintf(&b, "|%d,%d,%d,%d", mode.Width, mode.Height, pw, ph)
		}
		out = b.String()
	default:
		return "", fmt.Errorf("%w: unknown resolution message kind", ErrProtocol)
	}
	if err := ValidateUTF8Text(out, MaxResolutionWireBytes); err != nil {
		return "", err
	}
	return out, nil
}

// DecodeResolutionMessage parses pipe-delimited MsgScreenResolution text.
func DecodeResolutionMessage(text string) (ResolutionMessage, error) {
	if err := ValidateUTF8Text(text, MaxResolutionWireBytes); err != nil {
		return ResolutionMessage{}, err
	}
	parts := strings.Split(text, "|")
	if len(parts) < 2 {
		return ResolutionMessage{}, fmt.Errorf("%w: malformed resolution message", ErrProtocol)
	}
	seq, err := parseUint32Strict(parts[1])
	if err != nil {
		return ResolutionMessage{}, err
	}
	if seq == 0 {
		return ResolutionMessage{}, fmt.Errorf("%w: resolution sequence must be >= 1", ErrProtocol)
	}
	switch parts[0] {
	case "list":
		if len(parts) != 2 {
			return ResolutionMessage{}, fmt.Errorf("%w: invalid list message", ErrProtocol)
		}
		return ResolutionMessage{Kind: ResMsgList, Sequence: seq}, nil
	case "error":
		if len(parts) != 2 {
			return ResolutionMessage{}, fmt.Errorf("%w: invalid error message", ErrProtocol)
		}
		return ResolutionMessage{Kind: ResMsgError, Sequence: seq}, nil
	case "set":
		if len(parts) != 4 {
			return ResolutionMessage{}, fmt.Errorf("%w: invalid set message", ErrProtocol)
		}
		cat, err := parseUint32Strict(parts[2])
		if err != nil {
			return ResolutionMessage{}, err
		}
		if cat == 0 {
			return ResolutionMessage{}, fmt.Errorf("%w: resolution catalog id must be >= 1", ErrProtocol)
		}
		sel, err := parseUint32Strict(parts[3])
		if err != nil {
			return ResolutionMessage{}, err
		}
		if sel == 0 {
			return ResolutionMessage{}, fmt.Errorf("%w: resolution selection must be >= 1", ErrProtocol)
		}
		return ResolutionMessage{
			Kind:      ResMsgSet,
			Sequence:  seq,
			CatalogID: cat,
			Selected:  sel,
		}, nil
	case "layout":
		if len(parts) != 4 {
			return ResolutionMessage{}, fmt.Errorf("%w: invalid layout message", ErrProtocol)
		}
		h, err := parseUint32Strict(parts[2])
		if err != nil {
			return ResolutionMessage{}, err
		}
		inset, err := parseUint32Strict(parts[3])
		if err != nil {
			return ResolutionMessage{}, err
		}
		if h == 0 || h > MaxLayoutHeight || inset > h/4 {
			return ResolutionMessage{}, fmt.Errorf("%w: invalid layout geometry", ErrProtocol)
		}
		return ResolutionMessage{
			Kind:     ResMsgLayout,
			Sequence: seq,
			Height:   h,
			TopInset: inset,
		}, nil
	case "catalog":
		if len(parts) < 4 {
			return ResolutionMessage{}, fmt.Errorf("%w: invalid catalog message", ErrProtocol)
		}
		cat, err := parseUint32Strict(parts[2])
		if err != nil {
			return ResolutionMessage{}, err
		}
		if cat == 0 {
			return ResolutionMessage{}, fmt.Errorf("%w: catalog id must be >= 1", ErrProtocol)
		}
		sel, err := parseUint32Strict(parts[3])
		if err != nil {
			return ResolutionMessage{}, err
		}
		if len(parts)-4 > MaxResolutionModes {
			return ResolutionMessage{}, fmt.Errorf("%w: too many catalog modes", ErrProtocol)
		}
		modes := make([]ResolutionMode, 0, len(parts)-4)
		for _, item := range parts[4:] {
			fields := strings.Split(item, ",")
			if len(fields) != 4 {
				return ResolutionMessage{}, fmt.Errorf("%w: invalid catalog mode entry", ErrProtocol)
			}
			w, err1 := parseUint32Strict(fields[0])
			h, err2 := parseUint32Strict(fields[1])
			pw, err3 := parseUint32Strict(fields[2])
			ph, err4 := parseUint32Strict(fields[3])
			if err1 != nil || err2 != nil || err3 != nil || err4 != nil || w == 0 || h == 0 || pw == 0 || ph == 0 {
				return ResolutionMessage{}, fmt.Errorf("%w: invalid catalog mode dimensions", ErrProtocol)
			}
			modes = append(modes, ResolutionMode{
				Width:          w,
				Height:         h,
				PhysicalWidth:  pw,
				PhysicalHeight: ph,
			})
		}
		if int(sel) > len(modes) {
			return ResolutionMessage{}, fmt.Errorf("%w: catalog selection out of range", ErrProtocol)
		}
		return ResolutionMessage{
			Kind:      ResMsgCatalog,
			Sequence:  seq,
			CatalogID: cat,
			Selected:  sel,
			Modes:     modes,
		}, nil
	default:
		return ResolutionMessage{}, fmt.Errorf("%w: unknown resolution op %q", ErrProtocol, parts[0])
	}
}

func parseUint32Strict(s string) (uint32, error) {
	if s == "" {
		return 0, fmt.Errorf("%w: empty integer", ErrProtocol)
	}
	for i := 0; i < len(s); i++ {
		if s[i] < '0' || s[i] > '9' {
			return 0, fmt.Errorf("%w: invalid digit in %q", ErrProtocol, s)
		}
	}
	v, err := strconv.ParseUint(s, 10, 32)
	if err != nil {
		return 0, fmt.Errorf("%w: %v", ErrProtocol, err)
	}
	return uint32(v), nil
}
