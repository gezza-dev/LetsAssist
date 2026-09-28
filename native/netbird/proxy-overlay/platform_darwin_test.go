package letsassistproxy

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestMacPACPerDestinationAndFailure(t *testing.T) {
	pac := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/x-ns-proxy-autoconfig")
		switch r.URL.Path {
		case "/valid":
			w.Write([]byte(`function FindProxyForURL(url,host) { if(host=="direct.invalid")return "DIRECT"; return "PROXY 127.0.0.1:3128"; }`))
		case "/list":
			w.Write([]byte(`function FindProxyForURL(url,host) { return "PROXY 127.0.0.1:3128; DIRECT"; }`))
		case "/slow":
			time.Sleep(300 * time.Millisecond)
			w.Write([]byte(`function FindProxyForURL(url,host){return "DIRECT";}`))
		default:
			w.Write([]byte(`invalid javascript`))
		}
	}))
	defer pac.Close()
	for _, target := range []string{"https://proxied.invalid/path", "https://direct.invalid/path"} {
		got, err := resolvePAC(context.Background(), pac.URL+"/valid", target)
		want := "http://127.0.0.1:3128"
		if strings.Contains(target, "direct.invalid") {
			want = ""
		}
		if err != nil || got != want {
			t.Fatalf("PAC per destination got=%q err=%v", got, err)
		}
	}
	for _, path := range []string{"/bad", "/list"} {
		if _, err := resolvePAC(context.Background(), pac.URL+path, "https://target.invalid/"); err == nil {
			t.Fatal("unsafe PAC accepted", path)
		}
	}
	// An explicit PAC DIRECT selection must bypass the loopback adapter itself.
	old := liveConfig.Load()
	defer liveConfig.Store(old)
	raw, _ := json.Marshal(proxyConfig{PAC: pac.URL + "/valid"})
	if err := Configure(string(raw)); err != nil {
		t.Fatal(err)
	}
	direct, err := NewURLAdapter("wss://direct.invalid/path")
	if err != nil || direct != nil {
		if direct != nil {
			direct.Close()
		}
		t.Fatal("PAC DIRECT changed", err)
	}
	routed, err := NewURLAdapter("wss://proxied.invalid/path")
	if err != nil || routed == nil {
		t.Fatal("PAC PROXY missing", err)
	}
	routed.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	if _, err := resolvePAC(ctx, pac.URL+"/slow", "https://target.invalid/"); err == nil {
		t.Fatal("PAC deadline ignored")
	}
}

func TestMacPasswordAuthenticatedEnvelope(t *testing.T) {
	fixtureProxyKey(t)
	const secret = "only-a-dummy-proxy-password"
	encrypted, err := ProtectPassword(secret)
	if err != nil {
		t.Fatal(err)
	}
	other, err := ProtectPassword(secret)
	if err != nil {
		t.Fatal(err)
	}
	if encrypted == other || strings.Contains(encrypted, secret) {
		t.Fatal("password not randomized/protected")
	}
	got, err := loadPassword(encrypted)
	if err != nil || got != secret {
		t.Fatal("Encrypted envelope roundtrip failed", err)
	}
	at := len(protectedPrefix) + 4
	b := []byte(encrypted)
	if b[at] == 'A' {
		b[at] = 'B'
	} else {
		b[at] = 'A'
	}
	if _, err := loadPassword(string(b)); err == nil {
		t.Fatal("modified ciphertext accepted")
	}
	if _, err := loadPassword("old-DPAPI-ciphertext"); err == nil {
		t.Fatal("foreign ciphertext accepted")
	}
}
