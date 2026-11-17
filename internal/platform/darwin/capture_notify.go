//go:build darwin && cgo

package darwin

/*
#include "darwin_bridge.h"

int la_go_capture_notify(void *capture, uintptr_t handle);
*/
import "C"

import (
	"runtime/cgo"
	"unsafe"
)

func (c *darwinCapturer) startCaptureNotification(handle unsafe.Pointer) error {
	c.notifyHandle = cgo.NewHandle(c.frameReady)
	if C.la_go_capture_notify(handle, C.uintptr_t(c.notifyHandle)) != 0 {
		c.notifyHandle.Delete()
		c.notifyHandle = 0
		return errCaptureNotification
	}
	return nil
}

//export letsAssistCaptureFrameReady
func letsAssistCaptureFrameReady(handle C.uintptr_t) {
	ready := cgo.Handle(handle).Value().(chan struct{})
	select {
	case ready <- struct{}{}:
	default:
	}
}

//export letsAssistEncoderOutputReady
func letsAssistEncoderOutputReady(handle C.uintptr_t) {
	cgo.Handle(handle).Value().(func())()
}
