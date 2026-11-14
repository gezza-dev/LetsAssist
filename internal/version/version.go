// Package version defines LetsAssist's wire and application version constants,
// maintaining 100% protocol compatibility with LetsAssist 1.0.0.
package version

import "fmt"

const (
	Major = 1
	Minor = 0
	Patch = 0

	Version = "1.0.0"
	ALPN    = "letsassist-1.0.0"
)

// Tuple returns the [major, minor, patch] bytes used in protocol frames and OPAQUE transcripts.
func Tuple() [3]byte {
	return [3]byte{Major, Minor, Patch}
}

// FormatTuple formats a 3-byte version tuple as "X.Y.Z".
func FormatTuple(v [3]byte) string {
	return fmt.Sprintf("%d.%d.%d", v[0], v[1], v[2])
}
