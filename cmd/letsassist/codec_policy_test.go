package main

import (
	"runtime"
	"testing"
)

func TestPreferH264OnWindowsVersion(t *testing.T) {
	tests := []struct {
		name  string
		major uint32
		build uint32
		want  bool
	}{
		{name: "Windows 7", major: 6, build: 7601, want: true},
		{name: "Windows 8.1", major: 6, build: 9600, want: true},
		{name: "Windows 10 22H2", major: 10, build: 19045, want: true},
		{name: "Windows 10 pre-Win11 boundary", major: 10, build: 21999, want: true},
		{name: "Windows 11 RTM", major: 10, build: 22000, want: false},
		{name: "Windows 11 24H2", major: 10, build: 26100, want: false},
		{name: "Future Windows major", major: 11, build: 1000, want: false},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			if got := preferH264OnWindowsVersion(tc.major, tc.build); got != tc.want {
				t.Fatalf("preferH264OnWindowsVersion(%d, %d) = %v, want %v", tc.major, tc.build, got, tc.want)
			}
		})
	}
}

func TestPreferH264ForLocalPlatformDarwin(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("darwin-only check")
	}
	want := runtime.GOARCH == "amd64"
	if got := preferH264ForLocalPlatform(); got != want {
		t.Fatalf("preferH264ForLocalPlatform() = %v, want %v on darwin/%s", got, want, runtime.GOARCH)
	}
}
