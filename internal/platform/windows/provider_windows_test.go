package windows

import (
	"slices"
	"testing"
	"unsafe"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

func TestWin32Layouts(t *testing.T) {
	if got := unsafe.Sizeof(devModeW{}); got != 220 {
		t.Fatalf("DEVMODEW is %d bytes, want 220", got)
	}
	if mouse, key := unsafe.Sizeof(mouseInputPacket{}), unsafe.Sizeof(keyInputPacket{}); mouse != 40 || key != 40 {
		t.Fatalf("INPUT sizes mouse=%d keyboard=%d, want 40 each", mouse, key)
	}
}

func TestMapPointerToCapturedMonitor(t *testing.T) {
	left := displayRegion{x: -1920, y: -120, w: 1920, h: 1080}
	desktop := displayRegion{x: -1920, y: -120, w: 3840, h: 1320}
	if x, y := mapPointer(left, desktop, 0, 0); x != 0 || y != 0 {
		t.Fatalf("left monitor origin = %d,%d", x, y)
	}
	if x, y := mapPointer(left, desktop, 65535, 65535); x != 32758 || y != 53610 {
		t.Fatalf("left monitor corner = %d,%d", x, y)
	}
	right := displayRegion{x: 0, y: 0, w: 1920, h: 1200}
	if x, y := mapPointer(right, desktop, 65535, 65535); x != 65535 || y != 65535 {
		t.Fatalf("right monitor corner = %d,%d", x, y)
	}
}

func TestInputDisableReleasesHeldKeysAndButtons(t *testing.T) {
	display := &winDisplayModes{}
	display.target.Store(&selectedDisplay{})
	var keys []bool
	var buttons []uint32
	injector := winInputInjector{
		display:   display,
		sendMouse: func(mouse mouseInput) error { buttons = append(buttons, mouse.dwFlags); return nil },
		sendKey:   func(_ uint16, release bool) error { keys = append(keys, release); return nil },
	}
	injector.SetEnabled(true)
	if err := injector.Inject(protocol.RemoteInputEvent{Kind: protocol.InputKindMouseButton, Button: protocol.MouseButtonLeft, Action: protocol.InputActionPress}); err != nil {
		t.Fatal(err)
	}
	key := protocol.RemoteInputEvent{Kind: protocol.InputKindKey, HIDUsagePage: 7, HIDUsageID: 0xE0, Action: protocol.InputActionPress}
	if err := injector.Inject(key); err != nil {
		t.Fatal(err)
	}
	injector.SetEnabled(false)
	injector.SetEnabled(false)
	if err := injector.Inject(key); err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(keys, []bool{false, true}) || !slices.Equal(buttons, []uint32{mouseEventLeftDown, mouseEventLeftUp}) {
		t.Fatalf("injected events keys=%v mouse=%v", keys, buttons)
	}
}
