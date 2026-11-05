//go:build linux

package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func awaitNativeHTTP(t *testing.T, r *nativeHTTPRequest) {
	t.Helper()
	done := make(chan struct{})
	go func() { r.workers.Wait(); close(done) }()
	select {
	case <-done:
	case <-time.After(3 * time.Second):
		t.Fatal("request did not finish")
	}
}
func TestNativeHTTPRoutingLimitsAndTLS(t *testing.T) {
	var target atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/redirect":
			http.Redirect(w, r, "/target", http.StatusFound)
		case "/target":
			target.Add(1)
		case "/large":
			w.Write([]byte(strings.Repeat("x", 1024)))
		default:
			w.Write([]byte("fixture"))
		}
	}))
	defer server.Close()
	for _, tc := range []struct {
		path          string
		limit, status int
		failed        bool
	}{
		{"/", 64, 200, false}, {"/redirect", 1024, 302, false}, {"/large", 64, 0, true},
	} {
		r := newNativeHTTP(server.URL+tc.path, "GET", "", nil, false, time.Second, tc.limit, 0, "")
		awaitNativeHTTP(t, r)
		if (r.failure != "") != tc.failed || r.status != tc.status {
			t.Fatalf("%s status=%d failure=%q", tc.path, r.status, r.failure)
		}
		if r.transport != nil {
			r.transport.CloseIdleConnections()
		}
		r.cancel()
	}
	if target.Load() != 0 {
		t.Fatal("redirect forwarded request")
	}
	// A selected but unavailable proxy must never become a direct request.
	r := newNativeHTTP(server.URL+"/target", "GET", "", nil, false, time.Second, 1024, 1, "fixture-token")
	awaitNativeHTTP(t, r)
	defer r.cancel()
	if r.failure == "" || target.Load() != 0 {
		t.Fatal("failed proxy bypassed directly")
	}
	tls := httptest.NewTLSServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { target.Add(1) }))
	defer tls.Close()
	r = newNativeHTTP(tls.URL, "GET", "", nil, false, time.Second, 1024, 0, "")
	awaitNativeHTTP(t, r)
	r.transport.CloseIdleConnections()
	r.cancel()
	if r.failure == "" || target.Load() != 0 {
		t.Fatal("untrusted origin TLS accepted")
	}
}
func TestNativeHTTPRejectsInvalidMetadata(t *testing.T) {
	for _, raw := range []string{"http://example.invalid/", "https://user:password@example.invalid/", "https://example.invalid/#fragment", "file:///tmp/fixture"} {
		r := newNativeHTTP(raw, "GET", "", nil, false, time.Second, 1024, 0, "")
		if r.failure == "" {
			t.Fatalf("accepted invalid fixture URL: %s", raw)
		}
	}
	for _, header := range []string{"X-Name: valid\nInjected: bad", "Host: example.invalid", "Proxy-Authorization: fixture"} {
		r := newNativeHTTP("http://127.0.0.1/", "GET", header, nil, false, time.Second, 1024, 0, "")
		if r.failure == "" {
			t.Fatal("accepted invalid headers")
		}
	}
}
func TestNativeHTTPCancellation(t *testing.T) {
	started := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { close(started); <-r.Context().Done() }))
	defer server.Close()
	r := newNativeHTTP(server.URL, "GET", "", nil, false, 30*time.Second, 1024, 0, "")
	select {
	case <-started:
	case <-time.After(2 * time.Second):
		t.Fatal("request did not start")
	}
	r.fail("fixture cancellation")
	awaitNativeHTTP(t, r)
	r.transport.CloseIdleConnections()
}
func TestNativeWebSocketBoundedReadAndCancellation(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		defer c.CloseNow()
		for {
			kind, data, err := c.Read(r.Context())
			if err != nil {
				return
			}
			if c.Write(r.Context(), kind, data) != nil {
				return
			}
		}
	}))
	defer server.Close()
	r := newNativeHTTP("ws"+strings.TrimPrefix(server.URL, "http"), "GET", "", nil, true, time.Second, 1024, 0, "")
	deadline := time.Now().Add(2 * time.Second)
	var c *websocket.Conn
	for time.Now().Before(deadline) {
		r.mu.Lock()
		c = r.socket
		r.mu.Unlock()
		if c != nil {
			break
		}
		time.Sleep(time.Millisecond)
	}
	if c == nil {
		t.Fatal("WebSocket did not open")
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	if err := c.Write(ctx, websocket.MessageText, []byte("fixture Unicode è")); err != nil {
		t.Fatal(err)
	}
	select {
	case data := <-r.messages:
		if string(data) != "fixture Unicode è" {
			t.Fatal("message changed")
		}
		r.consumed <- struct{}{}
	case <-ctx.Done():
		t.Fatal("no WebSocket reply")
	}
	// The single reader remains alive across caller polling timeouts.
	select {
	case <-r.messages:
		t.Fatal("invented WebSocket reply")
	case <-time.After(20 * time.Millisecond):
	}
	r.fail("fixture cancellation")
	awaitNativeHTTP(t, r)
	r.transport.CloseIdleConnections()
}
