package main

const windows11FirstBuild uint32 = 22000

// preferH264OnWindowsVersion returns true for Windows releases older than
// Windows 11 (Windows 10 build < 22000 or major version < 10), matching the
// session codec compatibility policy.
func preferH264OnWindowsVersion(major, build uint32) bool {
	return major < 10 || (major == 10 && build < windows11FirstBuild)
}
