package letsassistproxy

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"syscall"
	"testing"
)

func TestWPADRouting(t *testing.T) {
	oldQuery, oldPAC, oldURL := queryAutoProxy, startupConfig.PAC, startupConfig.URL
	defer func() { queryAutoProxy = oldQuery; startupConfig.PAC = oldPAC; startupConfig.URL = oldURL }()
	startupConfig.PAC = "wpad"
	startupConfig.URL = ""
	if err := ValidateConfiguration(); err != nil {
		t.Fatal(err)
	}
	calls := 0
	queryAutoProxy = func(_ uintptr, _ *uint16, o *autoOptions, _ *proxyInfo) (bool, error) {
		calls++
		if o.flags != 1 || o.detect != 3 || o.config != 0 || o.autoLogon != 0 {
			t.Fatal("wrong WPAD options", *o)
		}
		return false, syscall.Errno(12180)
	}
	u, _ := url.Parse("https://target.example/")
	route, err := Proxy(&http.Request{URL: u})
	if err != nil || route != nil || calls != 1 {
		t.Fatal("missing WPAD should use direct", route, err, calls)
	}
	startupConfig.URL = "http://127.0.0.1:3128"
	route, err = resolve(context.Background(), u.String())
	if err != nil || route == nil || route.String() != startupConfig.URL {
		t.Fatal("static fallback lost", route, err)
	}
	for _, code := range []syscall.Errno{12166, 12167, 12002, 12029} {
		queryAutoProxy = func(_ uintptr, _ *uint16, _ *autoOptions, _ *proxyInfo) (bool, error) { return false, code }
		if _, err := resolve(context.Background(), u.String()); err == nil {
			t.Fatal("found but broken WPAD silently bypassed", code)
		}
	}
	startupConfig.PAC = "http://pac.example/proxy.pac"
	queryAutoProxy = func(_ uintptr, _ *uint16, o *autoOptions, _ *proxyInfo) (bool, error) {
		if o.flags != 2 || o.detect != 0 || o.config == 0 {
			t.Fatal("explicit PAC attempted autodetect")
		}
		return false, syscall.Errno(12180)
	}
	if _, err := resolve(context.Background(), u.String()); err == nil || errors.Is(err, errWPADNotFound) {
		t.Fatal("explicit PAC fell back", err)
	}
	startupConfig.PAC = "wpad"
	queryAutoProxy = func(_ uintptr, _ *uint16, _ *autoOptions, i *proxyInfo) (bool, error) { i.access = 1; return true, nil }
	if route, err := resolve(context.Background(), u.String()); err != nil || route != nil {
		t.Fatal("discovered DIRECT overridden by static proxy", route, err)
	}
}
