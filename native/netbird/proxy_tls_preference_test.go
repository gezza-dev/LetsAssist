package main

import (
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/netbirdio/netbird/shared/relay/client/dialer/ws"
)

// Exercise the actual patched relay dialer: skipping the proxy certificate
// must never skip the certificate of the relay inside the CONNECT tunnel.
func TestProxyTLSPreferenceIsolation(t *testing.T) {
	if target := os.Getenv("LA_TLS_PREF_CHILD_TARGET"); target != "" {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		c, err := (ws.Dialer{}).Dial(ctx, target, "")
		if c != nil {
			c.Close()
		}
		if err == nil || !strings.Contains(err.Error(), "certificate") {
			t.Fatalf("expected TLS certificate rejection: %v", err)
		}
		return
	}
	origin := httptest.NewTLSServer(http.NotFoundHandler())
	defer origin.Close()
	var tunnels atomic.Int32
	proxy := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "CONNECT" {
			t.Error("proxy request is not CONNECT")
			w.WriteHeader(400)
			return
		}
		tunnels.Add(1)
		upstream, err := net.DialTimeout("tcp", strings.TrimPrefix(origin.URL, "https://"), time.Second)
		if err != nil {
			w.WriteHeader(502)
			return
		}
		defer upstream.Close()
		client, b, err := w.(http.Hijacker).Hijack()
		if err != nil {
			return
		}
		defer client.Close()
		fmt.Fprint(b, "HTTP/1.1 200 Connection established\r\n\r\n")
		b.Flush()
		done := make(chan struct{})
		go func() { io.Copy(upstream, b); upstream.Close(); close(done) }()
		io.Copy(client, upstream)
		client.Close()
		<-done
	}))
	defer proxy.Close()
	for _, skip := range []string{"0", "1"} {
		before := tunnels.Load()
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		cmd := exec.CommandContext(ctx, os.Args[0], "-test.run=^TestProxyTLSPreferenceIsolation$")
		for _, v := range os.Environ() {
			if !strings.HasPrefix(strings.ToUpper(v), "LETSASSIST_") && !strings.HasPrefix(v, "LA_TLS_PREF_CHILD_TARGET=") {
				cmd.Env = append(cmd.Env, v)
			}
		}
		cmd.Env = append(cmd.Env, "LETSASSIST_HTTP_PROXY="+proxy.URL, "LETSASSIST_PROXY_SKIP_TLS_VERIFY="+skip, "LA_TLS_PREF_CHILD_TARGET=rels://relay.invalid:443")
		output, err := cmd.CombinedOutput()
		cancel()
		if err != nil {
			t.Fatalf("skip=%s: %v %s", skip, err, output)
		}
		if skip == "0" && tunnels.Load() != before {
			t.Fatal("default verification accepted untrusted proxy")
		}
		if skip == "1" && tunnels.Load() == before {
			t.Fatal("explicit opt-out failed to reach destination TLS")
		}
	}
}
