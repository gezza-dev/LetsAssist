//go:build !darwin && !windows

package main

func preferH264ForLocalPlatform() bool {
	return false
}
