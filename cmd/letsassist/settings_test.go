package main

import (
	"testing"

	"github.com/LetsAssistProject/letsassist/internal/config"
	"github.com/LetsAssistProject/letsassist/pkg/proxy"
)

func TestSettingsValidationAndIsolation(t *testing.T) {
	store, err := config.NewStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	cfg := config.DefaultAppSettings()
	a := &letsAssistApp{store: store, cfg: cfg}
	bad := cfg
	bad.Proxy = config.ProxySettings{Mode: config.ProxyModeManual, Host: "localhost", Port: "65536"}
	before := proxy.CurrentConfig()
	if err := a.saveNetworkSettings(bad, true); err == nil {
		t.Fatal("invalid proxy accepted")
	}
	if proxy.CurrentConfig().URL != before.URL || a.cfg.Proxy.Mode != cfg.Proxy.Mode {
		t.Fatal("failed save changed effective proxy")
	}
	cfg.ListeningPort = 844
	if err := a.saveSettings(cfg); err != nil {
		t.Fatal(err)
	}
	loaded, err := config.LoadAppSettings(store)
	if err != nil || loaded.ListeningPort != 844 || loaded.Proxy.Mode != config.ProxyModeNone {
		t.Fatalf("unexpected saved port or mode: %d %s %v", loaded.ListeningPort, loaded.Proxy.Mode, err)
	}
	a.incomingBusy = true
	if err := a.saveNetworkSettings(cfg, false); err == nil {
		t.Fatal("accepted relay change during session")
	}
}
