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

func TestLocalDiagnosticSettingsTranslations(t *testing.T) {
	loc := mustNewEmbeddedLocalizer()
	for _, lang := range SupportedLanguages {
		if lang.Code == "system" || lang.Code == "en" {
			continue
		}
		loc.SetLanguage(lang.Code)
		for _, label := range []string{
			"Local diagnostic logs",
			"Save local diagnostic logs to files",
			"Creates an application log and a separate log for each connection attempt. Only new entries are saved.",
			"Open log folder",
			"Could not open the log folder.",
			"MQTT Relays",
			"Local ID connections use LAN discovery first. Otherwise, rendezvous uses Nostr with MQTT as a backup. Proxy connections use public rendezvous.",
			"Enter up to five relay URLs, one per line. Leave blank to use project relays. Both computers need at least one relay in common. Custom relays replace the project list; MQTT relays remain the backup. Use wss:// for encrypted connections. Save when no session is active.",
			"Enter up to five MQTT over WebSocket relay URLs, one per line. Leave blank to use project relays. Both computers need at least one relay in common. Custom relays replace the project list. Use wss:// for encrypted connections. Save when no session is active.",
			"Enter a proxy server address.",
			"Enter a valid proxy server address (hostname or IP address).",
			"Enter a proxy username to save a password.",
			"Enter a port from 1 to 65535.",
			"Nostr relays are the primary channel LetsAssist uses to help both computers find each other over the internet when starting a connection. They only carry encrypted startup messages: screen video, input, clipboard, and files never pass through these servers. Most users do not need to change these settings.",
			"MQTT relays are a backup channel LetsAssist uses automatically if Nostr relays are unreachable or blocked by the network. They only carry encrypted startup messages: screen video, input, clipboard, and files never pass through these servers. Most users do not need to change these settings.",
		} {
			if got := loc.T(label); got == "" || got == label {
				t.Errorf("missing settings translation for %s: %q", lang.Code, label)
			}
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
