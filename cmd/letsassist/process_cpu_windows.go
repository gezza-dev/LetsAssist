package main

import (
	"time"

	"golang.org/x/sys/windows"
)

func processCPUTime() time.Duration {
	var creation, exit, kernel, user windows.Filetime
	if windows.GetProcessTimes(windows.CurrentProcess(), &creation, &exit, &kernel, &user) != nil {
		return 0
	}
	ticks := func(t windows.Filetime) uint64 {
		return uint64(t.HighDateTime)<<32 | uint64(t.LowDateTime)
	}
	return time.Duration(ticks(kernel)+ticks(user)) * 100
}
