package letsassistproxy

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestLinuxCustomPAC(t *testing.T) {
	helper := ""
	for _, base := range []string{"../../../..", "../../..", "../..", "..", "."} {
		candidate, err := filepath.Abs(filepath.Join(base, "scripts/linux/letsassist-pac.py"))
		if err == nil {
			if _, err = os.Stat(candidate); err == nil {
				helper = candidate
				break
			}
		}
	}
	if helper == "" {
		t.Fatal("PAC helper not found from test checkout")
	}
	old := linuxPACHelper
	linuxPACHelper = func() string { return helper }
	defer func() { linuxPACHelper = old }()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/bad":
			fmt.Fprint(w, "function {")
		case "/loop":
			fmt.Fprint(w, "while(true){}")
		case "/many":
			fmt.Fprint(w, `function FindProxyForURL(){return "PROXY localhost:3128; DIRECT";}`)
		case "/throw":
			fmt.Fprint(w, `function FindProxyForURL(){throw new Error("secret");}`)
		case "/large":
			for i := 0; i < 1025; i++ {
				fmt.Fprint(w, string(make([]byte, 1024)))
			}
		default:
			fmt.Fprint(w, `function FindProxyForURL(url,host){ if(isPlainHostName(host) || dnsDomainIs(host,".local"))return "DIRECT"; if(shExpMatch(host,"*.example"))return "PROXY 127.0.0.1:3128"; return "SOCKS5 127.0.0.1:1080";}`)
		}
	}))
	defer server.Close()
	for _, tc := range []struct{ target, want string }{{"https://intranet/", ""}, {"wss://a.example/", "http://127.0.0.1:3128"}, {"https://other.test/", "socks5://127.0.0.1:1080"}} {
		got, err := resolvePAC(context.Background(), server.URL+"/ok", tc.target)
		if err != nil || got != tc.want {
			t.Fatalf("route: %q %v", got, err)
		}
	}
	for _, path := range []string{"/bad", "/throw", "/many", "/large"} {
		if _, err := resolvePAC(context.Background(), server.URL+path, "https://a.example/"); err == nil {
			t.Fatalf("accepted %s", path)
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 100*time.Millisecond)
	defer cancel()
	if _, err := resolvePAC(ctx, server.URL+"/loop", "https://a.example/"); err == nil {
		t.Fatal("loop escaped timeout")
	}
	for _, route := range []string{"", "DIRECT; PROXY localhost:1", "PROXY user:pass@localhost:3128", "PROXY localhost:1/path", "GARBAGE localhost:1"} {
		if _, err := parseLinuxPACRoute(route); err == nil {
			t.Fatalf("accepted route %q", route)
		}
	}
}
