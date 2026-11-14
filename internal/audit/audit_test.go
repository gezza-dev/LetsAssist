package audit

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestSecurityAuditLogRotationAndThrottle(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "security-events-v1.log")
	log := NewSecurityAuditLog(path, 160)

	t0 := time.Date(2026, 11, 13, 15, 0, 0, 0, time.UTC)
	for i := 0; i < 6; i++ {
		if err := log.RecordAt(t0.Add(time.Duration(i)*time.Second), "auth.failed|bad\nline"); err != nil {
			t.Fatalf("RecordAt(%d): %v", i, err)
		}
	}

	cur, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(string(cur), AuditHeader+"\n") {
		t.Fatalf("missing audit header: %q", string(cur))
	}
	if _, err := os.Stat(path + ".previous"); err != nil {
		t.Fatalf("expected rotated .previous file: %v", err)
	}

	th := NewAuthenticationThrottle()
	base := time.Now()
	want := []time.Duration{2 * time.Second, 5 * time.Second, 15 * time.Second, 30 * time.Second, 60 * time.Second, 60 * time.Second}
	for i, w := range want {
		got := th.RecordFailure(base)
		if got != w {
			t.Fatalf("step %d: delay=%v want=%v", i, got, w)
		}
		if rem := th.RemainingDelay(base.Add(time.Second)); rem != w-time.Second {
			t.Fatalf("step %d: rem=%v", i, rem)
		}
	}
	th.RecordSuccess()
	if th.RemainingDelay(base) != 0 || th.Failures() != 0 {
		t.Fatal("RecordSuccess did not reset throttle")
	}
}
