package letsassistproxy

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestSystemCredentialScope(t *testing.T) {
	headers := make(chan string, 4)
	handler := func(w http.ResponseWriter, r *http.Request) {
		headers <- r.Header.Get("Proxy-Authorization")
		c, b, e := w.(http.Hijacker).Hijack()
		if e != nil {
			return
		}
		defer c.Close()
		fmt.Fprint(b, "HTTP/1.1 200 Connection established\r\n\r\n")
		b.Flush()
	}
	a := httptest.NewServer(http.HandlerFunc(handler))
	defer a.Close()
	b := httptest.NewServer(http.HandlerFunc(handler))
	defer b.Close()
	cfg := proxyConfig{URL: a.URL, CredentialScope: a.URL, User: "scope-user", password: "scope-password"}
	for _, tc := range []struct {
		url  string
		want bool
	}{{a.URL, true}, {b.URL, false}} {
		cfg.URL = tc.url
		r, _ := http.NewRequest("GET", "https://target.invalid/", nil)
		p, e := cfg.Proxy(r)
		if e != nil {
			t.Fatal(e)
		}
		if (p.User != nil) != tc.want {
			t.Fatal("HTTP proxy credential scope mismatch")
		}
		c, e := cfg.DialContext(context.Background(), "tcp", "target.invalid:443", (&net.Dialer{}).DialContext)
		if e != nil {
			t.Fatal(e)
		}
		c.Close()
		if (strings.HasPrefix(<-headers, "Basic ")) != tc.want {
			t.Fatal("CONNECT credential scope mismatch")
		}
	}
	cfg.URL = ""
	r, _ := http.NewRequest("GET", "https://target.invalid/", nil)
	p, e := cfg.Proxy(r)
	if e != nil || p != nil {
		t.Fatal("DIRECT failed with stored scoped credentials")
	}
	cfg.PAC = "http://127.0.0.1:80/test.pac"
	if e := cfg.ValidateConfiguration(); e != nil {
		t.Fatal("Scoped PAC credentials rejected", e)
	}
	cfg.CredentialScope = ""
	if e := cfg.ValidateConfiguration(); e == nil {
		t.Fatal("Unscoped PAC credentials accepted")
	}
}
