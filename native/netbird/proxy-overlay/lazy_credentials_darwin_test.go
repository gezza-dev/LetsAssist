package letsassistproxy

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
)

// Test encryption with a fixture key, never the user's production Keychain item.
func fixtureProxyKey(t *testing.T) {
	old := readProxyKey
	oldTransform := transformProxySecret
	transformProxySecret = func(encrypt bool, value string, interactive bool) (string, int) {
		if !encrypt {
			return "", 1
		}
		a, e := proxyCipher(true, true)
		if e != nil {
			return "", -1
		}
		nonce := make([]byte, a.NonceSize())
		if _, e = rand.Read(nonce); e != nil {
			return "", -1
		}
		return protectedPrefix + base64.StdEncoding.EncodeToString(a.Seal(nonce, nonce, []byte(value), proxyAssociated)), 0
	}
	proxyKeyCache.Lock()
	previous := proxyKeyCache.cipher
	proxyKeyCache.cipher = nil
	proxyKeyCache.Unlock()
	readProxyKey = func(create, interactive bool) ([]byte, error) { return make([]byte, 32), nil }
	t.Cleanup(func() {
		readProxyKey = old
		transformProxySecret = oldTransform
		proxyKeyCache.Lock()
		proxyKeyCache.cipher = previous
		proxyKeyCache.Unlock()
	})
}
func TestLazyProxyCredentials(t *testing.T) {
	fixtureProxyKey(t)
	encrypted, err := ProtectPassword("fixture-password")
	if err != nil {
		t.Fatal(err)
	}
	proxyKeyCache.cipher = nil
	reads, prompts := 0, 0
	readProxyKey = func(create, interactive bool) ([]byte, error) {
		reads++
		if create {
			t.Fatal("Runtime read created a replacement key")
		}
		if !interactive {
			return nil, fmt.Errorf("fixture interaction forbidden")
		}
		prompts++
		return make([]byte, 32), nil
	}
	old := liveConfig.Load()
	defer liveConfig.Store(old)
	pac := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/x-ns-proxy-autoconfig")
		fmt.Fprint(w, `function FindProxyForURL(url,host){if(host=="direct.invalid")return "DIRECT";if(host=="other.invalid")return "PROXY other.invalid:3128";return "PROXY selected.invalid:3128";}`)
	}))
	defer pac.Close()
	raw, _ := json.Marshal(proxyConfig{PAC: pac.URL, CredentialScope: "http://selected.invalid:3128", User: "fixture", PasswordProtected: encrypted})
	if err = Configure(string(raw)); err != nil {
		t.Fatal(err)
	}
	if reads != 0 {
		t.Fatal("Configuration decrypted a password")
	}
	cfg := currentConfig()
	for _, host := range []string{"direct.invalid", "other.invalid"} {
		target := "https://" + host + "/"
		req, _ := http.NewRequest("GET", target, nil)
		if _, err = cfg.Proxy(req); err != nil {
			t.Fatal(err)
		}
		if err = AuthorizeForURL(target); err != nil {
			t.Fatal(err)
		}
	}
	if reads != 0 {
		t.Fatal("DIRECT or a different proxy accessed credentials")
	}
	if _, err = cfg.resolve(context.Background(), "https://selected.invalid/"); err != nil {
		t.Fatal(err)
	}
	if reads != 0 {
		t.Fatal("Proxy detection accessed credentials")
	}
	req, _ := http.NewRequest("GET", "https://selected.invalid/", nil)
	if _, err = cfg.Proxy(req); err == nil {
		t.Fatal("Background read bypassed refusal")
	}
	if reads != 1 || prompts != 0 {
		t.Fatal("Background request allowed UI")
	}
	if err = AuthorizeForURL(req.URL.String()); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 4; i++ {
		p, e := cfg.Proxy(req)
		if e != nil || p.User == nil {
			t.Fatal("Authorized request failed", e)
		}
	}
	if reads != 2 || prompts != 1 {
		t.Fatal("Successful authorization was not reused")
	}
	if err = Configure(`{}`); err != nil {
		t.Fatal(err)
	}
	if err = AuthorizeForURL(req.URL.String()); err != nil {
		t.Fatal(err)
	}
	if reads != 2 {
		t.Fatal("Direct configuration read credentials")
	}
}

func TestHardwareProxyFormatNeverFallsBack(t *testing.T) {
	oldTransform, oldRead := transformProxySecret, readProxyKey
	defer func() { transformProxySecret = oldTransform; readProxyKey = oldRead }()
	reads := 0
	readProxyKey = func(create, interactive bool) ([]byte, error) {
		reads++
		return nil, fmt.Errorf("unexpected legacy read")
	}
	calls := 0
	transformProxySecret = func(encrypt bool, value string, interactive bool) (string, int) {
		calls++
		if encrypt {
			return enclavePrefix + "fixture", 0
		}
		return "hardware-fixture-password", 0
	}
	encoded, err := ProtectPassword("fixture")
	if err != nil || encoded != enclavePrefix+"fixture" {
		t.Fatal("New saves did not use hardware backend", err)
	}
	for _, interactive := range []bool{false, true} {
		if plain, err := loadPasswordWithInteraction(encoded, interactive); err != nil || plain != "hardware-fixture-password" {
			t.Fatal("Hardware read failed", err)
		}
	}
	if calls != 3 || reads != 0 {
		t.Fatal("Unexpected legacy Keychain access")
	}
	for _, status := range []int{-70002, -70003, -70004, 1} {
		transformProxySecret = func(encrypt bool, value string, interactive bool) (string, int) { return "", status }
		if _, err := loadPasswordWithInteraction(encoded, true); err == nil {
			t.Fatal("Invalid hardware store accepted", status)
		}
		if _, err := ProtectPassword("fixture"); err == nil {
			t.Fatal("Hardware failure accepted on save")
		}
	}
	if reads != 0 {
		t.Fatal("Hardware error fell back to legacy key")
	}
}
