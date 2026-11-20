package i18n

import "testing"

func TestSessionIndicatorCaptionTranslations(t *testing.T) {
	loc := mustNewEmbeddedLocalizer()
	const caption = "Press the ESC key to end the remote session"
	for _, lang := range SupportedLanguages {
		if lang.Code == "system" {
			continue
		}
		loc.SetLanguage(lang.Code)
		if got := loc.T(caption); got == "" || (got == caption) != (lang.Code == "en") {
			t.Errorf("unexpected session indicator caption for %s: %q", lang.Code, got)
		}
	}
}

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
