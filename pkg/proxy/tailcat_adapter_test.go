package proxy

import (
	"bufio"
	"encoding/base64"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestTailcatAdapterSOCKS5(t *testing.T) {
	previous := liveConfig.Load()
	t.Cleanup(func() { liveConfig.Store(previous) })

	for _, test := range []struct {
		name   string
		reply  byte
		status int
	}{
		{"allowed", 0, http.StatusOK},
		{"denied", 2, http.StatusBadGateway},
	} {
		t.Run(test.name, func(t *testing.T) {
			const host = "relay.invalid"
			request := make(chan []byte, 1)
			raw := proxyServer(t, func(conn net.Conn) {
				conn.SetDeadline(time.Now().Add(2 * time.Second))
				var greeting [3]byte
				if _, err := io.ReadFull(conn, greeting[:]); err != nil || greeting != [3]byte{5, 1, 0} {
					return
				}
				if _, err := conn.Write([]byte{5, 0}); err != nil {
					return
				}
				target := make([]byte, 5+len(host)+2)
				if _, err := io.ReadFull(conn, target); err != nil {
					return
				}
				request <- target
				reply := []byte{5, test.reply, 0, 1, 127, 0, 0, 1, 0, 0}
				if test.reply == 0 {
					reply = append(reply, "DERP"...)
				}
				conn.Write(reply)
			})
			if err := Configure(fmt.Sprintf(`{"URL":%q}`, strings.Replace(raw, "http://", "socks5://", 1))); err != nil {
				t.Fatal(err)
			}
			adapter, err := NewTailcatAdapter()
			if err != nil {
				t.Fatal(err)
			}
			defer adapter.Close()

			conn, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", adapter.Port()), time.Second)
			if err != nil {
				t.Fatal(err)
			}
			defer conn.Close()
			conn.SetDeadline(time.Now().Add(3 * time.Second))
			req := &http.Request{Method: http.MethodConnect}
			authorization := base64.StdEncoding.EncodeToString([]byte("letsassist:" + adapter.Token()))
			if _, err := fmt.Fprintf(conn, "CONNECT %s:443 HTTP/1.1\r\nHost: %s:443\r\nProxy-Authorization: Basic %s\r\n\r\n", host, host, authorization); err != nil {
				t.Fatal(err)
			}
			reader := bufio.NewReader(conn)
			resp, err := http.ReadResponse(reader, req)
			if err != nil {
				t.Fatal(err)
			}
			defer resp.Body.Close()
			if resp.StatusCode != test.status {
				t.Fatalf("adapter status = %d, want %d", resp.StatusCode, test.status)
			}

			expected := append([]byte{5, 1, 0, 3, byte(len(host))}, host...)
			expected = append(expected, 1, 187)
			select {
			case got := <-request:
				if string(got) != string(expected) {
					t.Fatalf("SOCKS5 CONNECT = %v, want %v", got, expected)
				}
			default:
				t.Fatal("SOCKS5 proxy did not receive CONNECT")
			}
			if test.reply == 0 {
				var data [4]byte
				if _, err := io.ReadFull(reader, data[:]); err != nil || string(data[:]) != "DERP" {
					t.Fatalf("tunnel payload = %q, err = %v", data, err)
				}
			}
		})
	}
}
