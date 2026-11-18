//go:build linux

package linux

import (
	"encoding/json"
	"testing"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

func TestDesktopOutputMatchesSharedLogicalGeometry(t *testing.T) {
	var display desktopOutput
	if err := json.Unmarshal([]byte(`{
		"id":1,"name":"eDP-1","connected":true,"enabled":true,"currentModeId":"1",
		"pos":{"x":-1536,"y":0},"rotation":2,"scale":1.25,
		"modes":[
			{"id":"1","refreshRate":60,"size":{"width":1920,"height":1200}},
			{"id":"2","refreshRate":30,"size":{"width":1920,"height":1080}},
			{"id":"3","refreshRate":60,"size":{"width":1920,"height":1080}},
			{"id":"4","refreshRate":59.96,"size":{"width":1920,"height":1080}}
		]}`), &display); err != nil {
		t.Fatal(err)
	}

	region := screenRegion{-1536, 0, 960, 1536}
	match, err := findDesktopOutput([]desktopOutput{display}, region)
	if err != nil || match.Name != "eDP-1" {
		t.Fatalf("matched %q, error %v", match.Name, err)
	}
	modes, ids := match.catalog()
	want := protocol.ResolutionMode{Width: 864, Height: 1536, PhysicalWidth: 1080, PhysicalHeight: 1920}
	if len(ids) != 2 || ids[0] != "1" || ids[1] != "3" || modes[1] != want {
		t.Fatalf("got mode IDs %v and resolutions %+v", ids, modes)
	}

	mirror := display
	mirror.Name = "DP-1"
	if _, err := findDesktopOutput([]desktopOutput{display, mirror}, region); err == nil {
		t.Fatal("accepted multiple outputs for the same portal monitor region")
	}
}
