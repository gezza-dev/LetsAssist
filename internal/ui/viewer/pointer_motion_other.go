//go:build !darwin || !cgo

package viewer

func trackNativePointerMotion(*RemoteSessionWindow) func() { return nil }
