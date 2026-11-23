//go:build windows

package main

import (
	"syscall"
	"unsafe"
)

type rtlOSVersionInfoW struct {
	OSVersionInfoSize uint32
	MajorVersion      uint32
	MinorVersion      uint32
	BuildNumber       uint32
	PlatformID        uint32
	CSDVersion        [128]uint16
}

// preferH264ForLocalPlatform prefers H.264 by default on Windows releases
// older than Windows 11 (build < 22000).
func preferH264ForLocalPlatform() bool {
	ntdll := syscall.NewLazyDLL("ntdll.dll")
	rtlGetVersion := ntdll.NewProc("RtlGetVersion")
	if err := rtlGetVersion.Find(); err != nil {
		return false
	}
	var info rtlOSVersionInfoW
	info.OSVersionInfoSize = uint32(unsafe.Sizeof(info))
	r1, _, _ := rtlGetVersion.Call(uintptr(unsafe.Pointer(&info)))
	if r1 != 0 {
		return false
	}
	return preferH264OnWindowsVersion(info.MajorVersion, info.BuildNumber)
}
