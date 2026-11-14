package proxy

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// LocalAdapter provides a private, token-authenticated loopback HTTP/CONNECT proxy
// on 127.0.0.1. It never dials an origin directly: all upstream connections go
// through the configured HTTP, HTTPS, or SOCKS5 proxy.
type LocalAdapter struct {
	target      atomic.Pointer[url.URL] // Optional bound reverse endpoint; nil for CONNECT adapters.
	listener    net.Listener
	server      *http.Server
	transport   *http.Transport
	cancel      context.CancelFunc
	mu          sync.Mutex
	connections map[net.Conn]bool
	closed      bool
	wg          sync.WaitGroup
	token       string
	dial        DialFunc
	ctx         context.Context
}

// NewLocalAdapter starts a loopback adapter backed by a manual HTTPS or SOCKS5 proxy.
func NewLocalAdapter() (*LocalAdapter, error) {
	cfg := currentConfig()
	if err := cfg.ValidateConfiguration(); err != nil {
		return nil, err
	}
	p, err := Parse(cfg.URL)
	if err != nil {
		return nil, err
	}
	if cfg.PAC != "" || p == nil || (p.Scheme != "https" && p.Scheme != "socks5") {
		return nil, fmt.Errorf("internal adapter requires a manual HTTPS or SOCKS5 proxy")
	}
	return newLocalAdapter(func(ctx context.Context, n, a string) (net.Conn, error) {
		return cfg.DialContext(ctx, n, a, (&net.Dialer{}).DialContext)
	})
}

// NewTailcatAdapter tunnels TCP 443 through the selected HTTP, HTTPS, or
// SOCKS5 proxy (including PAC/WPAD). An empty/PAC DIRECT route is a hard failure.
func NewTailcatAdapter() (*LocalAdapter, error) {
	return NewTailcatAdapterWithConfig(currentConfig())
}

// NewTailcatAdapterWithConfig creates a Tailcat TCP 443 tunnel adapter from an explicit Config snapshot.
func NewTailcatAdapterWithConfig(cfg Config) (*LocalAdapter, error) {
	if err := cfg.ValidateConfiguration(); err != nil {
		return nil, err
	}
	if !cfg.Configured() {
		return nil, errors.New("Tailcat proxy configuration is missing")
	}
	return newLocalAdapter(func(ctx context.Context, network, address string) (net.Conn, error) {
		host, port, err := net.SplitHostPort(address)
		if err != nil || host == "" || port != "443" {
			return nil, errors.New("Tailcat proxy requires a TCP 443 destination")
		}
		proxy, err := cfg.resolve(ctx, "https://"+address+"/")
		if err != nil {
			return nil, err
		}
		if proxy == nil {
			return nil, errors.New("Tailcat requires a proxy for this destination")
		}
		user, password, err := cfg.credentialsFor(proxy)
		if err != nil {
			return nil, err
		}
		return cfg.dialAuthenticated(ctx, network, address, proxy.String(), (&net.Dialer{}).DialContext, user, password)
	})
}

func newLocalAdapter(dial DialFunc) (*LocalAdapter, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return nil, err
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	a := &LocalAdapter{
		listener:    listener,
		cancel:      cancel,
		connections: map[net.Conn]bool{},
		token:       base64.RawURLEncoding.EncodeToString(b),
		dial:        dial,
		ctx:         ctx,
	}
	a.transport = &http.Transport{
		Proxy:                 nil,
		DialContext:           dial,
		ResponseHeaderTimeout: 15 * time.Second,
		IdleConnTimeout:       30 * time.Second,
		MaxConnsPerHost:       16,
		MaxIdleConns:          8,
		DisableCompression:    true,
	}
	a.server = &http.Server{
		Handler:           a,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       30 * time.Second,
		MaxHeaderBytes:    16384,
		BaseContext:       func(net.Listener) context.Context { return ctx },
		ConnState: func(c net.Conn, s http.ConnState) {
			if s == http.StateNew {
				a.track(c)
			}
			if s == http.StateClosed {
				a.untrack(c)
			}
		},
	}
	a.wg.Add(1)
	go func() { defer a.wg.Done(); _ = a.server.Serve(listener) }()
	return a, nil
}

func (a *LocalAdapter) Port() int      { return a.listener.Addr().(*net.TCPAddr).Port }
func (a *LocalAdapter) Token() string  { return a.token }
func (a *LocalAdapter) Addr() string   { return fmt.Sprintf("127.0.0.1:%d", a.Port()) }
func (a *LocalAdapter) ProxyURL() *url.URL {
	return &url.URL{
		Scheme: "http",
		Host:   a.Addr(),
		User:   url.UserPassword("letsassist", a.token),
	}
}

func (a *LocalAdapter) track(c net.Conn) bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.closed {
		c.Close()
		return false
	}
	a.connections[c] = true
	return true
}

func (a *LocalAdapter) untrack(c net.Conn) {
	a.mu.Lock()
	delete(a.connections, c)
	a.mu.Unlock()
}

func (a *LocalAdapter) Close() {
	a.mu.Lock()
	if a.closed {
		a.mu.Unlock()
		return
	}
	a.closed = true
	a.mu.Unlock()
	a.cancel()
	_ = a.server.Close()
	a.transport.CloseIdleConnections()
	a.mu.Lock()
	for c := range a.connections {
		_ = c.Close()
	}
	a.mu.Unlock()
	a.wg.Wait()
}

func (a *LocalAdapter) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	a.mu.Lock()
	if a.closed {
		a.mu.Unlock()
		return
	}
	a.wg.Add(1)
	a.mu.Unlock()
	defer a.wg.Done()

	expected := "Basic " + base64.StdEncoding.EncodeToString([]byte("letsassist:"+a.token))
	target := a.target.Load()
	reverse := target != nil && !r.URL.IsAbs() && r.URL.Host == "" && r.URL.Path == "/" && r.URL.RawQuery == "" && r.Method != "CONNECT"
	authorized := subtle.ConstantTimeCompare([]byte(r.Header.Get("Proxy-Authorization")), []byte(expected)) == 1
	if reverse {
		authorized = subtle.ConstantTimeCompare([]byte(r.Header.Get("X-LetsAssist-Adapter-Token")), []byte(a.token)) == 1
	}
	if !authorized {
		w.Header().Set("Proxy-Authenticate", `Basic realm="LetsAssist local adapter"`)
		w.WriteHeader(407)
		return
	}
	if r.Method == "CONNECT" {
		a.tunnel(w, r)
		return
	}
	if !reverse && (r.URL.Scheme != "http" || r.URL.Host == "" || r.URL.User != nil) {
		http.Error(w, "Invalid proxy request", 400)
		return
	}
	req := r.Clone(r.Context())
	if reverse {
		fixed := *target
		req.URL = &fixed
		req.Host = fixed.Host
	}
	req.Header.Del("X-LetsAssist-Adapter-Token")
	req.RequestURI = ""
	req.Close = false
	stripHopHeaders(req.Header)
	upgrade := strings.EqualFold(r.Header.Get("Upgrade"), "websocket")
	if upgrade {
		req.Header.Set("Connection", "Upgrade")
		req.Header.Set("Upgrade", "websocket")
	}
	response, err := a.transport.RoundTrip(req)
	if err != nil {
		a.failure(w, err)
		return
	}
	defer response.Body.Close()
	if upgrade && response.StatusCode == http.StatusSwitchingProtocols {
		upstream, ok := response.Body.(io.ReadWriteCloser)
		if !ok {
			a.failure(w, errors.New("invalid upgrade"))
			return
		}
		client, buffer, err := w.(http.Hijacker).Hijack()
		if err != nil {
			return
		}
		defer client.Close()
		defer a.untrack(client)
		_ = client.SetDeadline(time.Time{})
		fmt.Fprint(buffer, "HTTP/1.1 101 Switching Protocols\r\n")
		stripHopHeaders(response.Header)
		response.Header.Set("Connection", "Upgrade")
		response.Header.Set("Upgrade", "websocket")
		_ = response.Header.Write(buffer)
		fmt.Fprint(buffer, "\r\n")
		if buffer.Flush() != nil {
			return
		}
		done := make(chan struct{})
		go func() { _, _ = io.Copy(upstream, buffer); _ = upstream.Close(); _ = client.Close(); close(done) }()
		_, _ = io.Copy(client, upstream)
		_ = upstream.Close()
		_ = client.Close()
		<-done
		return
	}
	stripHopHeaders(response.Header)
	for k, vs := range response.Header {
		for _, v := range vs {
			w.Header().Add(k, v)
		}
	}
	w.WriteHeader(response.StatusCode)
	_, _ = io.Copy(w, response.Body)
}

func stripHopHeaders(h http.Header) {
	for _, v := range h.Values("Connection") {
		for _, k := range strings.Split(v, ",") {
			h.Del(strings.TrimSpace(k))
		}
	}
	for _, k := range []string{"Connection", "Proxy-Connection", "Proxy-Authorization", "Proxy-Authenticate", "Keep-Alive", "TE", "Trailer", "Transfer-Encoding", "Upgrade"} {
		h.Del(k)
	}
}

func (a *LocalAdapter) failure(w http.ResponseWriter, err error) {
	code := 502
	message := "Proxy connection failed. Check the proxy address, availability and TLS certificate."
	if errors.Is(err, ErrProxyAuthentication) {
		code = 407
		message = "Proxy authentication failed. Check the username and password."
	}
	// Fixed diagnostic strings, never upstream headers, URLs or credentials.
	w.Header().Set("X-LetsAssist-Proxy-Error", message)
	http.Error(w, message, code)
}

func (a *LocalAdapter) tunnel(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	upstream, err := a.dial(ctx, "tcp", r.Host)
	if err != nil {
		a.failure(w, err)
		return
	}
	defer upstream.Close()
	if !a.track(upstream) {
		return
	}
	defer a.untrack(upstream)
	client, buffer, err := w.(http.Hijacker).Hijack()
	if err != nil {
		return
	}
	defer client.Close()
	defer a.untrack(client)
	_ = client.SetDeadline(time.Time{})
	if _, err = buffer.WriteString("HTTP/1.1 200 Connection established\r\n\r\n"); err != nil {
		return
	}
	if err = buffer.Flush(); err != nil {
		return
	}
	done := make(chan struct{})
	go func() { _, _ = io.Copy(upstream, buffer); _ = upstream.Close(); _ = client.Close(); close(done) }()
	_, _ = io.Copy(client, upstream)
	_ = upstream.Close()
	_ = client.Close()
	<-done
}
