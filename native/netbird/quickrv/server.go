// Package quickrv implements only the temporary rendezvous envelope relay.
// Session authentication and the NetBird/QUIC transport remain in LetsAssist.
package quickrv

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

type Statement struct {
	DeviceKey string `json:"deviceKey"`
	IssuedAt  int64  `json:"issuedAt"`
	Nonce     string `json:"nonce"`
	Signature string `json:"signature"`
}
type message struct {
	Type         string    `json:"type"`
	Role         string    `json:"role,omitempty"`
	Statement    Statement `json:"statement,omitempty"`
	Capabilities string    `json:"capabilities,omitempty"`
	Payload      string    `json:"payload,omitempty"`
}
type peer struct {
	socket     *websocket.Conn
	role, caps string
	mu         sync.Mutex
}

func (p *peer) send(v any) error {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.socket.SetWriteDeadline(time.Now().Add(5 * time.Second))
	return p.socket.WriteJSON(v)
}

type Server struct {
	ID, Owner string
	mu        sync.Mutex
	peers     map[string]*peer
	sockets   map[*websocket.Conn]bool
	nonces    map[string]time.Time
	gate      chan struct{}
	http      *http.Server
	listener  net.Listener
	wg        sync.WaitGroup
	closed    bool
}

func New(id, owner string) (*Server, error) {
	key, e := base64.StdEncoding.DecodeString(owner)
	if e != nil || len(key) != ed25519.PublicKeySize {
		return nil, fmt.Errorf("invalid owner key")
	}
	if len(id) != 9 {
		return nil, fmt.Errorf("invalid ID")
	}
	for _, c := range id {
		if c < '0' || c > '9' {
			return nil, fmt.Errorf("invalid ID")
		}
	}
	l, e := net.Listen("tcp", "127.0.0.1:0")
	if e != nil {
		return nil, e
	}
	s := &Server{ID: id, Owner: owner, peers: map[string]*peer{}, sockets: map[*websocket.Conn]bool{}, nonces: map[string]time.Time{}, gate: make(chan struct{}, 8), listener: l}
	s.http = &http.Server{Handler: http.HandlerFunc(s.serve), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 20 * time.Second, MaxHeaderBytes: 8192}
	s.wg.Add(1)
	go func() { defer s.wg.Done(); s.http.Serve(l) }()
	return s, nil
}
func (s *Server) URL() string { return "http://" + s.listener.Addr().String() }
func (s *Server) Close() {
	s.mu.Lock()
	s.closed = true
	for c := range s.sockets {
		c.Close()
	}
	s.mu.Unlock()
	s.http.Close()
	s.wg.Wait()
}
func (s *Server) verify(role string, st Statement) bool {
	if role != "receiver" && role != "assistant" {
		return false
	}
	if role == "receiver" && st.DeviceKey != s.Owner {
		return false
	}
	key, e := base64.StdEncoding.DecodeString(st.DeviceKey)
	if e != nil || len(key) != 32 {
		return false
	}
	sig, e := base64.StdEncoding.DecodeString(st.Signature)
	if e != nil || len(sig) != 64 {
		return false
	}
	nonce, e := base64.StdEncoding.DecodeString(st.Nonce)
	if e != nil || len(nonce) < 16 || len(nonce) > 128 {
		return false
	}
	delta := time.Now().UnixMilli() - st.IssuedAt
	if delta < -120000 || delta > 120000 {
		return false
	}
	canonical := fmt.Sprintf("letsassist|v1|session|%s|%s:%s|%d|%s", st.DeviceKey, s.ID, role, st.IssuedAt, st.Nonce)
	if !ed25519.Verify(key, []byte(canonical), sig) {
		return false
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	now := time.Now()
	for n, t := range s.nonces {
		if now.Sub(t) > 4*time.Minute {
			delete(s.nonces, n)
		}
	}
	if _, ok := s.nonces[st.Nonce]; ok || len(s.nonces) >= 1024 {
		return false
	}
	s.nonces[st.Nonce] = now
	return true
}
func (s *Server) serve(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != "/session" || r.URL.Query().Get("id") != s.ID || r.Method != "GET" {
		http.NotFound(w, r)
		return
	}
	// Native clients do not send Origin; browser sites must not drive this endpoint.
	if r.Header.Get("Origin") != "" {
		http.Error(w, "origin refused", 403)
		return
	}
	select {
	case s.gate <- struct{}{}:
		defer func() { <-s.gate }()
	default:
		http.Error(w, "busy", 429)
		return
	}
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		http.Error(w, "closing", 503)
		return
	}
	s.wg.Add(1)
	s.mu.Unlock()
	defer s.wg.Done()
	c, e := (&websocket.Upgrader{}).Upgrade(w, r, nil)
	if e != nil {
		return
	}
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		c.Close()
		return
	}
	s.sockets[c] = true
	s.mu.Unlock()
	p := &peer{socket: c}
	defer func() {
		c.Close()
		s.mu.Lock()
		delete(s.sockets, c)
		otherRole := "receiver"
		if p.role == "receiver" {
			otherRole = "assistant"
		}
		other := s.peers[otherRole]
		if s.peers[p.role] == p {
			delete(s.peers, p.role)
		} else {
			other = nil
		}
		s.mu.Unlock()
		if other != nil {
			other.send(map[string]string{"type": "peer-gone"})
		}
	}()
	c.SetReadLimit(128 * 1024)
	c.SetReadDeadline(time.Now().Add(10 * time.Second))
	var hello message
	if c.ReadJSON(&hello) != nil || hello.Type != "hello" || len(hello.Capabilities) > 4096 || !s.verify(hello.Role, hello.Statement) {
		p.send(map[string]string{"type": "error", "reason": "invalid introduction"})
		return
	}
	p.role = hello.Role
	p.caps = hello.Capabilities
	s.mu.Lock()
	if s.peers[p.role] != nil {
		s.mu.Unlock()
		p.send(map[string]string{"type": "error", "reason": "role already present"})
		return
	}
	// Publish the role only after its registration acknowledgement. Otherwise
	// a simultaneous introduction could deliver session-request first.
	if p.send(map[string]string{"type": "registered", "id": s.ID}) != nil {
		s.mu.Unlock()
		return
	}
	s.peers[p.role] = p
	otherRole := "receiver"
	if p.role == "receiver" {
		otherRole = "assistant"
	}
	other := s.peers[otherRole]
	s.mu.Unlock()
	if other != nil {
		receiver, assistant := other, p
		if p.role == "receiver" {
			receiver, assistant = p, other
		}
		receiver.send(map[string]string{"type": "session-request", "capabilities": assistant.caps})
		assistant.send(map[string]string{"type": "peer-ready", "capabilities": receiver.caps})
	}
	c.SetReadDeadline(time.Time{})
	for {
		var raw json.RawMessage
		if c.ReadJSON(&raw) != nil {
			return
		}
		var m message
		if json.Unmarshal(raw, &m) != nil || m.Type != "relay" || len(m.Payload) > 65536 {
			return
		}
		s.mu.Lock()
		other = s.peers[otherRole]
		s.mu.Unlock()
		if other == nil {
			p.send(map[string]string{"type": "error", "reason": "no peer"})
			continue
		}
		if other.send(map[string]string{"type": "relay", "payload": m.Payload}) != nil {
			return
		}
	}
}
