package proxy

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/url"
	"runtime"
	"strings"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
)

var (
	winhttp    = windows.NewLazySystemDLL("winhttp.dll")
	whOpen     = winhttp.NewProc("WinHttpOpen")
	whClose    = winhttp.NewProc("WinHttpCloseHandle")
	whTimeouts = winhttp.NewProc("WinHttpSetTimeouts")
	whResolve  = winhttp.NewProc("WinHttpGetProxyForUrl")
	whIEConfig = winhttp.NewProc("WinHttpGetIEProxyConfigForCurrentUser")
	globalFree = windows.NewLazySystemDLL("kernel32.dll").NewProc("GlobalFree")
)

type autoOptions struct {
	flags, detect            uint32
	config, reserved         uintptr
	reservedFlags, autoLogon uint32
}

type proxyInfo struct {
	access        uint32
	proxy, bypass uintptr
}

type userProxyConfig struct {
	autoDetect                 int32
	configURL, proxy, bypass   *uint16
}

// SelectSystemProxy matches LetsAssistProxySettings.SelectSystemProxy on Windows.
func SelectSystemProxy(autoDetect bool, configURL, rawProxy, bypass string) (string, error) {
	configURL = strings.TrimSpace(configURL)
	if configURL != "" {
		u, err := url.Parse(configURL)
		if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" || u.User != nil || u.Fragment != "" || strings.ContainsAny(configURL, " \t\r\n\\") {
			return "", fmt.Errorf("invalid PAC address")
		}
		return "pac+" + configURL, nil
	}
	raw := strings.TrimSpace(rawProxy)
	if raw == "" {
		if autoDetect {
			return "wpad+", nil
		}
		return "", nil
	}
	if strings.ContainsAny(raw, "=;") || strings.TrimSpace(bypass) != "" {
		return "", fmt.Errorf("Windows proxy lists and bypass rules are not supported yet; select Manual HTTP proxy")
	}
	if !strings.HasPrefix(raw, "http://") {
		raw = "http://" + raw
	}
	if _, err := Parse(raw); err != nil {
		return "", err
	}
	if autoDetect {
		return "wpad+" + raw, nil
	}
	return raw, nil
}

// SystemProxyURL reads the current Windows user proxy configuration via WinHTTP.
func SystemProxyURL() (string, error) {
	var c userProxyConfig
	ok, _, err := whIEConfig.Call(uintptr(unsafe.Pointer(&c)))
	if ok == 0 {
		if errors.Is(err, windows.ERROR_FILE_NOT_FOUND) {
			return "", nil
		}
		return "", fmt.Errorf("could not read Windows proxy settings: %w", err)
	}
	defer func() {
		if c.configURL != nil {
			_, _, _ = globalFree.Call(uintptr(unsafe.Pointer(c.configURL)))
		}
		if c.proxy != nil {
			_, _, _ = globalFree.Call(uintptr(unsafe.Pointer(c.proxy)))
		}
		if c.bypass != nil {
			_, _, _ = globalFree.Call(uintptr(unsafe.Pointer(c.bypass)))
		}
	}()
	cfgURL, prx, byp := "", "", ""
	if c.configURL != nil {
		cfgURL = windows.UTF16PtrToString(c.configURL)
	}
	if c.proxy != nil {
		prx = windows.UTF16PtrToString(c.proxy)
	}
	if c.bypass != nil {
		byp = windows.UTF16PtrToString(c.bypass)
	}
	return SelectSystemProxy(c.autoDetect != 0, cfgURL, prx, byp)
}

// ResolveSystemProxy resolves the system proxy for a specific target URL on Windows.
func ResolveSystemProxy(target string) (string, error) {
	raw, err := SystemProxyURL()
	if err != nil || raw == "" {
		return raw, err
	}
	if strings.HasPrefix(raw, "pac+") {
		return resolvePAC(context.Background(), strings.TrimPrefix(raw, "pac+"), target)
	}
	if strings.HasPrefix(raw, "wpad+") {
		fallback := strings.TrimPrefix(raw, "wpad+")
		resolved, err := resolvePAC(context.Background(), "wpad", target)
		if errors.Is(err, errWPADNotFound) {
			_, parseErr := Parse(fallback)
			return fallback, parseErr
		}
		return resolved, err
	}
	return raw, nil
}

func resolvePAC(ctx context.Context, pac, target string) (string, error) {
	if err := ctx.Err(); err != nil {
		return "", err
	}
	p, err := url.Parse(pac)
	if pac != "wpad" && (err != nil || (p.Scheme != "http" && p.Scheme != "https") || p.Host == "" || p.User != nil || p.Fragment != "") {
		return "", fmt.Errorf("invalid HTTP/HTTPS PAC address")
	}
	t, err := url.Parse(normalizeTargetURLForPAC(target))
	if err != nil {
		return "", fmt.Errorf("invalid PAC destination")
	}
	wp, err := windows.UTF16PtrFromString(pac)
	if err != nil {
		return "", err
	}
	wt, err := windows.UTF16PtrFromString(t.String())
	if err != nil {
		return "", err
	}
	agent, _ := windows.UTF16PtrFromString("LetsAssist-PAC")
	h, _, err := whOpen.Call(uintptr(unsafe.Pointer(agent)), 1, 0, 0, 0)
	if h == 0 {
		return "", fmt.Errorf("PAC session failed: %w", err)
	}
	defer whClose.Call(h)
	ok, _, err := whTimeouts.Call(h, 15000, 15000, 15000, 15000)
	if ok == 0 {
		return "", fmt.Errorf("PAC timeouts failed: %w", err)
	}
	// DHCP/DNS discovery only when Windows automatic detection is selected.
	// An explicit URL never falls back to WPAD. No automatic credentials.
	o := autoOptions{flags: 2, config: uintptr(unsafe.Pointer(wp))}
	if pac == "wpad" {
		o = autoOptions{flags: 1, detect: 3}
	}
	var i proxyInfo
	defer func() {
		if i.proxy != 0 {
			_, _, _ = globalFree.Call(i.proxy)
		}
		if i.bypass != 0 {
			_, _, _ = globalFree.Call(i.bypass)
		}
	}()
	success, err := queryAutoProxy(h, wt, &o, &i)
	runtime.KeepAlive(wp)
	if e := ctx.Err(); e != nil {
		return "", e
	}
	if !success {
		if pac == "wpad" && errors.Is(err, syscall.Errno(12180)) {
			return "", errWPADNotFound
		}
		return "", fmt.Errorf("PAC/WPAD resolution failed; connection not attempted: %w", err)
	}
	raw, bypass := "", ""
	if i.proxy != 0 {
		raw = windows.UTF16PtrToString((*uint16)(unsafe.Pointer(i.proxy)))
	}
	if i.bypass != 0 {
		bypass = windows.UTF16PtrToString((*uint16)(unsafe.Pointer(i.bypass)))
	}
	if i.access == 1 && raw == "" && bypass == "" {
		return "", nil
	}
	if i.access != 3 || raw == "" || bypass != "" || strings.ContainsAny(raw, ";=") {
		return "", fmt.Errorf("PAC must select one HTTP proxy or DIRECT; proxy lists are not supported yet")
	}
	if !strings.HasPrefix(raw, "http://") {
		raw = "http://" + raw
	}
	_, err = Parse(raw)
	return raw, err
}

// Kept as one native boundary so failure modes can be tested without changing DNS.
var queryAutoProxy = func(h uintptr, u *uint16, o *autoOptions, i *proxyInfo) (bool, error) {
	ok, _, err := whResolve.Call(h, uintptr(unsafe.Pointer(u)), uintptr(unsafe.Pointer(o)), uintptr(unsafe.Pointer(i)))
	return ok != 0, err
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
