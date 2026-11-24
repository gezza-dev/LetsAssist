// Package proxy supplies explicit, fail-closed HTTP, HTTPS, SOCKS5, and
// PAC/WPAD proxy resolution, credential protection, and authenticated local
// adapters for LetsAssist transports (Rendezvous HTTP/WS and Tailcat DERP).
package proxy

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
	"net/netip"
	"net/url"
	"os"
	"strconv"
	"strings"
	"sync/atomic"
	"time"
)

// Config represents an immutable snapshot of the active proxy configuration.
type Config struct {
	systemDirect      bool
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

type proxyConfig = Config

var startupConfig = func() Config {
	c := Config{
		URL:               os.Getenv("LETSASSIST_HTTP_PROXY"),
		PAC:               os.Getenv("LETSASSIST_PAC_URL"),
		Error:             os.Getenv("LETSASSIST_PROXY_ERROR"),
		User:              os.Getenv("LETSASSIST_PROXY_USERNAME"),
		SkipTLSVerify:     os.Getenv("LETSASSIST_PROXY_SKIP_TLS_VERIFY") == "1",
		PasswordProtected: os.Getenv("LETSASSIST_PROXY_PASSWORD_PROTECTED"),
		CredentialScope:   os.Getenv("LETSASSIST_PROXY_CREDENTIAL_SCOPE"),
	}
	return c
}()

var liveConfig atomic.Pointer[Config]

// CurrentConfig returns the active process-wide proxy configuration snapshot.
func CurrentConfig() Config {
	if p := liveConfig.Load(); p != nil {
		return *p
	}
	return startupConfig
}

func currentConfig() Config { return CurrentConfig() }

// Prepare validates the configuration and determines the rendezvous route.
// In-flight handshakes and existing loopback adapters retain their own snapshot.
func (c Config) Prepare() (Config, error) {
	if err := c.ValidateConfiguration(); err != nil {
		return Config{}, err
	}
	if c.PAC == "auto" {
		route, err := ResolveSystemProxy("https://nostr.mom")
		if err != nil {
			return Config{}, err
		}
		c.systemDirect = route == ""
	}
	return c, nil
}

func ApplyPrepared(c Config) { liveConfig.Store(&c) }
func SetConfig(c Config) error {
	prepared, err := c.Prepare()
	if err != nil {
		return err
	}
	ApplyPrepared(prepared)
	return nil
}

// Configure parses JSON proxy settings, validates them, and publishes the snapshot.
func Configure(raw string) error {
	var c Config
	if err := json.Unmarshal([]byte(raw), &c); err != nil {
		return fmt.Errorf("invalid proxy configuration")
	}
	return SetConfig(c)
}

var errWPADNotFound = errors.New("WPAD configuration not found")

// Configured reports whether a manual proxy or PAC/WPAD discovery is active.
func (cfg Config) Configured() bool { return cfg.Error != "" || cfg.URL != "" || cfg.PAC != "" }

// RequiresRelay reports whether the selected rendezvous route requires a proxy.
func (cfg Config) RequiresRelay() bool { return cfg.Configured() && !cfg.systemDirect }

var (
	ErrEmptyProxyHost   = errors.New("proxy server address is required")
	ErrInvalidProxyHost = errors.New("invalid proxy server address")
	ErrInvalidProxyPort = errors.New("proxy port must be between 1 and 65535")
)

// ValidateHost validates a proxy server hostname, IPv4 address, or IPv6 address
// (with or without enclosing brackets) and returns its normalized host form.
func ValidateHost(raw string) (string, error) {
	host := strings.TrimSpace(raw)
	if host == "" {
		return "", ErrEmptyProxyHost
	}
	if strings.Contains(host, "://") || strings.ContainsAny(host, " \t\r\n/@?#\\") {
		return "", ErrInvalidProxyHost
	}
	if strings.HasPrefix(host, "[") || strings.HasSuffix(host, "]") {
		if !strings.HasPrefix(host, "[") || !strings.HasSuffix(host, "]") {
			return "", ErrInvalidProxyHost
		}
		inner := host[1 : len(host)-1]
		addr, err := netip.ParseAddr(inner)
		if err != nil || !addr.Is6() || addr.Is4In6() || addr.Zone() != "" {
			return "", ErrInvalidProxyHost
		}
		return addr.String(), nil
	}
	if addr, err := netip.ParseAddr(host); err == nil {
		if addr.Zone() != "" {
			return "", ErrInvalidProxyHost
		}
		return addr.String(), nil
	}
	if strings.Contains(host, ":") || len(host) > 253 || strings.HasPrefix(host, ".") || strings.HasSuffix(host, ".") {
		return "", ErrInvalidProxyHost
	}
	labels := strings.Split(host, ".")
	for i, label := range labels {
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return "", ErrInvalidProxyHost
		}
		allDigits := true
		for j := 0; j < len(label); j++ {
			c := label[j]
			isDigit := c >= '0' && c <= '9'
			isAlpha := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
			if !isDigit && !isAlpha && c != '-' {
				return "", ErrInvalidProxyHost
			}
			if !isDigit {
				allDigits = false
			}
		}
		// Reject all-numeric final labels (e.g. malformed IPv4 like 192.168.1.999 or bare numbers).
		if i == len(labels)-1 && allDigits {
			return "", ErrInvalidProxyHost
		}
	}
	return host, nil
}

// ValidatePort validates a TCP proxy port string in the range 1..65535.
func ValidatePort(raw string) (int, error) {
	port := strings.TrimSpace(raw)
	if port == "" {
		return 0, ErrInvalidProxyPort
	}
	for i := 0; i < len(port); i++ {
		if port[i] < '0' || port[i] > '9' {
			return 0, ErrInvalidProxyPort
		}
	}
	n, err := strconv.Atoi(port)
	if err != nil || n < 1 || n > 65535 {
		return 0, ErrInvalidProxyPort
	}
	return n, nil
}

// Parse validates an http://, https://, or socks5:// proxy URL without embedded credentials.
func Parse(raw string) (*url.URL, error) {
	if raw == "" {
		return nil, nil
	}
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https" && u.Scheme != "socks5") ||
		u.User != nil || u.RawQuery != "" || u.Fragment != "" || u.Path != "" || u.Opaque != "" {
		return nil, fmt.Errorf("proxy must use http, https or socks5 with host:port and no embedded credentials")
	}
	host, port, err := net.SplitHostPort(u.Host)
	if err != nil {
		return nil, fmt.Errorf("proxy requires a host and port in range 1..65535")
	}
	if _, err := ValidateHost(host); err != nil {
		return nil, fmt.Errorf("proxy requires a valid host and port in range 1..65535")
	}
	if _, err := ValidatePort(port); err != nil {
		return nil, fmt.Errorf("proxy requires a host and port in range 1..65535")
	}
	return u, nil
}

// ValidateCredentialsInput validates plaintext proxy username and password input.
func ValidateCredentialsInput(user, password string, isSocks5 bool) error {
	if user == "" || password == "" {
		return fmt.Errorf("enter a proxy username and password")
	}
	if len(user) > 1024 || len(password) > 4096 {
		return fmt.Errorf("proxy credentials exceed the size limit")
	}
	if isSocks5 && (len(user) > 255 || len(password) > 255) {
		return fmt.Errorf("SOCKS5 usernames and passwords cannot exceed 255 bytes")
	}
	for _, c := range user {
		if c < 32 || c > 126 || c == ':' {
			return fmt.Errorf("proxy usernames must use ASCII characters and cannot contain a colon")
		}
	}
	for _, c := range password {
		if c < 32 || c > 126 {
			return fmt.Errorf("proxy passwords must use printable ASCII characters")
		}
	}
	return nil
}

// Proxy resolves the proxy URL (including scoped credentials) for an HTTP request.
func (cfg Config) Proxy(r *http.Request) (*url.URL, error) {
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

// ResolveURL resolves the proxy authority (without decrypting credentials) for targetURL.
func (cfg Config) ResolveURL(ctx context.Context, targetURL string) (*url.URL, error) {
	return cfg.resolve(ctx, targetURL)
}

// ValidateConfiguration validates configuration syntax and credential constraints offline.
func (cfg Config) ValidateConfiguration() error {
	if err := cfg.validateCredentials(); err != nil {
		return err
	}
	if cfg.Error != "" {
		return fmt.Errorf("proxy settings require attention: %s", cfg.Error)
	}
	if cfg.PAC == "auto" {
		return nil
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

func normalizeTargetURLForPAC(target string) string {
	if strings.HasPrefix(target, "wss://") {
		return "https://" + strings.TrimPrefix(target, "wss://")
	}
	if strings.HasPrefix(target, "ws://") {
		return "http://" + strings.TrimPrefix(target, "ws://")
	}
	return target
}

func (cfg Config) resolve(ctx context.Context, target string) (*url.URL, error) {
	if err := cfg.ValidateConfiguration(); err != nil {
		return nil, err
	}
	if cfg.PAC == "" {
		return Parse(cfg.URL)
	}
	if cfg.PAC == "auto" {
		raw, err := ResolveSystemProxy(normalizeTargetURLForPAC(target))
		if err != nil {
			return nil, err
		}
		return Parse(raw)
	}
	raw, err := resolvePAC(ctx, cfg.PAC, normalizeTargetURLForPAC(target))
	if cfg.PAC == "wpad" && errors.Is(err, errWPADNotFound) {
		return Parse(cfg.URL)
	}
	if err != nil {
		return nil, err
	}
	return Parse(raw)
}

// DialFunc establishes a raw transport connection.
type DialFunc func(context.Context, string, string) (net.Conn, error)

type bufferedConn struct {
	net.Conn
	reader *bufio.Reader
}

func (c *bufferedConn) Read(p []byte) (int, error) { return c.reader.Read(p) }

// DialContext resolves the proxy for https://address/ and tunnels TCP via HTTP/HTTPS CONNECT or SOCKS5.
func (cfg Config) DialContext(ctx context.Context, network, address string, direct DialFunc) (net.Conn, error) {
	p, err := cfg.resolve(ctx, "https://"+address+"/")
	if err != nil {
		return nil, err
	}
	raw := ""
	if p != nil {
		raw = p.String()
	}
	user, password, err := cfg.credentialsFor(p)
	if err != nil {
		return nil, err
	}
	return cfg.dialAuthenticated(ctx, network, address, raw, direct, user, password)
}

// DialURL resolves the proxy for the full targetURL (http/https/ws/wss) and dials
// either directly (when DIRECT) or via an authenticated HTTP/HTTPS/SOCKS5 tunnel.
// It fails closed and never falls back to a direct dial if proxy resolution or connection fails.
func (cfg Config) DialURL(ctx context.Context, targetURL string, direct DialFunc) (net.Conn, error) {
	u, err := url.Parse(targetURL)
	if err != nil || u.Hostname() == "" {
		return nil, fmt.Errorf("invalid destination URL")
	}
	port := u.Port()
	if port == "" {
		switch u.Scheme {
		case "https", "wss":
			port = "443"
		case "http", "ws":
			port = "80"
		default:
			return nil, fmt.Errorf("unsupported destination scheme")
		}
	}
	address := net.JoinHostPort(u.Hostname(), port)
	p, err := cfg.resolve(ctx, targetURL)
	if err != nil {
		return nil, err
	}
	raw := ""
	if p != nil {
		raw = p.String()
	}
	user, password, err := cfg.credentialsFor(p)
	if err != nil {
		return nil, err
	}
	return cfg.dialAuthenticated(ctx, "tcp", address, raw, direct, user, password)
}

// Dial tunnels through an explicit unauthenticated proxy URL (or dials direct if raw is empty).
func (cfg Config) Dial(ctx context.Context, network, address, raw string, direct DialFunc) (net.Conn, error) {
	return cfg.dialAuthenticated(ctx, network, address, raw, direct, "", "")
}

func (cfg Config) dialAuthenticated(ctx context.Context, network, address, raw string, direct DialFunc, user, password string) (net.Conn, error) {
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
		secured := tls.Client(conn, &tls.Config{
			ServerName:         proxy.Hostname(),
			MinVersion:         tls.VersionTLS12,
			InsecureSkipVerify: cfg.SkipTLSVerify, // Explicit user preference, proxy TLS only.
		})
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
func (cfg Config) credentialsFor(proxy *url.URL) (string, string, error) {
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

func (cfg Config) validateCredentials() error {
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

func Configured() bool                        { return CurrentConfig().Configured() }
func Proxy(r *http.Request) (*url.URL, error) { return CurrentConfig().Proxy(r) }
func ValidateConfiguration() error            { return CurrentConfig().ValidateConfiguration() }
func ResolveURL(ctx context.Context, target string) (*url.URL, error) {
	return CurrentConfig().ResolveURL(ctx, target)
}
func resolve(ctx context.Context, target string) (*url.URL, error) {
	return CurrentConfig().resolve(ctx, target)
}
func DialContext(ctx context.Context, network, address string, direct DialFunc) (net.Conn, error) {
	return CurrentConfig().DialContext(ctx, network, address, direct)
}
func DialURL(ctx context.Context, targetURL string, direct DialFunc) (net.Conn, error) {
	return CurrentConfig().DialURL(ctx, targetURL, direct)
}
func Dial(ctx context.Context, network, address, raw string, direct DialFunc) (net.Conn, error) {
	return CurrentConfig().Dial(ctx, network, address, raw, direct)
}
func dialAuthenticated(ctx context.Context, network, address, raw string, direct DialFunc, user, password string) (net.Conn, error) {
	return CurrentConfig().dialAuthenticated(ctx, network, address, raw, direct, user, password)
}
func validateCredentials() error { return CurrentConfig().validateCredentials() }
