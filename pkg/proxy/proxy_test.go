package proxy

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestValidation(t *testing.T) {
	for _, raw := range []string{"", "http://192.168.178.3:3128", "http://proxy.example:8080", "http://[::1]:3128", "https://proxy.example:443", "socks5://127.0.0.1:1080"} {
		if _, err := Parse(raw); err != nil {
			t.Errorf("valid proxy rejected: %v", err)
		}
	}
	for _, raw := range []string{"ftp://host:3128", "http://user:secret@host:3128", "http://host", "http://host:0", "http://host:65536", "http://host:abc", "http://host:3128/", "http://host:3128?x=1"} {
		if _, err := Parse(raw); err == nil {
			t.Error("invalid proxy accepted")
		}
	}
}

func proxyServer(t *testing.T, handle func(net.Conn)) string {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	go func() {
		c, err := l.Accept()
		if err == nil {
			defer c.Close()
			handle(c)
		}
	}()
	return "http://" + l.Addr().String()
}

func TestTunnelRetainsBufferedBytes(t *testing.T) {
	request := make(chan string, 1)
	raw := proxyServer(t, func(c net.Conn) {
		r, err := http.ReadRequest(bufio.NewReader(c))
		if err != nil {
			return
		}
		request <- r.Method + " " + r.Host
		fmt.Fprint(c, "HTTP/1.1 200 Connection established\r\n\r\nHELLO")
		io.Copy(c, c)
	})
	c, err := Dial(context.Background(), "tcp", "not-resolvable.invalid:443", raw, (&net.Dialer{}).DialContext)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(time.Second))
	b := make([]byte, 5)
	if _, err = io.ReadFull(c, b); err != nil || string(b) != "HELLO" {
		t.Fatalf("lost buffered data: %q %v", b, err)
	}
	if got := <-request; got != "CONNECT not-resolvable.invalid:443" {
		t.Fatal(got)
	}
}

func TestDialURLDefaultPortsAndFailClosed(t *testing.T) {
	request := make(chan string, 1)
	raw := proxyServer(t, func(c net.Conn) {
		r, err := http.ReadRequest(bufio.NewReader(c))
		if err != nil {
			return
		}
		request <- r.Method + " " + r.Host
		fmt.Fprint(c, "HTTP/1.1 200 Connection established\r\n\r\nWSS")
	})
	cfg := Config{URL: raw}
	c, err := cfg.DialURL(context.Background(), "wss://relay.invalid/nostr", (&net.Dialer{}).DialContext)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	if got := <-request; got != "CONNECT relay.invalid:443" {
		t.Fatalf("unexpected CONNECT target: %s", got)
	}
}

func TestRejectAndNoDirectFallback(t *testing.T) {
	for _, status := range []int{403, 407, 502} {
		t.Run(fmt.Sprint(status), func(t *testing.T) {
			raw := proxyServer(t, func(c net.Conn) {
				http.ReadRequest(bufio.NewReader(c))
				fmt.Fprintf(c, "HTTP/1.1 %d Rejected\r\nContent-Length: 0\r\n\r\n", status)
			})
			calls := 0
			c, err := Dial(context.Background(), "tcp", "destination.invalid:443", raw, func(ctx context.Context, n, a string) (net.Conn, error) {
				calls++
				if "http://"+a != raw {
					t.Error("direct fallback attempted")
				}
				return (&net.Dialer{}).DialContext(ctx, n, a)
			})
			if c != nil {
				c.Close()
				t.Fatal("rejected tunnel accepted")
			}
			if err == nil || !strings.Contains(err.Error(), fmt.Sprint(status)) || calls != 1 {
				t.Fatalf("wrong error: %v calls=%d", err, calls)
			}
		})
	}
}

func TestCancellationClosesHandshake(t *testing.T) {
	closed := make(chan struct{})
	raw := proxyServer(t, func(c net.Conn) { http.ReadRequest(bufio.NewReader(c)); io.Copy(io.Discard, c); close(closed) })
	ctx, cancel := context.WithTimeout(context.Background(), 100*time.Millisecond)
	defer cancel()
	c, err := Dial(ctx, "tcp", "destination.invalid:443", raw, (&net.Dialer{}).DialContext)
	if c != nil {
		c.Close()
	}
	if err == nil {
		t.Fatal("expected cancellation")
	}
	select {
	case <-closed:
	case <-time.After(time.Second):
		t.Fatal("handshake connection leaked")
	}
}

func TestOversizedHeaders(t *testing.T) {
	raw := proxyServer(t, func(c net.Conn) {
		http.ReadRequest(bufio.NewReader(c))
		fmt.Fprint(c, "HTTP/1.1 200 OK\r\nX: "+strings.Repeat("x", 17000)+"\r\n\r\n")
	})
	c, err := Dial(context.Background(), "tcp", "destination.invalid:443", raw, (&net.Dialer{}).DialContext)
	if c != nil {
		c.Close()
	}
	if err == nil {
		t.Fatal("oversized response accepted")
	}
}

func TestDirectUnchanged(t *testing.T) {
	called := false
	_, _ = Dial(context.Background(), "tcp", "target:443", "", func(_ context.Context, n, a string) (net.Conn, error) {
		called = n == "tcp" && a == "target:443"
		return nil, fmt.Errorf("sentinel")
	})
	if !called {
		t.Fatal("direct path changed")
	}
}
