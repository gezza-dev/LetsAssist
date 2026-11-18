//go:build !x11 || wayland

package linux

import (
	"unsafe"

	"github.com/go-gl/glfw/v3.4/glfw"
)

func waylandDisplay() unsafe.Pointer { return unsafe.Pointer(glfw.GetWaylandDisplay()) }
