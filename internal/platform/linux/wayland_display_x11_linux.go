//go:build x11 && !wayland

package linux

import "unsafe"

func waylandDisplay() unsafe.Pointer { return nil }
