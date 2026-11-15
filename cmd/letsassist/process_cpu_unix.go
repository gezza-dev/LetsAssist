//go:build darwin || linux || freebsd || openbsd

package main

import (
	"time"

	"golang.org/x/sys/unix"
)

func processCPUTime() time.Duration {
	var usage unix.Rusage
	if unix.Getrusage(unix.RUSAGE_SELF, &usage) != nil {
		return 0
	}
	return time.Duration(usage.Utime.Nano() + usage.Stime.Nano())
}
