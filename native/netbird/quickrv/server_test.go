package quickrv

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"github.com/gorilla/websocket"
	"net/http"
	"strings"
	"testing"
	"time"
)

func intro(key ed25519.PrivateKey, role string) message {
	nonce := make([]byte, 24)
	rand.Read(nonce)
	st := Statement{DeviceKey: base64.StdEncoding.EncodeToString(key.Public().(ed25519.PublicKey)), IssuedAt: time.Now().UnixMilli(), Nonce: base64.StdEncoding.EncodeToString(nonce)}
	canonical := fmt.Sprintf("letsassist|v1|session|%s|123456789:%s|%d|%s", st.DeviceKey, role, st.IssuedAt, st.Nonce)
	st.Signature = base64.StdEncoding.EncodeToString(ed25519.Sign(key, []byte(canonical)))
	return message{Type: "hello", Role: role, Statement: st, Capabilities: "test"}
}
func dial(t *testing.T, s *Server) *websocket.Conn {
	t.Helper()
	c, _, e := websocket.DefaultDialer.Dial(strings.Replace(s.URL(), "http:", "ws:", 1)+"/session?id=123456789", nil)
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(func() { c.Close() })
	return c
}
func read(t *testing.T, c *websocket.Conn, kind string) message {
	t.Helper()
	c.SetReadDeadline(time.Now().Add(2 * time.Second))
	var m message
	if e := c.ReadJSON(&m); e != nil {
		t.Fatal(e)
	}
	if m.Type != kind {
		t.Fatalf("got %s want %s", m.Type, kind)
	}
	return m
}
func TestRelayAndShutdown(t *testing.T) {
	pub, owner, _ := ed25519.GenerateKey(rand.Reader)
	_, assistant, _ := ed25519.GenerateKey(rand.Reader)
	s, e := New("123456789", base64.StdEncoding.EncodeToString(pub))
	if e != nil {
		t.Fatal(e)
	}
	defer s.Close()
	r := dial(t, s)
	r.WriteJSON(intro(owner, "receiver"))
	read(t, r, "registered")
	a := dial(t, s)
	a.WriteJSON(intro(assistant, "assistant"))
	read(t, a, "registered")
	read(t, r, "session-request")
	read(t, a, "peer-ready")
	for _, pair := range [][2]*websocket.Conn{{a, r}, {r, a}} {
		pair[0].WriteJSON(message{Type: "relay", Payload: "envelope"})
		if read(t, pair[1], "relay").Payload != "envelope" {
			t.Fatal("payload changed")
		}
	}
	a.Close()
	read(t, r, "peer-gone")
	b := dial(t, s)
	b.WriteJSON(intro(assistant, "assistant"))
	read(t, b, "registered")
	read(t, r, "session-request")
	read(t, b, "peer-ready")
	s.Close()
	if _, _, e = r.ReadMessage(); e == nil {
		t.Fatal("shutdown did not close socket")
	}
}
func TestAuthenticationAndOrigin(t *testing.T) {
	pub, owner, _ := ed25519.GenerateKey(rand.Reader)
	_, other, _ := ed25519.GenerateKey(rand.Reader)
	s, _ := New("123456789", base64.StdEncoding.EncodeToString(pub))
	defer s.Close()
	c := dial(t, s)
	c.WriteJSON(intro(other, "receiver"))
	read(t, c, "error")
	h := intro(owner, "receiver")
	if !s.verify(h.Role, h.Statement) {
		t.Fatal("valid signature rejected")
	}
	if s.verify(h.Role, h.Statement) {
		t.Fatal("replay accepted")
	}
	h = intro(other, "assistant")
	h.Statement.IssuedAt -= 300000
	if s.verify(h.Role, h.Statement) {
		t.Fatal("stale signature accepted")
	}
	h = intro(other, "assistant")
	h.Statement.Signature = "invalid"
	if s.verify(h.Role, h.Statement) {
		t.Fatal("bad signature accepted")
	}
	_, response, e := websocket.DefaultDialer.Dial(strings.Replace(s.URL(), "http:", "ws:", 1)+"/session?id=123456789", http.Header{"Origin": []string{"https://example.org"}})
	if e == nil || response.StatusCode != 403 {
		t.Fatal("browser origin accepted")
	}
}
