package i18n

import "testing"

func TestEmbeddedPOCatalogsAndLiveSwitch(t *testing.T) {
	loc := Default()
	loc.SetLanguage("it")
	if got := loc.T("Accessibility"); got != "Accessibilità" {
		t.Fatalf("expected Italian 'Accessibilità', got %q", got)
	}
	if got := loc.T("&Close"); got != "Chiudi" {
		t.Fatalf("expected stripped mnemonic 'Chiudi', got %q", got)
	}
	if got := loc.T("YES"); got != "SI" {
		t.Fatalf("expected Italian proxy status 'SI', got %q", got)
	}

	var notified string
	unsub := loc.OnChange(func(lang string) { notified = lang })
	defer unsub()

	loc.SetLanguage("de")
	if notified != "de" {
		t.Fatalf("expected observer notified with 'de', got %q", notified)
	}
	if got := loc.T("Accessibility"); got == "" || got == "Accessibility" {
		t.Fatalf("expected German translation for Accessibility, got %q", got)
	}

	loc.SetLanguage("en")
	if got := loc.T("Receive help"); got != "Receive help" {
		t.Fatalf("expected English fallback 'Receive help', got %q", got)
	}
	if got := loc.T("Screen & System Audio Recording"); got != "Screen & System Audio Recording" {
		t.Fatalf("expected standalone '&' preserved, got %q", got)
	}
	if got := stripMnemonic("A&&B &C"); got != "A&B C" {
		t.Fatalf("expected escaped && and stripped mnemonic, got %q", got)
	}
}
