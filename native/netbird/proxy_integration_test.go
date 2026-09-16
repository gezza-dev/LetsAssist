package main

import (
	"context"
	"encoding/base64"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"strings"
	"sync"
	"testing"
	"time"

	nbgrpc "github.com/netbirdio/netbird/client/grpc"
	"github.com/netbirdio/netbird/shared/relay/client/dialer"
	"github.com/netbirdio/netbird/shared/relay/client/dialer/ws"
	log "github.com/sirupsen/logrus"
)

type countedRelay struct {
	protocol string
	calls    *int
}

func (d countedRelay) Protocol() string { return d.protocol }
func (d countedRelay) Dial(context.Context, string, string) (net.Conn, error) {
	*d.calls++
	return nil, fmt.Errorf("fixture rejected")
}

// A child process receives the startup configuration before Go package init.
// Targets cannot resolve: observing both CONNECTs proves use of the real patched
// NetBird dialers, rather than merely testing a stand-alone HTTP client.
func TestActualNetBirdProxyDialers(t *testing.T) {
	if os.Getenv("LETSASSIST_PROXY_TEST_CHILD") == "1" {
		quicCalls, wsCalls := 0, 0
		race := dialer.NewRaceDial(log.NewEntry(log.New()), time.Second, "rels://relay.invalid:443", countedRelay{"quic", &quicCalls}, countedRelay{"ws", &wsCalls})
		_, _ = race.Dial(context.Background())
		if quicCalls != 0 || wsCalls != 1 {
			t.Fatalf("proxy relay selection: quic=%d ws=%d", quicCalls, wsCalls)
		}
		ctx, cancel := context.WithTimeout(context.Background(), 1500*time.Millisecond)
		defer cancel()
		conn, err := nbgrpc.CreateConnection(ctx, "management.invalid:443", true, "/management")
		if conn != nil {
			conn.Close()
		}
		if err == nil {
			t.Fatal("407 gRPC tunnel unexpectedly accepted")
		}
		ctx2, cancel2 := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel2()
		c, err := (ws.Dialer{}).Dial(ctx2, "rels://relay.invalid:443", "")
		if c != nil {
			c.Close()
		}
		if err == nil {
			t.Fatal("407 WebSocket tunnel unexpectedly accepted")
		}
		return
	}
	var mu sync.Mutex
	seen := map[string]bool{}
	blobPath := os.Getenv("LETSASSIST_AUTH_BLOB_FIXTURE")
	expectedAuth := ""
	if blobPath != "" {
		expectedAuth = "Basic " + base64.StdEncoding.EncodeToString([]byte("lab-user:Lab:pass+@ %123"))
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		seen[r.Method+" "+r.Host] = r.Header.Get("Proxy-Authorization") == expectedAuth
		mu.Unlock()
		w.WriteHeader(407)
	}))
	defer server.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, os.Args[0], "-test.run=^TestActualNetBirdProxyDialers$", "-test.v")
	for _, e := range os.Environ() {
		if !strings.HasPrefix(strings.ToUpper(e), "LETSASSIST_HTTP_PROXY=") && !strings.HasPrefix(e, "LETSASSIST_PROXY_TEST_CHILD=") {
			cmd.Env = append(cmd.Env, e)
		}
	}
	cmd.Env = append(cmd.Env, "LETSASSIST_HTTP_PROXY="+server.URL, "LETSASSIST_PROXY_TEST_CHILD=1")
	if blobPath != "" {
		blob, e := os.ReadFile(blobPath)
		if e != nil {
			t.Fatal(e)
		}
		cmd.Env = append(cmd.Env, "LETSASSIST_PROXY_USERNAME=lab-user", "LETSASSIST_PROXY_PASSWORD_PROTECTED="+strings.TrimSpace(string(blob)))
	}
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("child: %v %s", err, out)
	}
	mu.Lock()
	defer mu.Unlock()
	for _, target := range []string{"CONNECT management.invalid:443", "CONNECT relay.invalid:443"} {
		if !seen[target] {
			t.Errorf("upstream dialer did not use proxy: %s; seen=%v", target, seen)
		}
	}
}

// Opt-in, transport-only check: no identity, enrollment, tokens or RPC calls.
func TestLiveProxyGRPC(t *testing.T) {
	if os.Getenv("LETSASSIST_PROXY_LIVE") != "1" {
		t.Skip("live proxy probe disabled")
	}
	if os.Getenv("LETSASSIST_HTTP_PROXY") == "" && os.Getenv("LETSASSIST_PAC_URL") == "" {
		t.Fatal("explicit proxy or PAC required")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	conn, err := nbgrpc.CreateConnection(ctx, "api.netbird.io:443", true, "/management")
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	t.Log("NetBird management gRPC transport READY through configured proxy/PAC (TLS/HTTP2); no authenticated RPC executed")
}
