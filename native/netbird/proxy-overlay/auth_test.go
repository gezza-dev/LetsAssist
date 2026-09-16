package letsassistproxy

import (
	"bufio"
	"context"
	"encoding/base64"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func TestAuthenticatedTransports(t *testing.T) {
	oldURL, oldPAC, oldUser, oldPassword, oldErr := startupConfig.URL, startupConfig.PAC, startupConfig.User, startupConfig.password, startupConfig.credentialError
	defer func() {
		startupConfig.URL, startupConfig.PAC, startupConfig.User, startupConfig.password, startupConfig.credentialError = oldURL, oldPAC, oldUser, oldPassword, oldErr
	}()
	startupConfig.PAC = ""
	startupConfig.User = "lab-user"
	startupConfig.password = "Lab:pass+@ %123"
	startupConfig.credentialError = nil
	want := "Basic " + base64.StdEncoding.EncodeToString([]byte(startupConfig.User+":"+startupConfig.password))
	for _, reject := range []bool{false, true} {
		seen := make(chan string, 1)
		startupConfig.URL = proxyServer(t, func(c net.Conn) {
			r, e := http.ReadRequest(bufio.NewReader(c))
			if e != nil {
				return
			}
			seen <- r.Header.Get("Proxy-Authorization")
			if reject {
				fmt.Fprint(c, "HTTP/1.1 407 Proxy Authentication Required\r\nContent-Length: 0\r\n\r\n")
				return
			}
			fmt.Fprint(c, "HTTP/1.1 200 OK\r\n\r\nDATA")
		})
		c, e := DialContext(context.Background(), "tcp", "target.invalid:443", (&net.Dialer{}).DialContext)
		if reject {
			if e == nil || !strings.Contains(e.Error(), "407") || strings.Contains(e.Error(), startupConfig.password) {
				t.Fatal("incorrect rejection", e)
			}
		} else {
			if e != nil {
				t.Fatal(e)
			}
			b := make([]byte, 4)
			_, e = io.ReadFull(c, b)
			c.Close()
			if e != nil || string(b) != "DATA" {
				t.Fatal("tunnel failed", e)
			}
		}
		if <-seen != want {
			t.Fatal("CONNECT credentials missing")
		}
	}
	seen := make(chan string, 1)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		seen <- r.Header.Get("Proxy-Authorization")
		w.WriteHeader(200)
	}))
	defer server.Close()
	startupConfig.URL = server.URL
	transport := &http.Transport{Proxy: Proxy}
	defer transport.CloseIdleConnections()
	client := &http.Client{Transport: transport}
	response, e := client.Get("http://origin.invalid/")
	if e != nil {
		t.Fatal(e)
	}
	response.Body.Close()
	if <-seen != want {
		t.Fatal("HTTP transport credentials missing")
	}
	startupConfig.PAC = "wpad"
	if ValidateConfiguration() == nil {
		t.Fatal("credentials allowed with discovered proxy")
	}
	startupConfig.PAC = ""
	startupConfig.URL = ""
	if ValidateConfiguration() == nil {
		t.Fatal("credentials allowed without manual proxy")
	}
}

func TestPascalProtectedPassword(t *testing.T) {
	path := os.Getenv("LETSASSIST_AUTH_BLOB_FIXTURE")
	if path == "" {
		t.Skip("cross-language fixture not requested")
	}
	b, e := os.ReadFile(path)
	if e != nil {
		t.Fatal(e)
	}
	password, e := loadPassword(strings.TrimSpace(string(b)))
	if e != nil || password != "Lab:pass+@ %123" {
		t.Fatal("Pascal/Go DPAPI interoperability failed")
	}
	if _, e := loadPassword("corrupt"); e == nil {
		t.Fatal("corrupt secret accepted")
	}
}
