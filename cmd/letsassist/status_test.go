package main

import (
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/session"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
)

func TestIncomingPasswordStatusSurvivesNetworkRefresh(t *testing.T) {
	a := &letsAssistApp{activeListenPort: 45820}
	now := time.Unix(100, 0)
	for _, state := range []session.State{session.StateConnecting, session.StateNegotiating, session.StateAwaitingPassword, session.StateAuthenticating, session.StateAwaitingConsent, session.StateReady} {
		a.incomingState = state
		if got, want := a.shellStatusText(now), i18n.T(state.String()); got != want {
			t.Fatalf("status for %s = %q, want %q", state, got, want)
		}
	}
	a.incomingState = session.StateAwaitingPassword
	if got := a.shellStatusText(now.Add(15 * time.Second)); got != i18n.T("Awaiting password") {
		t.Fatalf("password wait was overwritten by a network refresh: %q", got)
	}
	a.dialing = true
	if got := a.shellStatusText(now); got != "" {
		t.Fatalf("outbound attempt status would be overwritten by %q", got)
	}
	a.dialing = false
	a.statusHoldUntil = now.Add(time.Second)
	if got := a.shellStatusText(now); got != "" {
		t.Fatalf("transient status would be overwritten by %q", got)
	}
	a.incomingState = session.StateIdle
	if got, want := a.shellStatusText(now.Add(2*time.Second)), listeningStatusText(45820); got != want {
		t.Fatalf("idle status = %q, want %q", got, want)
	}
}
