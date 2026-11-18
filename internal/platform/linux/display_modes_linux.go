//go:build linux

package linux

import (
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"strings"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

type desktopDisplayMode struct {
	ID          string
	RefreshRate float64
	Size        struct{ Width, Height int }
}

type desktopOutput struct {
	ID            int
	Name          string
	Connected     bool
	Enabled       bool
	CurrentModeID string
	Modes         []desktopDisplayMode
	Pos           struct{ X, Y int }
	Rotation      int
	Scale         float64
}

func queryDesktopOutputs() ([]desktopOutput, error) {
	var out []byte
	var err error
	switch {
	case desktopNamed("KDE"):
		out, err = desktopCommand("kscreen-doctor", "-j")
	case desktopNamed("GNOME") && desktopHelper("letsassist-gnome.py") != "":
		out, err = desktopCommand("/usr/bin/python3", "-I", desktopHelper("letsassist-gnome.py"), "display-read")
	default:
		return nil, errors.New("native Wayland display mode switching is unavailable")
	}
	if err != nil {
		return nil, err
	}
	var state struct{ Outputs []desktopOutput }
	err = json.Unmarshal(out, &state)
	return state.Outputs, err
}

func displayIdentifier(id string) bool {
	return len(id) > 0 && len(id) <= 128 && strings.IndexFunc(id, func(r rune) bool {
		return !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '-' || r == '_')
	}) == -1
}

func (o desktopOutput) mode(id string) (protocol.ResolutionMode, bool) {
	if !displayIdentifier(id) || !(o.Scale >= 0.25 && o.Scale <= 8) {
		return protocol.ResolutionMode{}, false
	}
	for _, native := range o.Modes {
		if native.ID != id {
			continue
		}
		w, h := native.Size.Width, native.Size.Height
		switch o.Rotation {
		case 2, 8:
			w, h = h, w
		case 1, 4:
		default:
			return protocol.ResolutionMode{}, false
		}
		if w <= 0 || h <= 0 || w > 8192 || h > 8192 || w*h > 33554432 {
			return protocol.ResolutionMode{}, false
		}
		lw, lh := int(math.Round(float64(w)/o.Scale)), int(math.Round(float64(h)/o.Scale))
		if lw == 0 || lh == 0 {
			return protocol.ResolutionMode{}, false
		}
		return protocol.ResolutionMode{
			Width: uint32(lw), Height: uint32(lh), PhysicalWidth: uint32(w), PhysicalHeight: uint32(h),
		}, true
	}
	return protocol.ResolutionMode{}, false
}

func (o desktopOutput) region(mode protocol.ResolutionMode) screenRegion {
	return screenRegion{o.Pos.X, o.Pos.Y, int(mode.Width), int(mode.Height)}
}

func findDesktopOutput(outputs []desktopOutput, region screenRegion) (desktopOutput, error) {
	var match desktopOutput
	for _, output := range outputs {
		if !output.Connected || !output.Enabled || !displayIdentifier(output.Name) {
			continue
		}
		if current, ok := output.mode(output.CurrentModeID); ok && output.region(current) == region {
			if match.Name != "" {
				return desktopOutput{}, errors.New("the selected portal monitor matches multiple desktop outputs")
			}
			match = output
		}
	}
	if match.Name == "" {
		return desktopOutput{}, errors.New("the selected portal monitor could not be matched to a desktop output")
	}
	return match, nil
}

func currentDesktopOutput(expected desktopOutput) (desktopOutput, error) {
	outputs, err := queryDesktopOutputs()
	if err != nil {
		return desktopOutput{}, err
	}
	for _, output := range outputs {
		if output.ID == expected.ID && output.Name == expected.Name && output.Connected && output.Enabled {
			return output, nil
		}
	}
	return desktopOutput{}, errors.New("the selected desktop output is no longer active")
}

func (o desktopOutput) catalog() ([]protocol.ResolutionMode, []string) {
	modes := make([]protocol.ResolutionMode, 0, protocol.MaxResolutionModes)
	var ids []string
	seen := make(map[protocol.ResolutionMode]bool)
	// Prefer the exact current mode. For other resolutions prefer its refresh rate.
	var refresh float64
	for _, candidate := range o.Modes {
		if candidate.ID == o.CurrentModeID {
			refresh = candidate.RefreshRate
		}
	}
	add := func(id string) {
		if mode, ok := o.mode(id); ok && !seen[mode] && len(modes) < protocol.MaxResolutionModes {
			seen[mode] = true
			modes, ids = append(modes, mode), append(ids, id)
		}
	}
	add(o.CurrentModeID)
	if len(modes) == 0 {
		return nil, nil
	}
	for _, native := range o.Modes {
		if math.Abs(native.RefreshRate-refresh) < 1 {
			add(native.ID)
		}
	}
	for _, native := range o.Modes {
		add(native.ID)
	}
	return modes, ids
}

func setDesktopMode(output desktopOutput, id string) (desktopOutput, error) {
	if _, ok := output.mode(id); !ok {
		return desktopOutput{}, errors.New("the selected mode is no longer available")
	}
	var err error
	if desktopNamed("KDE") {
		_, err = desktopCommand("kscreen-doctor", "output."+output.Name+".mode."+id)
	} else {
		_, err = desktopCommand("/usr/bin/python3", "-I", desktopHelper("letsassist-gnome.py"), "display-set", output.Name, id)
	}
	if err != nil {
		return desktopOutput{}, err
	}
	deadline := time.Now().Add(2 * time.Second)
	for {
		actual, err := currentDesktopOutput(output)
		if err != nil {
			return desktopOutput{}, err
		}
		if actual.CurrentModeID == id {
			return actual, nil
		}
		if time.Now().After(deadline) {
			return actual, fmt.Errorf("desktop did not confirm display mode %s", id)
		}
		time.Sleep(40 * time.Millisecond)
	}
}
