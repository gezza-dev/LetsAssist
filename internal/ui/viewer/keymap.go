package viewer

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver/desktop"
)

const HIDUsagePageKeyboard uint16 = 0x0007

var fyneKeyToHIDUsage = map[fyne.KeyName]uint16{
	fyne.KeyA: 0x04, fyne.KeyB: 0x05, fyne.KeyC: 0x06, fyne.KeyD: 0x07,
	fyne.KeyE: 0x08, fyne.KeyF: 0x09, fyne.KeyG: 0x0A, fyne.KeyH: 0x0B,
	fyne.KeyI: 0x0C, fyne.KeyJ: 0x0D, fyne.KeyK: 0x0E, fyne.KeyL: 0x0F,
	fyne.KeyM: 0x10, fyne.KeyN: 0x11, fyne.KeyO: 0x12, fyne.KeyP: 0x13,
	fyne.KeyQ: 0x14, fyne.KeyR: 0x15, fyne.KeyS: 0x16, fyne.KeyT: 0x17,
	fyne.KeyU: 0x18, fyne.KeyV: 0x19, fyne.KeyW: 0x1A, fyne.KeyX: 0x1B,
	fyne.KeyY: 0x1C, fyne.KeyZ: 0x1D,

	fyne.Key1: 0x1E, fyne.Key2: 0x1F, fyne.Key3: 0x20, fyne.Key4: 0x21,
	fyne.Key5: 0x22, fyne.Key6: 0x23, fyne.Key7: 0x24, fyne.Key8: 0x25,
	fyne.Key9: 0x26, fyne.Key0: 0x27,

	fyne.KeyReturn:       0x28,
	fyne.KeyEnter:        0x58,
	fyne.KeyEscape:       0x29,
	fyne.KeyBackspace:    0x2A,
	fyne.KeyTab:          0x2B,
	fyne.KeySpace:        0x2C,
	fyne.KeyMinus:        0x2D,
	fyne.KeyEqual:        0x2E,
	fyne.KeyPlus:         0x2E,
	fyne.KeyAsterisk:     0x55,
	fyne.KeyLeftBracket:  0x2F,
	fyne.KeyRightBracket: 0x30,
	fyne.KeyBackslash:    0x31,
	fyne.KeySemicolon:    0x33,
	fyne.KeyApostrophe:   0x34,
	fyne.KeyBackTick:     0x35,
	fyne.KeyComma:        0x36,
	fyne.KeyPeriod:       0x37,
	fyne.KeySlash:        0x38,
	desktop.KeyCapsLock:  0x39,

	fyne.KeyF1: 0x3A, fyne.KeyF2: 0x3B, fyne.KeyF3: 0x3C, fyne.KeyF4: 0x3D,
	fyne.KeyF5: 0x3E, fyne.KeyF6: 0x3F, fyne.KeyF7: 0x40, fyne.KeyF8: 0x41,
	fyne.KeyF9: 0x42, fyne.KeyF10: 0x43, fyne.KeyF11: 0x44, fyne.KeyF12: 0x45,

	desktop.KeyPrintScreen:     0x46,
	fyne.KeyName("ScrollLock"): 0x47,
	fyne.KeyName("Pause"):      0x48,
	fyne.KeyInsert:             0x49,
	fyne.KeyHome:               0x4A,
	fyne.KeyPageUp:             0x4B,
	fyne.KeyDelete:             0x4C,
	fyne.KeyEnd:                0x4D,
	fyne.KeyPageDown:           0x4E,
	fyne.KeyRight:              0x4F,
	fyne.KeyLeft:               0x50,
	fyne.KeyDown:               0x51,
	fyne.KeyUp:                 0x52,
	desktop.KeyMenu:            0x65,

	desktop.KeyControlLeft:  0xE0,
	desktop.KeyShiftLeft:    0xE1,
	desktop.KeyAltLeft:      0xE2,
	desktop.KeySuperLeft:    0xE3,
	desktop.KeyControlRight: 0xE4,
	desktop.KeyShiftRight:   0xE5,
	desktop.KeyAltRight:     0xE6,
	desktop.KeySuperRight:   0xE7,
}

// LookupHIDUsage maps a Fyne KeyName to USB HID Usage Page 0x0007 usage ID.
func LookupHIDUsage(name fyne.KeyName) (uint16, bool) {
	u, ok := fyneKeyToHIDUsage[name]
	return u, ok
}

func isModifierUsage(usage uint16) bool {
	return usage >= 0xE0 && usage <= 0xE7
}

// The bits correspond to HID usages 0xE0 through 0xE7, in order.
type keyModifiers uint8

const (
	leftControl keyModifiers = 1 << iota
	leftShift
	leftAlt
	leftSuper
	rightControl
	rightShift
	rightAlt
	rightSuper
)

func (mods keyModifiers) allowsText(goos string, altGr bool) bool {
	if mods&(leftControl|rightControl|leftSuper|rightSuper) != 0 {
		return false
	}
	// Both Option keys compose text on macOS. Elsewhere Left Alt is a
	// shortcut modifier, and Right Alt composes text when used as AltGr.
	return goos == "darwin" || mods&leftAlt == 0 && (mods&rightAlt == 0 || altGr)
}

func canComposeText(usage uint16) bool {
	// Unmapped keys include national punctuation and dead keys. The text
	// callback supplies what they compose.
	return usage == 0 || usage >= 0x04 && usage <= 0x27 ||
		usage >= 0x2C && usage <= 0x38
}
