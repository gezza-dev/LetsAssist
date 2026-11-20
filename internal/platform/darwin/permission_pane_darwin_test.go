package darwin

import (
	"sync/atomic"
	"testing"
)

func TestPermissionRegistrationDoesNotOvertakeSystemDialog(t *testing.T) {
	var requested atomic.Bool
	var requests, opens int
	request := func() { requests++ }
	open := func() { opens++ }

	openPermissionPane(false, &requested, request, open)
	if requests != 1 || opens != 0 {
		t.Fatalf("first missing permission: requests=%d, opens=%d", requests, opens)
	}
	openPermissionPane(false, &requested, request, open)
	if requests != 1 || opens != 1 {
		t.Fatalf("subsequent click: requests=%d, opens=%d", requests, opens)
	}

	var enabled atomic.Bool
	openPermissionPane(true, &enabled, request, open)
	if requests != 1 || opens != 2 || enabled.Load() {
		t.Fatalf("enabled permission: requests=%d, opens=%d", requests, opens)
	}
}
