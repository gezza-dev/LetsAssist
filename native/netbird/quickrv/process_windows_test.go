package quickrv

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"net/http"
	"os"
	"testing"
	"time"
)

// The test binary also acts as a local cloudflared fixture. No public service
// is contacted and no real device ID is published.
func init() {
	if os.Getenv("LETSASSIST_QUICK_FIXTURE") == "1" && len(os.Args) > 1 && os.Args[1] == "tunnel" {
		fmt.Fprintln(os.Stderr, "https://fixture-only-local-test.trycloudflare.com")
		fmt.Fprintln(os.Stderr, "Registered tunnel connection")
		for {
			time.Sleep(time.Second)
		}
	}
}
func TestSupervisedProcess(t *testing.T) {
	t.Setenv("LETSASSIST_QUICK_FIXTURE", "1")
	pub, _, _ := ed25519.GenerateKey(rand.Reader)
	path, _ := os.Executable()
	tunnel, e := Start("123456789", base64.StdEncoding.EncodeToString(pub), path)
	if e != nil {
		t.Fatal(e)
	}
	start := time.Now()
	for {
		u, e := tunnel.Status()
		if e != "" {
			t.Fatal(e)
		}
		if u != "" {
			break
		}
		if time.Since(start) > 5*time.Second {
			t.Fatal("no fixture URL")
		}
		time.Sleep(20 * time.Millisecond)
	}
	addr := tunnel.Server.URL()
	done := make(chan struct{})
	go func() { tunnel.Close(); close(done) }()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("child shutdown stalled")
	}
	client := http.Client{Timeout: time.Second}
	if r, e := client.Get(addr); e == nil {
		r.Body.Close()
		t.Fatal("local listener survived close")
	}
}
