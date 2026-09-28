// Package letsassistproxy supplies the explicit, process-scoped laboratory proxy.
// An empty LETSASSIST_HTTP_PROXY preserves NetBird's original direct behavior.
package letsassistproxy

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"sync/atomic"
	"time"
)

type proxyConfig struct {
	URL               string
	PAC               string
	Error             string
	User              string
	CredentialScope   string
	PasswordProtected string
	SkipTLSVerify     bool
	password          string
	credentialError   error
}

var startupConfig = func() proxyConfig {
	c := proxyConfig{URL: os.Getenv("LETSASSIST_HTTP_PROXY"), PAC: os.Getenv("LETSASSIST_PAC_URL"), Error: os.Getenv("LETSASSIST_PROXY_ERROR"), User: os.Getenv("LETSASSIST_PROXY_USERNAME"), SkipTLSVerify: os.Getenv("LETSASSIST_PROXY_SKIP_TLS_VERIFY") == "1"}
	c.PasswordProtected = os.Getenv("LETSASSIST_PROXY_PASSWORD_PROTECTED")
	c.CredentialScope = os.Getenv("LETSASSIST_PROXY_CREDENTIAL_SCOPE")
	return c
}()
var liveConfig atomic.Pointer[proxyConfig]

func currentConfig() proxyConfig {
	if p := liveConfig.Load(); p != nil {
		return *p
	}
	return startupConfig
}

// Configurations are immutable after publication; in-flight handshakes and
// existing loopback adapters retain their own snapshot.
func Configure(raw string) error {
	var c proxyConfig
	if err := json.Unmarshal([]byte(raw), &c); err != nil {
		return fmt.Errorf("invalid proxy configuration")
	}
	if err := c.ValidateConfiguration(); err != nil {
		return err
	}
	liveConfig.Store(&c)
	return nil
}

var errWPADNotFound = errors.New("WPAD configuration not found")

func (cfg proxyConfig) Configured() bool { return cfg.URL != "" || cfg.PAC != "" }

// Parse rejects credentials and unsupported forms without exposing input in errors.
func Parse(raw string) (*url.URL, error) {
	if raw == "" {
		return nil, nil
	}
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https" && u.Scheme != "socks5") || u.User != nil || u.RawQuery != "" || u.Fragment != "" || u.Path != "" || u.Opaque != "" {
		return nil, fmt.Errorf("proxy must use http, https or socks5 with host:port and no embedded credentials")
	}
	host, port, err := net.SplitHostPort(u.Host)
	n, e := strconv.Atoi(port)
	if err != nil || e != nil || host == "" || n < 1 || n > 65535 || strings.ContainsAny(host, " \t\r\n") {
		return nil, fmt.Errorf("proxy requires a host and port in range 1..65535")
	}
	return u, nil
}

func (cfg proxyConfig) Proxy(r *http.Request) (*url.URL, error) {
	if r == nil || r.URL == nil {
		return nil, fmt.Errorf("proxy resolution requires a destination")
	}
	p, err := cfg.resolve(r.Context(), r.URL.String())
	if err != nil {
		return nil, err
	}
	user, password, err := cfg.credentialsFor(p)
	if err != nil {
		return nil, err
	}
	if p != nil && user != "" {
		p.User = url.UserPassword(user, password)
	}
	return p, nil
}

// Opening the bridge validates configuration without a network request.
func (cfg proxyConfig) ValidateConfiguration() error {
	if err := cfg.validateCredentials(); err != nil {
		return err
	}
	if cfg.Error != "" {
		return fmt.Errorf("proxy settings require attention: %s", cfg.Error)
	}
	if cfg.PAC == "wpad" {
		_, err := Parse(cfg.URL)
		return err
	}
	if cfg.PAC != "" {
		p, err := url.Parse(cfg.PAC)
		if err != nil || (p.Scheme != "http" && p.Scheme != "https") || p.Host == "" || p.User != nil || p.Fragment != "" {
			return fmt.Errorf("invalid HTTP/HTTPS PAC address")
		}
		return nil
	}
	_, err := Parse(cfg.URL)
	return err
}

func (cfg proxyConfig) resolve(ctx context.Context, target string) (*url.URL, error) {
	if err := cfg.ValidateConfiguration(); err != nil {
		return nil, err
	}
	if cfg.PAC == "" {
		return Parse(cfg.URL)
	}
	raw, err := resolvePAC(ctx, cfg.PAC, target)
	if cfg.PAC == "wpad" && errors.Is(err, errWPADNotFound) {
		return Parse(cfg.URL)
	}
	if err != nil {
		return nil, err
	}
	return Parse(raw)
}

type DialFunc func(context.Context, string, string) (net.Conn, error)
type bufferedConn struct {
	net.Conn
	reader *bufio.Reader
}

func (c *bufferedConn) Read(p []byte) (int, error) { return c.reader.Read(p) }

func (cfg proxyConfig) DialContext(ctx context.Context, network, address string, direct DialFunc) (net.Conn, error) {
	// gRPC is TLS here. Preserve its authority, including the port, for PAC.
	proxy, err := cfg.resolve(ctx, "https://"+address+"/")
	if err != nil {
		return nil, err
	}
	raw := ""
	if proxy != nil {
		raw = proxy.String()
	}
	user, password, err := cfg.credentialsFor(proxy)
	if err != nil {
		return nil, err
	}
	return cfg.dialAuthenticated(ctx, network, address, raw, direct, user, password)
}

// Dial uses CONNECT only for the transport establishment; TLS remains with gRPC.
func (cfg proxyConfig) Dial(ctx context.Context, network, address, raw string, direct DialFunc) (net.Conn, error) {
	return cfg.dialAuthenticated(ctx, network, address, raw, direct, "", "")
}

func (cfg proxyConfig) dialAuthenticated(ctx context.Context, network, address, raw string, direct DialFunc, user, password string) (net.Conn, error) {
	proxy, err := Parse(raw)
	if err != nil {
		return nil, err
	}
	if proxy == nil {
		return direct(ctx, network, address)
	}
	if strings.ContainsAny(address, "\r\n \t") {
		return nil, fmt.Errorf("invalid CONNECT destination")
	}
	if _, _, err := net.SplitHostPort(address); err != nil {
		return nil, fmt.Errorf("invalid CONNECT destination")
	}
	handshakeCtx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	conn, err := direct(handshakeCtx, "tcp", proxy.Host)
	if err != nil {
		return nil, fmt.Errorf("proxy TCP connection: %w", err)
	}
	succeeded := false
	defer func() {
		if !succeeded {
			conn.Close()
		}
	}()
	deadline, _ := handshakeCtx.Deadline()
	if err := conn.SetDeadline(deadline); err != nil {
		return nil, err
	}
	closed := make(chan struct{})
	rawConn := conn
	stop := context.AfterFunc(handshakeCtx, func() { rawConn.Close(); close(closed) })
	stopped := false
	defer func() {
		if !stopped && !stop() {
			<-closed
		}
	}()
	if proxy.Scheme == "https" {
		secured := tls.Client(conn, &tls.Config{ServerName: proxy.Hostname(), MinVersion: tls.VersionTLS12, InsecureSkipVerify: cfg.SkipTLSVerify}) // Explicit user preference, proxy TLS only.

		if err := secured.HandshakeContext(handshakeCtx); err != nil {
			return nil, fmt.Errorf("HTTPS proxy TLS verification/handshake failed: %w", err)
		}
		conn = secured
	}
	if proxy.Scheme == "socks5" {
		if err := socksConnect(conn, address, user, password); err != nil {
			return nil, err
		}
	} else {
		auth := ""
		if user != "" {
			auth = "Proxy-Authorization: Basic " + base64.StdEncoding.EncodeToString([]byte(user+":"+password)) + "\r\n"
		}
		if _, err = fmt.Fprintf(conn, "CONNECT %s HTTP/1.1\r\nHost: %s\r\n%s\r\n", address, address, auth); err != nil {
			return nil, err
		}
		reader := bufio.NewReader(conn)
		var header strings.Builder
		for header.Len() < 16384 {
			b, err := reader.ReadByte()
			if err != nil {
				return nil, fmt.Errorf("proxy CONNECT response: %w", err)
			}
			header.WriteByte(b)
			if strings.HasSuffix(header.String(), "\r\n\r\n") {
				break
			}
		}
		if !strings.HasSuffix(header.String(), "\r\n\r\n") {
			return nil, fmt.Errorf("proxy CONNECT headers too large")
		}
		response, err := http.ReadResponse(bufio.NewReader(strings.NewReader(header.String())), &http.Request{Method: "CONNECT"})
		if err != nil {
			return nil, fmt.Errorf("invalid proxy CONNECT response")
		}
		if response.StatusCode == 407 {
			return nil, ErrProxyAuthentication
		}
		if response.StatusCode != 200 {
			return nil, fmt.Errorf("proxy CONNECT rejected: HTTP %d", response.StatusCode)
		}
		conn = &bufferedConn{Conn: conn, reader: reader}
	}
	stopped = true
	if !stop() {
		<-closed
		return nil, handshakeCtx.Err()
	}
	if err := handshakeCtx.Err(); err != nil {
		return nil, err
	}
	if err := conn.SetDeadline(time.Time{}); err != nil {
		return nil, err
	}
	succeeded = true
	return conn, nil
}

// Resolve the destination before loading any credential. DIRECT and a different
// PAC authority must neither decrypt the saved password nor send it elsewhere.
func (cfg proxyConfig) credentialsFor(proxy *url.URL) (string, string, error) {
	if proxy == nil || cfg.User == "" || (cfg.CredentialScope != "" && !strings.EqualFold(proxy.String(), cfg.CredentialScope)) {
		return "", "", nil
	}
	if cfg.PasswordProtected != "" {
		var err error
		cfg.password, err = loadPassword(cfg.PasswordProtected)
		if err != nil {
			return "", "", err
		}
		cfg.PasswordProtected = ""
	}
	// Validate against the actual proxy (PAC may select SOCKS5).
	cfg.URL = proxy.String()
	cfg.PAC = ""
	if err := cfg.validateCredentials(); err != nil {
		return "", "", err
	}
	return cfg.User, cfg.password, nil
}

func (cfg proxyConfig) validateCredentials() error {
	if cfg.credentialError != nil {
		return cfg.credentialError
	}
	if cfg.User == "" && cfg.password == "" && cfg.PasswordProtected == "" {
		return nil
	}
	if cfg.CredentialScope != "" {
		if _, err := Parse(cfg.CredentialScope); err != nil {
			return err
		}
	} else if cfg.PAC != "" || cfg.URL == "" {
		return fmt.Errorf("proxy authentication requires a manual proxy")
	}
	if cfg.User == "" || (cfg.password == "" && cfg.PasswordProtected == "") || len(cfg.User) > 1024 || len(cfg.password) > 4096 || len(cfg.PasswordProtected) > 11000 {
		return fmt.Errorf("invalid proxy credentials")
	}
	if strings.HasPrefix(cfg.URL, "socks5://") && (len(cfg.User) > 255 || len(cfg.password) > 255) {
		return fmt.Errorf("SOCKS5 credentials exceed 255 bytes")
	}
	for _, c := range cfg.User {
		if c < 32 || c > 126 || c == ':' {
			return fmt.Errorf("invalid proxy username")
		}
	}
	for _, c := range cfg.password {
		if c < 32 || c > 126 {
			return fmt.Errorf("invalid proxy password")
		}
	}
	return nil
}

func Configured() bool                        { return currentConfig().Configured() }
func Proxy(r *http.Request) (*url.URL, error) { return currentConfig().Proxy(r) }
func ValidateConfiguration() error            { return currentConfig().ValidateConfiguration() }
func resolve(ctx context.Context, target string) (*url.URL, error) {
	return currentConfig().resolve(ctx, target)
}
func DialContext(ctx context.Context, network, address string, direct DialFunc) (net.Conn, error) {
	return currentConfig().DialContext(ctx, network, address, direct)
}
func Dial(ctx context.Context, network, address, raw string, direct DialFunc) (net.Conn, error) {
	return currentConfig().Dial(ctx, network, address, raw, direct)
}
func dialAuthenticated(ctx context.Context, network, address, raw string, direct DialFunc, user, password string) (net.Conn, error) {
	return currentConfig().dialAuthenticated(ctx, network, address, raw, direct, user, password)
}
func validateCredentials() error { return currentConfig().validateCredentials() }
