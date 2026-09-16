// Local WPAD fixture. Never listens on a LAN address and never forwards DNS.
package main

import (
	"encoding/binary"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"strconv"
	"strings"
	"time"
)

const labName = "wpad.fritz.box"
const pac = "function FindProxyForURL(url, host) { return \"PROXY 192.168.178.3:3128\"; }\n"

func dnsReply(q []byte) []byte {
	if len(q) < 12 || q[2]&0x80 != 0 {
		return nil
	}
	r := make([]byte, 12)
	copy(r[:2], q[:2])
	r[2] = 0x84 | (q[2] & 1)
	bad := func() []byte { r[3] = 1; return r }
	if q[2]&0x78 != 0 || binary.BigEndian.Uint16(q[4:6]) != 1 {
		return bad()
	}
	pos := 12
	labels := []string{}
	for {
		if pos >= len(q) {
			return bad()
		}
		n := int(q[pos])
		pos++
		if n == 0 {
			break
		}
		if n > 63 || pos+n > len(q) || pos+n > 267 {
			return bad()
		}
		labels = append(labels, string(q[pos:pos+n]))
		pos += n
	}
	if pos+4 > len(q) {
		return bad()
	}
	typ := binary.BigEndian.Uint16(q[pos : pos+2])
	class := binary.BigEndian.Uint16(q[pos+2 : pos+4])
	pos += 4
	r = append(r, q[12:pos]...)
	r[5] = 1
	name := strings.ToLower(strings.Join(labels, "."))
	if name != labName || class != 1 {
		r[3] = 5
		return r
	}
	log.Printf("DNS %s type=%d", name, typ)
	if typ == 1 {
		r[7] = 1
		r = append(r, 0xc0, 0x0c, 0, 1, 0, 1, 0, 0, 0, 5, 0, 4, 127, 0, 0, 1)
	} // AAAA/other types: authoritative NODATA, not an IPv6 LAN answer.
	return r
}

func handler(instance string) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "GET" && r.Method != "HEAD" {
			w.WriteHeader(405)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		switch r.URL.Path {
		case "/wpad.dat":
			log.Printf("HTTP PAC host=%s", r.Host)
			w.Header().Set("Content-Type", "application/x-ns-proxy-autoconfig")
			fmt.Fprint(w, pac)
		case "/__letsassist_health":
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(map[string]string{"application": "LetsAssist WPAD lab", "instance": instance})
		default:
			http.NotFound(w, r)
		}
	})
}

func start(dnsPort, httpPort int, instance string) (func(), string, error) {
	bind := func(p int) string { return net.JoinHostPort("127.0.0.1", strconv.Itoa(p)) }
	udp, err := net.ListenPacket("udp4", bind(dnsPort))
	if err != nil {
		return nil, "", err
	}
	actualDNS := udp.LocalAddr().(*net.UDPAddr).Port
	tcp, err := net.Listen("tcp4", bind(actualDNS))
	if err != nil {
		udp.Close()
		return nil, "", err
	}
	web, err := net.Listen("tcp4", bind(httpPort))
	if err != nil {
		udp.Close()
		tcp.Close()
		return nil, "", err
	}
	srv := &http.Server{Handler: handler(instance), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 5 * time.Second, WriteTimeout: 5 * time.Second, IdleTimeout: 5 * time.Second, MaxHeaderBytes: 8192}
	go srv.Serve(web)
	go func() {
		b := make([]byte, 4096)
		for {
			n, a, e := udp.ReadFrom(b)
			if e != nil {
				return
			}
			if r := dnsReply(b[:n]); r != nil {
				udp.WriteTo(r, a)
			}
		}
	}()
	slots := make(chan struct{}, 32)
	go func() {
		for {
			c, e := tcp.Accept()
			if e != nil {
				return
			}
			select {
			case slots <- struct{}{}:
			default:
				c.Close()
				continue
			}
			go func() {
				defer c.Close()
				defer func() { <-slots }()
				c.SetDeadline(time.Now().Add(5 * time.Second))
				var size [2]byte
				if _, e := io.ReadFull(c, size[:]); e != nil {
					return
				}
				n := int(binary.BigEndian.Uint16(size[:]))
				if n < 12 || n > 4096 {
					return
				}
				b := make([]byte, n)
				if _, e := io.ReadFull(c, b); e != nil {
					return
				}
				r := dnsReply(b)
				if r == nil {
					return
				}
				binary.BigEndian.PutUint16(size[:], uint16(len(r)))
				c.Write(append(size[:], r...))
			}()
		}
	}()
	closeAll := func() { srv.Close(); udp.Close(); tcp.Close() }
	return closeAll, fmt.Sprintf("DNS=%s HTTP=%s", tcp.Addr(), web.Addr()), nil
}

func main() {
	dnsPort := flag.Int("dns-port", 53, "loopback DNS port")
	httpPort := flag.Int("http-port", 80, "loopback HTTP port")
	instance := flag.String("instance", "", "activation identifier")
	flag.Parse()
	if *instance == "" {
		log.Fatal("instance identifier required")
	}
	stop, addresses, err := start(*dnsPort, *httpPort, *instance)
	if err != nil {
		log.Fatal(err)
	}
	defer stop()
	log.Printf("READY %s instance=%s; proxy=192.168.178.3:3128", addresses, *instance)
	select {}
}
