package letsassistproxy

import (
	"context"
	"errors"
	"fmt"
	"golang.org/x/sys/windows"
	"net/url"
	"runtime"
	"strings"
	"syscall"
	"unsafe"
)

var winhttp = windows.NewLazySystemDLL("winhttp.dll")
var whOpen = winhttp.NewProc("WinHttpOpen")
var whClose = winhttp.NewProc("WinHttpCloseHandle")
var whTimeouts = winhttp.NewProc("WinHttpSetTimeouts")
var whResolve = winhttp.NewProc("WinHttpGetProxyForUrl")
var globalFree = windows.NewLazySystemDLL("kernel32.dll").NewProc("GlobalFree")

type autoOptions struct {
	flags, detect            uint32
	config, reserved         uintptr
	reservedFlags, autoLogon uint32
}
type proxyInfo struct {
	access        uint32
	proxy, bypass uintptr
}

func resolvePAC(ctx context.Context, pac, target string) (string, error) {
	if err := ctx.Err(); err != nil {
		return "", err
	}
	p, err := url.Parse(pac)
	if pac != "wpad" && (err != nil || (p.Scheme != "http" && p.Scheme != "https") || p.Host == "" || p.User != nil || p.Fragment != "") {
		return "", fmt.Errorf("invalid HTTP/HTTPS PAC address")
	}
	t, err := url.Parse(target)
	if err != nil {
		return "", fmt.Errorf("invalid PAC destination")
	}
	if t.Scheme == "wss" {
		t.Scheme = "https"
	}
	if t.Scheme == "ws" {
		t.Scheme = "http"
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
			globalFree.Call(i.proxy)
		}
		if i.bypass != 0 {
			globalFree.Call(i.bypass)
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
