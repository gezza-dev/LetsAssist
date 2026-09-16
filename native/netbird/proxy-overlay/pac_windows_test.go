package letsassistproxy

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestPACNativeResolution(t *testing.T) {
	if _, err := Proxy(nil); err == nil {
		t.Fatal("missing request accepted")
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/x-ns-proxy-autoconfig")
		if r.URL.Path == "/invalid.pac" {
			fmt.Fprint(w, "invalid javascript {")
			return
		}
		fmt.Fprint(w, `function FindProxyForURL(url,host) {
    if (host == "direct.example") return "DIRECT";
    if (host == "second.example") return "PROXY 127.0.0.1:3222";
    return "PROXY 127.0.0.1:3111";
  }`)
	}))
	defer server.Close()
	for _, tc := range []struct{ target, want string }{
		{"https://first.example/", "http://127.0.0.1:3111"},
		{"https://second.example/", "http://127.0.0.1:3222"},
		{"wss://second.example/", "http://127.0.0.1:3222"},
		{"https://direct.example/", ""},
	} {
		got, err := resolvePAC(context.Background(), server.URL+"/proxy.pac", tc.target)
		if err != nil || got != tc.want {
			t.Fatalf("%s: %q %v", tc.target, got, err)
		}
	}
	old := startupConfig.PAC
	startupConfig.PAC = server.URL + "/invalid.pac"
	defer func() { startupConfig.PAC = old }()
	called := false
	_, err := DialContext(context.Background(), "tcp", "first.example:443", func(context.Context, string, string) (net.Conn, error) {
		called = true
		return nil, fmt.Errorf("unexpected dial")
	})
	if err == nil || called {
		t.Fatal("PAC failure attempted a connection", err, called)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := resolvePAC(ctx, server.URL+"/proxy.pac", "https://first.example/"); err == nil {
		t.Fatal("cancel ignored")
	}
}
