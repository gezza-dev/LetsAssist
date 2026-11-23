//go:build darwin

package main

import "runtime"

// preferH264ForLocalPlatform prefers H.264 by default on Intel Macs while
// keeping HEVC selectable when both peers support it.
func preferH264ForLocalPlatform() bool {
	return runtime.GOARCH == "amd64"
}
