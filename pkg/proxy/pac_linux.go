package proxy

import (
	"context"
	"fmt"
	"net"
	"net/url"
	"strings"
	"time"

	"github.com/godbus/dbus/v5"
)

func SystemProxyURL() (string, error) {
	return "wpad+", nil
}

func resolveLinuxSystem(ctx context.Context, target string) (string, error) {
	connection, err := dbus.ConnectSessionBus()
	if err != nil {
		return "", fmt.Errorf("desktop proxy service is unavailable")
	}
	defer connection.Close()
	var proxies []string
	call := connection.Object("org.freedesktop.portal.Desktop", dbus.ObjectPath("/org/freedesktop/portal/desktop")).
		CallWithContext(ctx, "org.freedesktop.portal.ProxyResolver.Lookup", 0, normalizeTargetURLForPAC(target))
	if call.Err != nil || call.Store(&proxies) != nil {
		return "", fmt.Errorf("desktop proxy resolution failed")
	}
	// Fail closed: single route only, never implicit retries through DIRECT after proxy failure.
	if len(proxies) != 1 {
		return "", fmt.Errorf("desktop must select exactly one proxy route")
	}
	if proxies[0] == "direct://" {
		return "", nil
	}
	proxy := strings.TrimSuffix(proxies[0], "/")
	if _, err = Parse(proxy); err != nil {
		return "", err
	}
	return proxy, nil
}

func ResolveSystemProxy(target string) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	return resolveLinuxSystem(ctx, target)
}

func resolvePAC(ctx context.Context, source, target string) (string, error) {
	if source != "wpad" {
		return resolveCustomLinuxPAC(ctx, source, target)
	}
	return resolveLinuxSystem(ctx, target)
}

func NewURLAdapter(target string) (*LocalAdapter, error) {
	target = normalizeTargetURLForPAC(target)
	destination, err := url.Parse(target)
	if err != nil || destination.Host == "" || destination.User != nil || destination.Fragment != "" ||
		(destination.Scheme != "http" && destination.Scheme != "https") {
		return nil, fmt.Errorf("invalid proxy adapter destination")
	}
	cfg := currentConfig()
	p, err := cfg.resolve(context.Background(), target)
	if err != nil {
		return nil, err
	}
	if p == nil {
		return nil, nil
	}
	cfg.URL = p.String()
	cfg.PAC = ""
	return newLocalAdapter(func(ctx context.Context, n, a string) (net.Conn, error) {
		return cfg.DialContext(ctx, n, a, (&net.Dialer{}).DialContext)
	})
}
