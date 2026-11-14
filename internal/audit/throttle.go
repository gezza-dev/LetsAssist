package audit

import (
	"sync"
	"time"
)

var failureBackoffSchedule = [...]time.Duration{
	2 * time.Second,
	5 * time.Second,
	15 * time.Second,
	30 * time.Second,
	60 * time.Second,
}

// AuthenticationThrottle enforces progressive cooldown delays (2s, 5s, 15s, 30s, 60s)
// after consecutive failed OPAQUE authentication attempts, matching Pascal 1.0.0.
type AuthenticationThrottle struct {
	mu           sync.Mutex
	failures     int
	blockedUntil time.Time
}

// NewAuthenticationThrottle constructs an idle AuthenticationThrottle.
func NewAuthenticationThrottle() *AuthenticationThrottle {
	return &AuthenticationThrottle{}
}

// RemainingDelay returns the remaining cooldown duration at now, or 0 if attempts are permitted.
func (t *AuthenticationThrottle) RemainingDelay(now time.Time) time.Duration {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.blockedUntil.IsZero() || !now.Before(t.blockedUntil) {
		return 0
	}
	return t.blockedUntil.Sub(now)
}

// RecordFailure increments consecutive failures and returns the newly applied cooldown duration.
func (t *AuthenticationThrottle) RecordFailure(now time.Time) time.Duration {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.failures++
	idx := t.failures - 1
	if idx >= len(failureBackoffSchedule) {
		idx = len(failureBackoffSchedule) - 1
	}
	delay := failureBackoffSchedule[idx]
	t.blockedUntil = now.Add(delay)
	return delay
}

// RecordSuccess clears any failure count and cooldown window.
func (t *AuthenticationThrottle) RecordSuccess() {
	t.mu.Lock()
	t.failures = 0
	t.blockedUntil = time.Time{}
	t.mu.Unlock()
}

// Failures returns the current consecutive failure count.
func (t *AuthenticationThrottle) Failures() int {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.failures
}
