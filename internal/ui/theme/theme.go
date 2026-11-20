package theme

import (
	"image/color"
	"strings"
	"sync"

	"fyne.io/fyne/v2"
	fynetheme "fyne.io/fyne/v2/theme"
)

// Mode represents the user-selected appearance preference.
type Mode string

const (
	ModeDark   Mode = "dark"
	ModeLight  Mode = "light"
	ModeSystem Mode = "system"
)

func ParseMode(s string) Mode {
	switch strings.ToLower(strings.TrimSpace(s)) {
	case "light", "0":
		return ModeLight
	case "system", "auto", "2":
		return ModeSystem
	default:
		return ModeDark
	}
}

// Palette exposes semantic LetsAssist colors converted accurately from Lazarus $00BBGGRR
// constants in LetsAssistTheme.pas, GuiButtonPalette.pas, MainFormRendering.inc, and GuiStatusLed.pas.
type Palette struct {
	Window         color.NRGBA
	Surface        color.NRGBA
	Section        color.NRGBA
	Chrome         color.NRGBA
	ChromeText     color.NRGBA
	Text           color.NRGBA
	Muted          color.NRGBA
	Link           color.NRGBA
	Field          color.NRGBA
	FieldBorder    color.NRGBA
	Divider        color.NRGBA
	Prominent      color.NRGBA
	Accent         color.NRGBA
	ButtonNormal   color.NRGBA
	ButtonHover    color.NRGBA
	ButtonPressed  color.NRGBA
	ButtonDisabled color.NRGBA
	CircleBtnBg    color.NRGBA
	CircleBtnHover color.NRGBA
	ControlBg      color.NRGBA
	ControlBorder  color.NRGBA
	WarnBg         color.NRGBA
	WarnFg         color.NRGBA
	LEDGreen       color.NRGBA
	LEDAmber       color.NRGBA
	LEDRed         color.NRGBA
	LEDGray        color.NRGBA
}

var (
	SessionOverlayBackground = color.NRGBA{R: 32, G: 32, B: 32, A: 195}
	SessionOverlayText       = color.NRGBA{R: 230, G: 230, B: 230, A: 240}

	DarkPalette = Palette{
		Window:         color.NRGBA{R: 0x18, G: 0x1B, B: 0x1F, A: 0xFF}, // $1F1B18
		Surface:        color.NRGBA{R: 0x22, G: 0x25, B: 0x2A, A: 0xFF}, // $2A2522
		Section:        color.NRGBA{R: 0x29, G: 0x2D, B: 0x33, A: 0xFF}, // $332D29
		Chrome:         color.NRGBA{R: 0x12, G: 0x14, B: 0x17, A: 0xFF}, // $171412
		ChromeText:     color.NRGBA{R: 0xD4, G: 0xD8, B: 0xDC, A: 0xFF}, // $DCD8D4
		Text:           color.NRGBA{R: 0xD4, G: 0xD8, B: 0xDC, A: 0xFF}, // $DCD8D4
		Muted:          color.NRGBA{R: 0x94, G: 0x9A, B: 0xA0, A: 0xFF}, // $A09A94
		Link:           color.NRGBA{R: 0x68, G: 0xA8, B: 0xE0, A: 0xFF}, // $E0A868
		Field:          color.NRGBA{R: 0x29, G: 0x2D, B: 0x33, A: 0xFF}, // $332D29
		FieldBorder:    color.NRGBA{R: 0x4A, G: 0x4C, B: 0x51, A: 0xFF}, // $514C4A
		Divider:        color.NRGBA{R: 0x52, G: 0x56, B: 0x5C, A: 0xFF},
		Prominent:      color.NRGBA{R: 0xE8, G: 0xEC, B: 0xF0, A: 0xFF}, // $F0ECE8
		Accent:         color.NRGBA{R: 0x1F, G: 0x73, B: 0xBD, A: 0xFF}, // $BD731F
		ButtonNormal:   color.NRGBA{R: 0x1F, G: 0x73, B: 0xBD, A: 0xFF}, // $BD731F
		ButtonHover:    color.NRGBA{R: 0x32, G: 0x8A, B: 0xD2, A: 0xFF}, // $D28A32
		ButtonPressed:  color.NRGBA{R: 0x14, G: 0x59, B: 0x99, A: 0xFF}, // $995914
		ButtonDisabled: color.NRGBA{R: 0x4E, G: 0x67, B: 0x7E, A: 0xFF},
		CircleBtnBg:    color.NRGBA{R: 0x29, G: 0x2D, B: 0x33, A: 0xFF}, // $332D29
		CircleBtnHover: color.NRGBA{R: 0x3E, G: 0x42, B: 0x48, A: 0xFF}, // $48423E
		ControlBg:      color.NRGBA{R: 0x4E, G: 0x52, B: 0x5A, A: 0xFF},
		ControlBorder:  color.NRGBA{R: 0x5E, G: 0x63, B: 0x6B, A: 0xFF},
		WarnBg:         color.NRGBA{R: 0xFF, G: 0xF7, B: 0xCD, A: 0xFF}, // 13498367
		WarnFg:         color.NRGBA{R: 0x1E, G: 0x1E, B: 0x1E, A: 0xFF}, // 1973790
		LEDGreen:       color.NRGBA{R: 0x48, G: 0xBD, B: 0x63, A: 0xFF}, // $63BD48
		LEDAmber:       color.NRGBA{R: 0xE6, G: 0xA2, B: 0x3C, A: 0xFF},
		LEDRed:         color.NRGBA{R: 0xD9, G: 0x57, B: 0x47, A: 0xFF}, // $4757D9
		LEDGray:        color.NRGBA{R: 0x6E, G: 0x73, B: 0x78, A: 0xFF},
	}

	LightPalette = Palette{
		Window:         color.NRGBA{R: 0xD8, G: 0xD8, B: 0xD8, A: 0xFF},
		Surface:        color.NRGBA{R: 0xDE, G: 0xDE, B: 0xDE, A: 0xFF},
		Section:        color.NRGBA{R: 0xEE, G: 0xEE, B: 0xEE, A: 0xFF},
		Chrome:         color.NRGBA{R: 0x48, G: 0x48, B: 0x48, A: 0xFF},
		ChromeText:     color.NRGBA{R: 0xD4, G: 0xD8, B: 0xDC, A: 0xFF},
		Text:           color.NRGBA{R: 0x26, G: 0x26, B: 0x26, A: 0xFF},
		Muted:          color.NRGBA{R: 0x59, G: 0x59, B: 0x59, A: 0xFF},
		Link:           color.NRGBA{R: 0x00, G: 0x51, B: 0x8D, A: 0xFF}, // $8D5100
		Field:          color.NRGBA{R: 0xF6, G: 0xF6, B: 0xF6, A: 0xFF},
		FieldBorder:    color.NRGBA{R: 0x8A, G: 0x8E, B: 0x94, A: 0xFF},
		Divider:        color.NRGBA{R: 0xB4, G: 0xB4, B: 0xB4, A: 0xFF},
		Prominent:      color.NRGBA{R: 0x15, G: 0x15, B: 0x15, A: 0xFF},
		Accent:         color.NRGBA{R: 0x1F, G: 0x73, B: 0xBD, A: 0xFF},
		ButtonNormal:   color.NRGBA{R: 0x1F, G: 0x73, B: 0xBD, A: 0xFF},
		ButtonHover:    color.NRGBA{R: 0x32, G: 0x8A, B: 0xD2, A: 0xFF},
		ButtonPressed:  color.NRGBA{R: 0x14, G: 0x59, B: 0x99, A: 0xFF},
		ButtonDisabled: color.NRGBA{R: 0x78, G: 0x8F, B: 0xA3, A: 0xFF},
		CircleBtnBg:    color.NRGBA{R: 0x29, G: 0x2D, B: 0x33, A: 0xFF},
		CircleBtnHover: color.NRGBA{R: 0x3E, G: 0x42, B: 0x48, A: 0xFF},
		ControlBg:      color.NRGBA{R: 0xE6, G: 0xE6, B: 0xE6, A: 0xFF},
		ControlBorder:  color.NRGBA{R: 0x98, G: 0x9C, B: 0xA2, A: 0xFF},
		WarnBg:         color.NRGBA{R: 0xFF, G: 0xF7, B: 0xCD, A: 0xFF},
		WarnFg:         color.NRGBA{R: 0x1E, G: 0x1E, B: 0x1E, A: 0xFF},
		LEDGreen:       color.NRGBA{R: 0x48, G: 0xBD, B: 0x63, A: 0xFF},
		LEDAmber:       color.NRGBA{R: 0xD4, G: 0x88, B: 0x06, A: 0xFF},
		LEDRed:         color.NRGBA{R: 0xD9, G: 0x57, B: 0x47, A: 0xFF},
		LEDGray:        color.NRGBA{R: 0x8C, G: 0x8C, B: 0x8C, A: 0xFF},
	}
)

var (
	currentMu    sync.RWMutex
	currentTheme *Theme
)

// Current returns the active application Theme instance, or a default dark Theme if not yet initialized.
func Current() *Theme {
	currentMu.RLock()
	t := currentTheme
	currentMu.RUnlock()
	if t != nil {
		return t
	}
	return &Theme{mode: ModeDark}
}

// CurrentPalette returns the active Palette for the current application Theme.
func CurrentPalette() Palette {
	return Current().ActivePalette()
}

// Theme implements fyne.Theme using LetsAssist's dark/light slate palette.
type Theme struct {
	mu   sync.RWMutex
	mode Mode
}

func New(mode Mode) *Theme {
	t := &Theme{mode: mode}
	currentMu.Lock()
	currentTheme = t
	currentMu.Unlock()
	return t
}

func (t *Theme) SetMode(m Mode) {
	t.mu.Lock()
	t.mode = m
	t.mu.Unlock()
}

func (t *Theme) Mode() Mode {
	t.mu.RLock()
	defer t.mu.RUnlock()
	return t.mode
}

func (t *Theme) effectiveVariant(systemVariant fyne.ThemeVariant) fyne.ThemeVariant {
	t.mu.RLock()
	m := t.mode
	t.mu.RUnlock()
	switch m {
	case ModeLight:
		return fynetheme.VariantLight
	case ModeSystem:
		return systemVariant
	default:
		return fynetheme.VariantDark
	}
}

func (t *Theme) IsLight() bool {
	var sysVar fyne.ThemeVariant = fynetheme.VariantDark
	if app := fyne.CurrentApp(); app != nil && app.Settings() != nil {
		sysVar = app.Settings().ThemeVariant()
	}
	return t.effectiveVariant(sysVar) == fynetheme.VariantLight
}

func (t *Theme) ActivePalette() Palette {
	if t.IsLight() {
		return LightPalette
	}
	return DarkPalette
}

func (t *Theme) Color(name fyne.ThemeColorName, variant fyne.ThemeVariant) color.Color {
	eff := t.effectiveVariant(variant)
	pal := DarkPalette
	if eff == fynetheme.VariantLight {
		pal = LightPalette
	}

	switch name {
	case fynetheme.ColorNameBackground:
		return pal.Surface
	case fynetheme.ColorNameOverlayBackground, fynetheme.ColorNameMenuBackground:
		return pal.Section
	case fynetheme.ColorNameHeaderBackground:
		return pal.Chrome
	case fynetheme.ColorNameInputBackground:
		return pal.Field
	case fynetheme.ColorNameInputBorder:
		return pal.FieldBorder
	case fynetheme.ColorNameSeparator:
		return pal.Divider
	case fynetheme.ColorNameForeground:
		return pal.Text
	case fynetheme.ColorNamePlaceHolder, fynetheme.ColorNameDisabled:
		return pal.Muted
	case fynetheme.ColorNamePrimary, fynetheme.ColorNameFocus:
		return pal.Accent
	case fynetheme.ColorNameSelection:
		return color.NRGBA{R: 0x1F, G: 0x73, B: 0xBD, A: 0x55}
	case fynetheme.ColorNameHover:
		if eff == fynetheme.VariantLight {
			return color.NRGBA{R: 0x00, G: 0x00, B: 0x00, A: 0x10}
		}
		return color.NRGBA{R: 0xFF, G: 0xFF, B: 0xFF, A: 0x0E}
	case fynetheme.ColorNameHyperlink:
		return pal.Link
	case fynetheme.ColorNameButton:
		return pal.ControlBg
	case fynetheme.ColorNameDisabledButton:
		if eff == fynetheme.VariantLight {
			return color.NRGBA{R: 0xE2, G: 0xE2, B: 0xE2, A: 0xFF}
		}
		return color.NRGBA{R: 0x3A, G: 0x3E, B: 0x45, A: 0xFF}
	case fynetheme.ColorNameShadow:
		return color.Transparent
	case fynetheme.ColorNameScrollBar:
		if eff == fynetheme.VariantLight {
			return color.NRGBA{R: 0x80, G: 0x80, B: 0x80, A: 0x99}
		}
		return color.NRGBA{R: 0x7A, G: 0x80, B: 0x88, A: 0x99}
	default:
		return fynetheme.DefaultTheme().Color(name, eff)
	}
}

func (t *Theme) Font(style fyne.TextStyle) fyne.Resource {
	return fynetheme.DefaultTheme().Font(style)
}

func (t *Theme) Icon(name fyne.ThemeIconName) fyne.Resource {
	return fynetheme.DefaultTheme().Icon(name)
}

func (t *Theme) Size(name fyne.ThemeSizeName) float32 {
	switch name {
	case fynetheme.SizeNameText:
		return 13.5
	case fynetheme.SizeNameInputRadius:
		return 4
	case fynetheme.SizeNameSelectionRadius:
		return 4
	case fynetheme.SizeNameInputBorder:
		return 1
	case fynetheme.SizeNamePadding:
		return 5
	case fynetheme.SizeNameInnerPadding:
		return 6
	default:
		return fynetheme.DefaultTheme().Size(name)
	}
}
