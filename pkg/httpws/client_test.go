package httpws

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/pkg/proxy"
	"github.com/coder/websocket"
)

func TestHTTPRoutingLimitsRedirectsAndTLS(t *testing.T) {
	var target atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/redirect":
			http.Redirect(w, r, "/target", http.StatusFound)
		case "/target":
			target.Add(1)
		case "/large":
			_, _ = w.Write([]byte(strings.Repeat("x", 1024)))
		default:
			_, _ = w.Write([]byte("fixture"))
		}
	}))
	defer server.Close()

	directCfg := proxy.Config{}
	client := NewClient(Config{ProxySnapshot: &directCfg})

	for _, tc := range []struct {
		path   string
		limit  int
		status int
		failed bool
	}{
		{"/", 64, 200, false},
		{"/redirect", 1024, 302, false},
		{"/large", 64, 0, true},
	} {
		resp, err := client.Do(context.Background(), Request{
			Method:      http.MethodGet,
			URL:         server.URL + tc.path,
			Timeout:     time.Second,
			MaxResponse: tc.limit,
		})
		if (err != nil) != tc.failed {
			t.Fatalf("%s err=%v wantFailed=%v", tc.path, err, tc.failed)
		}
		if !tc.failed {
			if resp.StatusCode != tc.status {
				t.Fatalf("%s status=%d want=%d", tc.path, resp.StatusCode, tc.status)
			}
			resp.Clear()
		}
	}
	if target.Load() != 0 {
		t.Fatal("redirect forwarded request")
	}

	// A selected but unavailable proxy must fail closed and never become a direct request.
	deadProxyCfg := proxy.Config{URL: "http://127.0.0.1:1"}
	proxiedClient := NewClient(Config{ProxySnapshot: &deadProxyCfg})
	if _, err := proxiedClient.Do(context.Background(), Request{
		Method:      http.MethodGet,
		URL:         server.URL + "/target",
		Timeout:     time.Second,
		MaxResponse: 1024,
	}); err == nil || target.Load() != 0 {
		t.Fatal("failed proxy bypassed directly")
	}

	// Untrusted origin TLS certificate must be rejected even when direct.
	tlsSrv := httptest.NewTLSServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		target.Add(1)
	}))
	defer tlsSrv.Close()
	if _, err := client.Do(context.Background(), Request{
		Method:      http.MethodGet,
		URL:         tlsSrv.URL,
		Timeout:     time.Second,
		MaxResponse: 1024,
	}); err == nil || target.Load() != 0 {
		t.Fatal("untrusted origin TLS accepted")
	}
}

func TestHTTPRejectsInvalidMetadata(t *testing.T) {
	directCfg := proxy.Config{}
	client := NewClient(Config{ProxySnapshot: &directCfg})

	for _, raw := range []string{
		"http://example.invalid/",
		"https://user:password@example.invalid/",
		"https://example.invalid/#fragment",
		"file:///tmp/fixture",
	} {
		if _, err := client.Do(context.Background(), Request{
			URL:         raw,
			Timeout:     time.Second,
			MaxResponse: 1024,
		}); err == nil {
			t.Fatalf("accepted invalid fixture URL: %s", raw)
		}
	}

	for _, rawHeader := range []string{
		"X-Name: valid\nInjected: bad",
		"Host: example.invalid",
		"Proxy-Authorization: fixture",
	} {
		if _, err := client.Do(context.Background(), Request{
			URL:         "http://127.0.0.1/",
			RawHeaders:  rawHeader,
			Timeout:     time.Second,
			MaxResponse: 1024,
		}); err == nil {
			t.Fatalf("accepted invalid header: %q", rawHeader)
		}
	}
}

func TestHTTPCancellationAndBodyScrubbing(t *testing.T) {
	started := make(chan struct{})
	stopHandler := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.ReadAll(r.Body)
		close(started)
		select {
		case <-r.Context().Done():
		case <-stopHandler:
		}
	}))
	defer func() {
		close(stopHandler)
		server.CloseClientConnections()
		server.Close()
	}()

	directCfg := proxy.Config{}
	client := NewClient(Config{ProxySnapshot: &directCfg})
	ctx, cancel := context.WithCancel(context.Background())

	secretBody := []byte("sensitive-rendezvous-payload")
	done := make(chan error, 1)
	go func() {
		_, err := client.Do(ctx, Request{
			Method:      http.MethodPost,
			URL:         server.URL,
			Body:        secretBody,
			ClearBody:   true,
			Timeout:     30 * time.Second,
			MaxResponse: 1024,
		})
		done <- err
	}()

	select {
	case <-started:
	case <-time.After(2 * time.Second):
		t.Fatal("request did not start")
	}
	cancel()
	if err := <-done; err == nil {
		t.Fatal("expected cancellation error")
	}
	for _, b := range secretBody {
		if b != 0 {
			t.Fatal("ClearBody did not zero request payload")
		}
	}
}

func TestWebSocketBoundedReadPollingAndProxyTunnel(t *testing.T) {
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
	defer func() {
		server.CloseClientConnections()
		server.Close()
	}()

	// Route WebSocket through an HTTP CONNECT proxy to verify pkg/proxy integration end-to-end!
	connectHits := atomic.Int32{}
	proxyListener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer proxyListener.Close()
	go func() {
		for {
			c, err := proxyListener.Accept()
			if err != nil {
				return
			}
			go func(clientConn net.Conn) {
				defer clientConn.Close()
				req, err := http.ReadRequest(bufio.NewReader(clientConn))
				if err != nil || req.Method != http.MethodConnect {
					return
				}
				connectHits.Add(1)
				up, err := net.Dial("tcp", req.Host)
				if err != nil {
					return
				}
				defer up.Close()
				_, _ = fmt.Fprint(clientConn, "HTTP/1.1 200 Connection established\r\n\r\n")
				done := make(chan struct{})
				go func() { _, _ = io.Copy(up, clientConn); _ = up.Close(); close(done) }()
				_, _ = io.Copy(clientConn, up)
				<-done
			}(c)
		}
	}()

	pCfg := proxy.Config{URL: "http://" + proxyListener.Addr().String()}
	client := NewClient(Config{ProxySnapshot: &pCfg})

	wsURL := "ws" + strings.TrimPrefix(server.URL, "http")
	ws, err := client.DialWebSocket(context.Background(), wsURL, WSOptions{
		Timeout:    2 * time.Second,
		MaxMessage: 1024,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer ws.Close()

	if connectHits.Load() != 1 {
		t.Fatalf("expected WebSocket to tunnel via CONNECT proxy, hits=%d", connectHits.Load())
	}

	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	if err := ws.SendText(ctx, "fixture Unicode è"); err != nil {
		t.Fatal(err)
	}
	got, err := ws.ReceiveText(ctx)
	if err != nil || got != "fixture Unicode è" {
		t.Fatalf("got=%q err=%v", got, err)
	}

	// Polling timeout on ReceiveText must leave the reader alive!
	shortCtx, shortCancel := context.WithTimeout(context.Background(), 20*time.Millisecond)
	defer shortCancel()
	if _, err := ws.ReceiveText(shortCtx); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("expected DeadlineExceeded on idle poll, got %v", err)
	}

	// Verify reader still works after poll timeout!
	if err := ws.SendText(ctx, "second message"); err != nil {
		t.Fatal(err)
	}
	got, err = ws.ReceiveText(ctx)
	if err != nil || got != "second message" {
		t.Fatalf("got=%q err=%v", got, err)
	}
}

func TestWebSocketBinaryAndSubprotocol(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, err := websocket.Accept(w, r, &websocket.AcceptOptions{
			Subprotocols: []string{"mqtt"},
		})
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
	defer func() {
		server.CloseClientConnections()
		server.Close()
	}()

	directCfg := proxy.Config{}
	client := NewClient(Config{ProxySnapshot: &directCfg})
	wsURL := "ws" + strings.TrimPrefix(server.URL, "http")

	ws, err := client.DialWebSocket(context.Background(), wsURL, WSOptions{
		Subprotocols: []string{"mqtt"},
		Binary:       true,
		Timeout:      2 * time.Second,
		MaxMessage:   1024,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer ws.Close()

	if ws.Subprotocol() != "mqtt" {
		t.Fatalf("subprotocol=%q want %q", ws.Subprotocol(), "mqtt")
	}

	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	payload := []byte{0x10, 0x04, 0x00, 0xff, 0x80, 0x02}
	if err := ws.SendBinary(ctx, payload); err != nil {
		t.Fatal(err)
	}
	got, err := ws.ReceiveBinary(ctx)
	if err != nil || string(got) != string(payload) {
		t.Fatalf("got=%x err=%v", got, err)
	}
	if err := ws.SendText(ctx, "disallowed"); !errors.Is(err, ErrInvalidWSMessage) {
		t.Fatalf("expected ErrInvalidWSMessage for SendText on binary WS, got %v", err)
	}
}
