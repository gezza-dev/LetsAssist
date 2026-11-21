// Package httpws provides LetsAssist's unified cross-platform HTTP and WebSocket
// transport (Linux, macOS, Windows) with fail-closed proxy routing via pkg/proxy,
// strict TLS verification, redirect blocking, header validation, and bounded payloads.
package httpws

import (
	"bytes"
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/LetsAssistProject/letsassist/pkg/proxy"
	"golang.org/x/net/http/httpguts"
)

const (
	// MaxPayloadLimit is the hard upper bound (16 MiB) for HTTP responses and WebSocket frames.
	MaxPayloadLimit = 16 * 1024 * 1024
	// DefaultPayloadLimit is the default response/message cap (1 MiB) when not specified.
	DefaultPayloadLimit = 1024 * 1024
	// DefaultTimeout is the default per-request / handshake timeout.
	DefaultTimeout = 15 * time.Second
)

var (
	ErrInvalidRequest     = errors.New("invalid transport request")
	ErrInsecureURL        = errors.New("insecure or unsupported transport URL")
	ErrInvalidHeader      = errors.New("invalid HTTP header")
	ErrReservedHeader     = errors.New("reserved HTTP header")
	ErrResponseTooLarge   = errors.New("HTTP response exceeds size limit")
	ErrInvalidWSMessage   = errors.New("invalid or oversized WebSocket message")
)

// Config customizes an httpws Client.
type Config struct {
	// ProxySnapshot overrides process-wide proxy.CurrentConfig() when non-nil.
	ProxySnapshot *proxy.Config
	// TLSRootCAs overrides system RootCAs ONLY for unit testing (never in production).
	TLSRootCAs *tls.Config
	// DefaultTimeout sets the fallback request/handshake timeout when Request.Timeout <= 0.
	DefaultTimeout time.Duration
}

// Client executes hardened HTTP requests and opens WebSocket connections over pkg/proxy.
type Client struct {
	cfg Config
}

// NewClient constructs a cross-platform HTTP/WebSocket client.
func NewClient(cfg ...Config) *Client {
	var c Config
	if len(cfg) > 0 {
		c = cfg[0]
	}
	if c.DefaultTimeout <= 0 {
		c.DefaultTimeout = DefaultTimeout
	}
	return &Client{cfg: c}
}

func (c *Client) activeProxyConfig() proxy.Config {
	if c.cfg.ProxySnapshot != nil {
		return *c.cfg.ProxySnapshot
	}
	return proxy.CurrentConfig()
}

// Request describes a bounded HTTP request.
type Request struct {
	Method      string
	URL         string
	Headers     map[string]string
	RawHeaders  string // Optional CRLF-delimited headers for legacy parity.
	Body        []byte // Zeroed automatically after Do returns when ClearBody is true.
	ClearBody   bool
	Timeout     time.Duration
	MaxResponse int
}

// Response holds a completed bounded HTTP response.
type Response struct {
	StatusCode int
	Header     http.Header
	Body       []byte
}

// Clear zeroes sensitive response bytes in memory.
func (r *Response) Clear() {
	if r != nil {
		clear(r.Body)
	}
}

func validateURLAndHeaders(rawURL string, ws bool, headers map[string]string, rawHeaders string, limit int, payloadLen int, timeout time.Duration) (*url.URL, http.Header, error) {
	if limit <= 0 {
		limit = DefaultPayloadLimit
	}
	u, err := url.Parse(rawURL)
	if err != nil || u.Hostname() == "" || u.User != nil || strings.Contains(rawURL, "#") ||
		limit < 1 || limit > MaxPayloadLimit || payloadLen > limit || timeout <= 0 {
		return nil, nil, ErrInvalidRequest
	}
	ip := net.ParseIP(u.Hostname())
	secure := u.Scheme == "https"
	plain := u.Scheme == "http" && ip != nil && ip.IsLoopback()
	if ws {
		secure = u.Scheme == "wss"
		plain = u.Scheme == "ws" && ip != nil && ip.IsLoopback()
	}
	if !secure && !plain {
		return nil, nil, ErrInsecureURL
	}

	hdr := make(http.Header)
	addHeader := func(name, value string) error {
		if !httpguts.ValidHeaderFieldName(name) || !httpguts.ValidHeaderFieldValue(value) {
			return ErrInvalidHeader
		}
		switch strings.ToLower(name) {
		case "host", "content-length", "proxy-authorization", "connection", "upgrade":
			return ErrReservedHeader
		}
		hdr.Add(name, strings.TrimSpace(value))
		return nil
	}

	for k, v := range headers {
		if err := addHeader(k, v); err != nil {
			return nil, nil, err
		}
	}
	if rawHeaders != "" {
		for _, line := range strings.Split(rawHeaders, "\r\n") {
			if line == "" {
				continue
			}
			name, value, ok := strings.Cut(line, ":")
			if !ok {
				return nil, nil, ErrInvalidHeader
			}
			if err := addHeader(name, value); err != nil {
				return nil, nil, err
			}
		}
	}
	return u, hdr, nil
}

func (c *Client) buildHTTPClient(target *url.URL, ws bool, timeout time.Duration) (*http.Client, *http.Transport, error) {
	pCfg := c.activeProxyConfig()
	if err := pCfg.ValidateConfiguration(); err != nil {
		return nil, nil, err
	}
	dialer := &net.Dialer{
		Timeout:   timeout,
		KeepAlive: 30 * time.Second,
	}
	var tlsCfg *tls.Config
	if c.cfg.TLSRootCAs != nil {
		tlsCfg = c.cfg.TLSRootCAs.Clone()
	} else {
		tlsCfg = &tls.Config{MinVersion: tls.VersionTLS12}
	}

	rawTarget := target.String()
	transport := &http.Transport{
		Proxy:                  nil,
		DisableCompression:     true,
		ForceAttemptHTTP2:      false,
		TLSClientConfig:        tlsCfg,
		TLSHandshakeTimeout:    timeout,
		ResponseHeaderTimeout:  timeout,
		IdleConnTimeout:        30 * time.Second,
		MaxResponseHeaderBytes: 64 * 1024,
		DialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
			if !pCfg.Configured() {
				return dialer.DialContext(ctx, network, addr)
			}
			return pCfg.DialURL(ctx, rawTarget, dialer.DialContext)
		},
	}

	// For plain loopback HTTP (non-WebSocket) with an explicit HTTP proxy,
	// allow standard HTTP proxy absolute-URI forwarding if resolved scheme is http.
	if !ws && target.Scheme == "http" && pCfg.Configured() {
		req := &http.Request{Method: http.MethodGet, URL: target}
		resolved, err := pCfg.Proxy(req)
		if err != nil {
			return nil, nil, err
		}
		if resolved != nil && resolved.Scheme == "http" {
			transport.Proxy = http.ProxyURL(resolved)
			transport.DialContext = dialer.DialContext
		}
	}

	httpClient := &http.Client{
		Transport: transport,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	return httpClient, transport, nil
}

// Do executes a bounded HTTP request and returns the full response without following redirects.
func (c *Client) Do(ctx context.Context, req Request) (*Response, error) {
	if req.ClearBody {
		defer clear(req.Body)
	}
	timeout := req.Timeout
	if timeout <= 0 {
		timeout = c.cfg.DefaultTimeout
	}
	limit := req.MaxResponse
	if limit <= 0 {
		limit = DefaultPayloadLimit
	}
	method := req.Method
	if method == "" {
		method = http.MethodGet
	}

	u, hdr, err := validateURLAndHeaders(req.URL, false, req.Headers, req.RawHeaders, limit, len(req.Body), timeout)
	if err != nil {
		return nil, err
	}

	httpClient, transport, err := c.buildHTTPClient(u, false, timeout)
	if err != nil {
		return nil, err
	}
	defer transport.CloseIdleConnections()

	var bodyReader io.Reader
	if len(req.Body) > 0 {
		payloadCopy := bytes.Clone(req.Body)
		defer clear(payloadCopy)
		bodyReader = bytes.NewReader(payloadCopy)
	}

	opCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()

	httpReq, err := http.NewRequestWithContext(opCtx, method, req.URL, bodyReader)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrInvalidRequest, err)
	}
	httpReq.Header = hdr

	resp, err := httpClient.Do(httpReq)
	if err != nil {
		return nil, fmt.Errorf("HTTP request failed: %w", err)
	}
	defer resp.Body.Close()

	data, err := io.ReadAll(io.LimitReader(resp.Body, int64(limit)+1))
	if err != nil {
		clear(data)
		return nil, fmt.Errorf("HTTP response read failed: %w", err)
	}
	if len(data) > limit {
		clear(data)
		return nil, ErrResponseTooLarge
	}

	return &Response{
		StatusCode: resp.StatusCode,
		Header:     resp.Header.Clone(),
		Body:       data,
	}, nil
}
