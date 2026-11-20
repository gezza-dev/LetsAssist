package config

import (
	"encoding/json"
	"path/filepath"
	"reflect"
	"testing"
)

func TestStorePreservesUnknownSectionsAndAppSettingsRoundtrip(t *testing.T) {
	dir := t.TempDir()
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}

	// Simulate an external section written by native macOS Secure Enclave vault.
	if err := store.Update(func(doc map[string]json.RawMessage) error {
		doc["macosVault"] = json.RawMessage(`{"enclaveKey":"opaque-blob"}`)
		return nil
	}); err != nil {
		t.Fatal(err)
	}

	cfg := DefaultAppSettings()
	cfg.Language = "it"
	cfg.Theme = ThemeDark
	cfg.ListeningPort = 45900
	cfg.QualityMonitorEnabled = true
	cfg.SaveLocalDiagnosticLogs = true
	cfg.RecentTargets = RecordRecentTarget(nil, "123 456 789 012")
	cfg.CustomNostrRelays = []string{"wss://relay.example.org/"}
	cfg.Proxy = ProxySettings{
		Mode:              ProxyModeManual,
		Type:              "socks5",
		Host:              "127.0.0.1",
		Port:              "1080",
		VerifyCertificate: "1",
	}

	if err := SaveAppSettings(store, cfg); err != nil {
		t.Fatalf("SaveAppSettings: %v", err)
	}

	loaded, err := LoadAppSettings(store)
	if err != nil {
		t.Fatalf("LoadAppSettings: %v", err)
	}
	if loaded.Language != "it" || loaded.ListeningPort != 45900 || !loaded.QualityMonitorEnabled || !loaded.SaveLocalDiagnosticLogs ||
		len(loaded.CustomNostrRelays) != 1 || loaded.CustomNostrRelays[0] != "wss://relay.example.org" {
		t.Fatalf("unexpected loaded settings: %+v", loaded)
	}

	pCfg, err := loaded.Proxy.ToProxyConfig()
	if err != nil || pCfg.URL != "socks5://127.0.0.1:1080" {
		t.Fatalf("ToProxyConfig=%+v err=%v", pCfg, err)
	}

	// Verify macosVault section was preserved!
	var vault map[string]string
	ok, err := store.ReadSection("macosVault", &vault)
	if err != nil || !ok || vault["enclaveKey"] != "opaque-blob" {
		t.Fatalf("unknown section lost: ok=%v vault=%v err=%v", ok, vault, err)
	}

	// Device identity create + reload stability.
	id1, err := LoadOrCreateDeviceIdentity(store, [32]byte{1, 2, 3})
	if err != nil {
		t.Fatalf("LoadOrCreateDeviceIdentity(1): %v", err)
	}
	id2, err := LoadOrCreateDeviceIdentity(store, [32]byte{9, 9, 9})
	if err != nil {
		t.Fatalf("LoadOrCreateDeviceIdentity(2): %v", err)
	}
	if id1.DeviceID != id2.DeviceID || id1.PublicKey != id2.PublicKey || id1.KeyIdentity != id2.KeyIdentity {
		t.Fatalf("device identity changed across reloads: %+v vs %+v", id1, id2)
	}
}

func TestLegacyDiagnosticSharingDoesNotEnableLocalLogging(t *testing.T) {
	store, err := NewStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if got := filepath.Base(LogsDir(store.Dir())); got != "Logs" {
		t.Fatalf("expected Pascal's Logs directory, got %q", got)
	}
	for _, old := range []string{"0", "1"} {
		if err := store.WriteSection("diagnosticLogs", map[string]string{"sharing": old}, false); err != nil {
			t.Fatal(err)
		}
		cfg, err := LoadAppSettings(store)
		if err != nil || cfg.SaveLocalDiagnosticLogs {
			t.Fatalf("legacy sharing=%s enabled local logging: %v, %v", old, cfg.SaveLocalDiagnosticLogs, err)
		}
	}
}

func TestSharedProxySettingsCompatibility(t *testing.T) {
	for _, raw := range []string{
		`{"mode":"none","manualProfiles":""}`,
		`{"mode":"direct","manualProfiles":{"https":{"passwordProtected":"opaque","verifyCertificate":true}}}`,
		`{"mode":"direct","manualProfiles":"{\"https\":{\"passwordProtected\":\"opaque\",\"verifyCertificate\":true}}"}`,
	} {
		store, err := NewStore(t.TempDir())
		if err != nil {
			t.Fatal(err)
		}
		if err := store.WriteSection("proxy", json.RawMessage(raw), false); err != nil {
			t.Fatal(err)
		}
		cfg, err := LoadAppSettings(store)
		if err != nil || cfg.Proxy.Mode != ProxyModeNone {
			t.Fatalf("failed to load direct mode: %v", err)
		}
		if err := SaveRecentTargets(store, []string{"123456789012"}); err != nil {
			t.Fatal(err)
		}
		var before, expected map[string]any
		_, err = store.ReadSection("proxy", &before)
		if err != nil {
			t.Fatal(err)
		}
		if err := json.Unmarshal([]byte(raw), &expected); err != nil {
			t.Fatal(err)
		}
		if !reflect.DeepEqual(before, expected) {
			t.Fatal("saving connection history rewrote the proxy")
		}
		if err := SaveAppSettings(store, cfg); err != nil {
			t.Fatal(err)
		}
		var onDisk struct {
			Mode     string                     `json:"mode"`
			Profiles map[string]json.RawMessage `json:"manualProfiles"`
		}
		if _, err := store.ReadSection("proxy", &onDisk); err != nil {
			t.Fatal(err)
		}
		if onDisk.Mode != "direct" || onDisk.Profiles == nil || len(onDisk.Profiles) != len(cfg.Proxy.ManualProfiles) {
			t.Fatal("proxy settings are not compatible with Pascal")
		}
		if len(onDisk.Profiles) > 0 {
			var profile struct {
				PasswordProtected string `json:"passwordProtected"`
				VerifyCertificate bool   `json:"verifyCertificate"`
			}
			if err := json.Unmarshal(onDisk.Profiles["https"], &profile); err != nil ||
				profile.PasswordProtected != "opaque" || !profile.VerifyCertificate {
				t.Fatal("existing manual profile changed")
			}
		}
	}
}

func TestNostrRelaySettingsAcceptWSAndRejectOverflow(t *testing.T) {
	got, err := ValidateCustomNostrRelays([]string{"ws://relay.example:80/", "wss://RELAY.example:443/"})
	if err != nil || !reflect.DeepEqual(got, []string{"ws://relay.example", "wss://relay.example"}) {
		t.Fatalf("normalized %v: %v", got, err)
	}
	_, err = ValidateCustomNostrRelays([]string{"a", "b", "c", "d", "e", "f"})
	if err == nil {
		t.Fatal("six custom relays accepted")
	}
}
