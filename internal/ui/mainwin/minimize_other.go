//go:build (!darwin && !windows && !linux) || (darwin && !cgo) || (linux && (!cgo || ci || test_web_driver))

package mainwin

func (*MainWindow) minimizeIncomingWindow() {}

func (*MainWindow) restoreIncomingWindow() {}
