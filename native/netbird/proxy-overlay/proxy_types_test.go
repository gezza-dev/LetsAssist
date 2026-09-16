package letsassistproxy

import (
	"bufio"
	"context"
	"crypto/x509"
	"encoding/base64"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestHTTPSProxyTrustAndTunnel(t *testing.T) {
	received := make(chan string, 2)
	proxy := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		received <- r.Method + " " + r.Host + " " + r.Header.Get("Proxy-Authorization")
		c, b, e := w.(http.Hijacker).Hijack()
		if e != nil {
			return
		}
		defer c.Close()
		fmt.Fprint(b, "HTTP/1.1 200 Connection established\r\n\r\nTLS-PROXY")
		b.Flush()
		io.Copy(c, b)
	}))
	defer proxy.Close()
	unknown, unknownErr := Dial(context.Background(), "tcp", "destination.invalid:443", proxy.URL, (&net.Dialer{}).DialContext)
	if unknown != nil {
		unknown.Close()
	}
	if unknownErr == nil {
		t.Fatal("untrusted certificate accepted")
	}
	// Trust only this fixture, in this test process; never change the OS store.
	roots := x509.NewCertPool()
	roots.AddCert(proxy.Certificate())
	t.Setenv("GODEBUG", "x509usefallbackroots=1")
	x509.SetFallbackRoots(roots)
	c, e := dialAuthenticated(context.Background(), "tcp", "unresolvable.invalid:443", proxy.URL, (&net.Dialer{}).DialContext, "user", "secret")
	if e != nil {
		t.Fatal(e)
	}
	c.SetDeadline(time.Now().Add(time.Second))
	b := make([]byte, 9)
	if _, e = io.ReadFull(c, b); e != nil || string(b) != "TLS-PROXY" {
		t.Fatalf("TLS tunnel: %q %v", b, e)
	}
	c.Close()
	if got := <-received; got != "CONNECT unresolvable.invalid:443 Basic dXNlcjpzZWNyZXQ=" {
		t.Fatal(got)
	}
	// Use another certificate, absent from the test-only trust store.
	// A hostname mismatch is also a mandatory certificate rejection.
	badURL := strings.Replace(proxy.URL, "127.0.0.1", "localhost", 1)
	c, e = Dial(context.Background(), "tcp", "unresolvable.invalid:443", badURL, (&net.Dialer{}).DialContext)
	if c != nil {
		c.Close()
	}
	if e == nil {
		t.Fatal("untrusted proxy accepted")
	}
	select {
	case <-received:
		t.Fatal("credentials/request sent before TLS validation")
	default:
	}
}

func TestSOCKS5Handshake(t *testing.T) {
	for _, auth := range []bool{false, true} {
		for _, reject := range []bool{false, true} {
			t.Run(fmt.Sprintf("auth=%v/reject=%v", auth, reject), func(t *testing.T) {
				target := make(chan string, 1)
				raw := proxyServer(t, func(c net.Conn) {
					c.SetDeadline(time.Now().Add(3 * time.Second))
					h := make([]byte, 3)
					if _, e := io.ReadFull(c, h); e != nil {
						return
					}
					method := byte(0)
					if auth {
						method = 2
					}
					if h[0] != 5 || h[1] != 1 || h[2] != method {
						target <- "invalid greeting"
						return
					}
					c.Write([]byte{5, method})
					if auth {
						b := make([]byte, 2)
						io.ReadFull(c, b)
						u := make([]byte, int(b[1]))
						io.ReadFull(c, u)
						io.ReadFull(c, b[:1])
						p := make([]byte, int(b[0]))
						io.ReadFull(c, p)
						if string(u) != "user" || string(p) != "secret" {
							target <- "invalid credentials"
							return
						}
						status := byte(0)
						if reject {
							status = 1
						}
						c.Write([]byte{1, status})
						if reject {
							return
						}
					}
					h = make([]byte, 5)
					if _, e := io.ReadFull(c, h); e != nil {
						return
					}
					if h[3] != 3 {
						target <- "local DNS used"
						return
					}
					host := make([]byte, int(h[4])+2)
					io.ReadFull(c, host)
					target <- string(host[:len(host)-2])
					status := byte(0)
					if reject {
						status = 5
					}
					c.Write(append([]byte{5, status, 0, 1, 127, 0, 0, 1, 0, 80}, []byte("SOCKS")...))
					io.Copy(c, c)
				})
				user, pass := "", ""
				if auth {
					user, pass = "user", "secret"
				}
				c, e := dialAuthenticated(context.Background(), "tcp", "destination.invalid:443", strings.Replace(raw, "http://", "socks5://", 1), (&net.Dialer{}).DialContext, user, pass)
				if reject {
					if c != nil {
						c.Close()
					}
					if e == nil {
						t.Fatal("rejection ignored")
					}
					return
				}
				if e != nil {
					t.Fatal(e)
				}
				defer c.Close()
				c.SetDeadline(time.Now().Add(time.Second))
				b := make([]byte, 5)
				_, e = io.ReadFull(c, b)
				if e != nil || string(b) != "SOCKS" {
					t.Fatalf("%q %v", b, e)
				}
				if got := <-target; got != "destination.invalid" {
					t.Fatal(got)
				}
			})
		}
	}
}

func TestLocalAdapterHTTPAuthAndClose(t *testing.T) {
	origin := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Proxy-Authorization") != "" {
			t.Error("proxy secret leaked to origin")
		}
		fmt.Fprint(w, "OK")
	}))
	defer origin.Close()
	a, e := newLocalAdapter(func(ctx context.Context, n, d string) (net.Conn, error) {
		if d != "origin.invalid:80" {
			return nil, fmt.Errorf("unexpected destination")
		}
		return (&net.Dialer{}).DialContext(ctx, n, strings.TrimPrefix(origin.URL, "http://"))
	})
	if e != nil {
		t.Fatal(e)
	}
	defer a.Close()
	u, _ := url.Parse(fmt.Sprintf("http://127.0.0.1:%d", a.Port()))
	tr := &http.Transport{Proxy: http.ProxyURL(u)}
	defer tr.CloseIdleConnections()
	client := &http.Client{Transport: tr, Timeout: time.Second}
	r, e := client.Get("http://origin.invalid/")
	if e != nil {
		t.Fatal(e)
	}
	r.Body.Close()
	if r.StatusCode != 407 {
		t.Fatal("anonymous local access permitted")
	}
	u.User = url.UserPassword("letsassist", a.Token())
	r, e = client.Get("http://origin.invalid/")
	if e != nil {
		t.Fatal(e)
	}
	b, _ := io.ReadAll(r.Body)
	r.Body.Close()
	if string(b) != "OK" {
		t.Fatalf("HTTP forwarding: %d %s", r.StatusCode, b)
	}
	a.Close()
	if _, e = client.Get("http://origin.invalid/"); e == nil {
		t.Fatal("adapter remained open")
	}
}

func TestLocalAdapterTunnelClose(t *testing.T) {
	a, e := newLocalAdapter(func(ctx context.Context, n, d string) (net.Conn, error) {
		c, s := net.Pipe()
		go func() { defer s.Close(); io.Copy(s, s) }()
		return c, nil
	})
	if e != nil {
		t.Fatal(e)
	}
	defer a.Close()
	c, e := net.Dial("tcp", fmt.Sprintf("127.0.0.1:%d", a.Port()))
	if e != nil {
		t.Fatal(e)
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(3 * time.Second))
	auth := base64.StdEncoding.EncodeToString([]byte("letsassist:" + a.Token()))
	fmt.Fprintf(c, "CONNECT target.invalid:443 HTTP/1.1\r\nHost: target.invalid:443\r\nProxy-Authorization: Basic %s\r\n\r\nEARLY", auth)
	reader := bufio.NewReader(c)
	r, e := http.ReadResponse(reader, &http.Request{Method: "CONNECT"})
	if e != nil || r.StatusCode != 200 {
		t.Fatalf("CONNECT: %v", e)
	}
	b := make([]byte, 5)
	_, e = io.ReadFull(reader, b)
	if e != nil || string(b) != "EARLY" {
		t.Fatalf("buffered tunnel: %q %v", b, e)
	}
	done := make(chan struct{})
	go func() { a.Close(); close(done) }()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("active tunnel prevented shutdown")
	}
}
