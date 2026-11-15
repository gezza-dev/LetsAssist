//go:build !darwin && !linux && !freebsd && !openbsd && !windows

package main

import "time"

func processCPUTime() time.Duration { return 0 }
