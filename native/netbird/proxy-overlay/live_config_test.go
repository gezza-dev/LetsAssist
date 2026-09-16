package letsassistproxy

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
)

func TestLiveConfigurationAndSnapshots(t *testing.T) {
	old := liveConfig.Load()
	defer liveConfig.Store(old)
	proxy := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, b, e := w.(http.Hijacker).Hijack()
		if e != nil {
			return
		}
		defer c.Close()
		fmt.Fprint(b, "HTTP/1.1 200 Connection established\r\n\r\nOK")
		b.Flush()
		io.Copy(c, b)
	}))
	defer proxy.Close()
	set := func(skip bool) {
		raw, _ := json.Marshal(proxyConfig{URL: proxy.URL, SkipTLSVerify: skip})
		if e := Configure(string(raw)); e != nil {
			t.Fatal(e)
		}
	}
	dial := func(cfg proxyConfig, want bool) {
		c, e := cfg.DialContext(context.Background(), "tcp", "target.invalid:443", (&net.Dialer{}).DialContext)
		if c != nil {
			defer c.Close()
		}
		if (e == nil) != want {
			t.Fatalf("accepted=%v, expected=%v: %v", e == nil, want, e)
		}
		if e == nil {
			b := make([]byte, 2)
			if _, e = io.ReadFull(bufio.NewReader(c), b); e != nil || string(b) != "OK" {
				t.Fatalf("tunnel failed: %v", e)
			}
		}
	}
	set(false)
	dial(currentConfig(), false)
	set(true)
	snapshot := currentConfig()
	dial(snapshot, true)
	set(false)
	dial(currentConfig(), false)
	dial(snapshot, true)
	if e := Configure(`{"URL":"unsupported://host"}`); e == nil {
		t.Fatal("invalid configuration accepted")
	}
	if currentConfig().SkipTLSVerify {
		t.Fatal("failed update changed policy")
	}
	if e := Configure(`{}`); e != nil {
		t.Fatal(e)
	}
	if Configured() {
		t.Fatal("direct still configured")
	}
	// Concurrent publication and reads must not mix policy fields or race.
	var wg sync.WaitGroup
	for i := 0; i < 4; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for j := 0; j < 200; j++ {
				c := currentConfig()
				_ = c.Configured()
				_ = c.ValidateConfiguration()
			}
		}()
	}
	for i := 0; i < 200; i++ {
		if e := Configure(`{"URL":"http://127.0.0.1:80"}`); e != nil {
			t.Fatal(e)
		}
		if e := Configure(`{}`); e != nil {
			t.Fatal(e)
		}
	}
	wg.Wait()
}
