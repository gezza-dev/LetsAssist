package media

import "testing"

func TestRememberedMonitorSurvivesReorderingAndFallsBack(t *testing.T) {
	displays := []MonitorInfo{{Index: 2, X: -1920, Width: 1920, Height: 1080}, {Index: 3, Width: 2560, Height: 1440, Primary: true}}
	if got := RememberedMonitor(displays, "display 1920x1080 at -1920,0"); got != 2 {
		t.Fatalf("remembered index %d", got)
	}
	if got := RememberedMonitor(displays, "display 800x600 at -800,0"); got != 3 {
		t.Fatalf("fallback index %d", got)
	}
}
