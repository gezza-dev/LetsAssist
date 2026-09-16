package main

import (
	"bytes"
	"encoding/binary"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func query(name string, typ uint16) []byte {
	q := []byte{1, 2, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0}
	for _, s := range strings.Split(name, ".") {
		q = append(q, byte(len(s)))
		q = append(q, []byte(s)...)
	}
	return append(q, 0, byte(typ>>8), byte(typ), 0, 1)
}
func TestDNS(t *testing.T) {
	a := dnsReply(query(labName, 1))
	if a[7] != 1 || !bytes.Equal(a[len(a)-4:], []byte{127, 0, 0, 1}) {
		t.Fatal(a)
	}
	if r := dnsReply(query(labName, 28)); r[7] != 0 || r[3] != 0 {
		t.Fatal("AAAA must be NODATA")
	}
	if r := dnsReply(query("example.com", 1)); r[3] != 5 {
		t.Fatal("DNS recursion enabled")
	}
	for n := 0; n < len(query(labName, 1)); n++ {
		dnsReply(query(labName, 1)[:n])
	}
	q := query(labName, 1)
	q[12] = 0xc0
	if r := dnsReply(q); r[3] != 1 {
		t.Fatal("compressed question accepted")
	}
}
func TestHTTP(t *testing.T) {
	r := httptest.NewRecorder()
	handler("fixture").ServeHTTP(r, httptest.NewRequest("GET", "http://wpad.fritz.box/wpad.dat", nil))
	if r.Code != 200 || r.Body.String() != pac || r.Header().Get("Content-Type") != "application/x-ns-proxy-autoconfig" {
		t.Fatal(r)
	}
	r = httptest.NewRecorder()
	handler("fixture").ServeHTTP(r, httptest.NewRequest("GET", "http://localhost/missing", nil))
	if r.Code != 404 {
		t.Fatal(r)
	}
}
func TestListeners(t *testing.T) {
	stop, addresses, e := start(0, 0, "test")
	if e != nil {
		t.Fatal(e)
	}
	defer stop()
	fields := strings.Fields(addresses)
	dns := strings.TrimPrefix(fields[0], "DNS=")
	web := strings.TrimPrefix(fields[1], "HTTP=")
	for _, protocol := range []string{"udp4", "tcp4"} {
		c, e := net.DialTimeout(protocol, dns, time.Second)
		if e != nil {
			t.Fatal(e)
		}
		c.SetDeadline(time.Now().Add(time.Second))
		q := query(labName, 1)
		if protocol == "tcp4" {
			q = append([]byte{byte(len(q) >> 8), byte(len(q))}, q...)
		}
		c.Write(q)
		b := make([]byte, 4096)
		if protocol == "tcp4" {
			var h [2]byte
			io.ReadFull(c, h[:])
			b = b[:binary.BigEndian.Uint16(h[:])]
			_, e = io.ReadFull(c, b)
		} else {
			var n int
			n, e = c.Read(b)
			b = b[:n]
		}
		c.Close()
		if e != nil || b[7] != 1 {
			t.Fatal(protocol, e)
		}
	}
	client := &http.Client{Transport: &http.Transport{Proxy: nil}, Timeout: time.Second}
	r, e := client.Get("http://" + web + "/wpad.dat")
	if e != nil {
		t.Fatal(e)
	}
	defer r.Body.Close()
	b, _ := io.ReadAll(r.Body)
	if string(b) != pac {
		t.Fatal(string(b))
	}
}
