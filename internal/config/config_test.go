package config

import (
	"encoding/json"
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
	cfg.DiagnosticLogSharing = true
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
	if loaded.Language != "it" || loaded.ListeningPort != 45900 || !loaded.QualityMonitorEnabled ||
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
