package windows

import (
	"context"
	"errors"
	"testing"

	"github.com/LetsAssistProject/letsassist/internal/config"
)

type testFontBackend struct {
	state   fontSmoothingState
	onSet   func(kind uint32) error
	redraws int
	waits   int
}

func (b *testFontBackend) readState() (fontSmoothingState, error) { return b.state, nil }
func (b *testFontBackend) setKind(kind uint32) error {
	if b.onSet != nil {
		if err := b.onSet(kind); err != nil {
			return err
		}
	}
	b.state.kind = kind
	return nil
}
func (b *testFontBackend) redraw() func(context.Context) {
	b.redraws++
	return func(context.Context) { b.waits++ }
}

func TestFontSmoothingJournalAndCrashRecovery(t *testing.T) {
	store, err := config.NewStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	backend := &testFontBackend{state: fontSmoothingState{true, fontClearType}}
	guard, err := loadFontSmoothing(store, backend, "logon")
	if err != nil {
		t.Fatal(err)
	}
	backend.onSet = func(kind uint32) error {
		if kind == fontStandard {
			var record fontRecoveryRecord
			found, err := store.ReadSection(fontSmoothingRecovery, &record)
			if err != nil || !found || record.Pending != "true" {
				t.Fatalf("font state changed before writing recovery: %+v, %v", record, err)
			}
		}
		return nil
	}
	if err := guard.Apply(t.Context()); err != nil {
		t.Fatal(err)
	}
	if backend.state.kind != fontStandard || backend.waits != 1 || backend.redraws != 1 {
		t.Fatalf("grayscale or startup redraw missing: %+v", backend)
	}
	// Simulate a restart in the same Windows logon without a session cleanup.
	restarted, err := loadFontSmoothing(store, backend, "logon")
	if err != nil {
		t.Fatal(err)
	}
	retry := errors.New("temporary restore failure")
	backend.onSet = func(uint32) error { return retry }
	if err := restarted.Restore(); !errors.Is(err, retry) || restarted.record.Pending != "true" {
		t.Fatalf("expected retryable restore with a pending journal: %v", err)
	}
	backend.onSet = nil
	if err := restarted.Restore(); err != nil {
		t.Fatal(err)
	}
	if restarted.record.Pending != "false" || backend.state.kind != fontClearType ||
		backend.redraws != 2 || backend.waits != 1 {
		t.Fatalf("ClearType was not restored correctly: %+v", backend)
	}
}

func TestFontSmoothingPreservesOtherLogonsAndUserChanges(t *testing.T) {
	for _, scenario := range []struct {
		name, logon string
		state       fontSmoothingState
	}{
		{"different logon", "new", fontSmoothingState{true, fontStandard}},
		{"smoothing disabled by user", "old", fontSmoothingState{false, fontStandard}},
		{"ClearType re-enabled by user", "old", fontSmoothingState{true, fontClearType}},
	} {
		t.Run(scenario.name, func(t *testing.T) {
			store, err := config.NewStore(t.TempDir())
			if err != nil {
				t.Fatal(err)
			}
			// Pascal stores boolean values as strings with capital initials.
			if err := store.WriteSection(fontSmoothingRecovery, fontRecoveryRecord{"True", "True", "2", "old"}, false); err != nil {
				t.Fatal(err)
			}
			backend := &testFontBackend{state: scenario.state}
			guard, err := loadFontSmoothing(store, backend, scenario.logon)
			if err != nil {
				t.Fatal(err)
			}
			if err := guard.Restore(); err != nil {
				t.Fatal(err)
			}
			if guard.record.Pending != "false" || backend.state != scenario.state || backend.redraws != 0 {
				t.Fatalf("recovery altered the user's state: %+v", backend)
			}
		})
	}
}
