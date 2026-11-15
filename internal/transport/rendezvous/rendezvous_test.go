package rendezvous

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/crypto"
	"github.com/LetsAssistProject/letsassist/pkg/httpws"
)

func TestPublicPacketCanonicalTamperAndExpiry(t *testing.T) {
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	id, err := PublicIdentity(pub)
	if err != nil {
		t.Fatal(err)
	}
	topic, err := PublicTopic(id)
	if err != nil {
		t.Fatal(err)
	}
	att, _ := FreshNonceB64()
	mid, _ := FreshNonceB64()
	now := time.Now().Unix()

	pkt := PublicPacket{
		Topic:     topic,
		Attempt:   att,
		Sender:    base64.StdEncoding.EncodeToString(pub),
		MessageID: mid,
		Kind:      "data",
		Payload:   "admit-ok",
		Expires:   now + 90,
		Sequence:  1,
	}
	raw, err := EncodePublicPacket(pkt, priv)
	if err != nil {
		t.Fatalf("EncodePublicPacket: %v", err)
	}

	got, ok := DecodePublicPacket(raw, topic, now)
	if !ok {
		t.Fatal("DecodePublicPacket rejected valid packet")
	}
	if got.Payload != "admit-ok" || got.Sequence != 1 {
		t.Fatalf("unexpected decoded packet: %+v", got)
	}

	// Tampering payload must fail Ed25519 signature check.
	tampered := strings.Replace(raw, "admit-ok", "admit-no", 1)
	if _, ok := DecodePublicPacket(tampered, topic, now); ok {
		t.Fatal("expected tampered packet to be rejected")
	}

	// Expired packet must be rejected.
	if _, ok := DecodePublicPacket(raw, topic, now+95); ok {
		t.Fatal("expected expired packet to be rejected")
	}

	// Extra JSON field must be rejected (Pascal requires exact 11 fields).
	extra := strings.TrimSuffix(raw, "}") + `,"extra":1}`
	if _, ok := DecodePublicPacket(extra, topic, now); ok {
		t.Fatal("expected packet with extra JSON field to be rejected")
	}
}

func TestPublicPacketPascalSignature(t *testing.T) {
	// Produced by LetsAssist-Tailcat 547d480 with the Ed25519 seed 00..1f.
	const topic = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	const now = 1700000000
	const signature = "gAZAI01nffI7muZg2EeAJesOuZfMY5KUP+f9wKhaQ+Gp60nVjX3DTVz5/mQsVHdmUGvfAlsoCvD3ysgnHF4FDA=="
	const payload = "select <>&/ , \"\\\b\t\n\v\f\r\x1fé😀\u2028\u2029"
	const raw = `{ "v" : 1, "topic" : "` + topic + `", "attempt" : "AAECAwQFBgcICQoLDA0ODw==", "sender" : "A6EHv/POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg=", "to" : "", "mid" : "EBESExQVFhcYGRobHB0eHw==", "kind" : "data", "expires" : 1700000090, "seq" : 17, "payload" : "select <>&/ , \"\\\b\t\n\u000B\f\r\u001Fé😀\u2028\u2029", "sig" : "` + signature + `" }`

	got, ok := DecodePublicPacket(raw, topic, now)
	if !ok || got.Payload != payload {
		t.Fatalf("Pascal packet rejected or payload changed: ok=%v, payload=%q", ok, got.Payload)
	}
	var seed [ed25519.SeedSize]byte
	for i := range seed {
		seed[i] = byte(i)
	}
	encoded, err := EncodePublicPacket(got, ed25519.NewKeyFromSeed(seed[:]))
	if err != nil {
		t.Fatal(err)
	}
	var wire wirePublicPacket
	if err := json.Unmarshal([]byte(encoded), &wire); err != nil {
		t.Fatal(err)
	}
	if wire.Sig != signature {
		t.Fatalf("Go signature %q differs from Pascal signature %q", wire.Sig, signature)
	}
}

func TestPublicBindingPascalBytes(t *testing.T) {
	const topic = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	const attempt = "AAECAwQFBgcICQoLDA0ODw=="
	for _, backend := range []string{"Nostr|https://relay.example/path?x=1&y=2", "ntfy"} {
		want := `["LetsAssist/public-rendezvous/admission/v1", "` + backend + `", "` + topic + `", "` + attempt + `", "receiver", "assistant"]`
		if got := PublicBinding(backend, topic, attempt, "receiver", "assistant"); got != want {
			t.Errorf("PublicBinding(%q) = %q; want Pascal bytes %q", backend, got, want)
		}
	}
}

func TestPublicTopicMatchesPascal(t *testing.T) {
	const want = "091bfaa88c73a1ee6fac3aeaa3fc168ee63613c5520cb40675cef310e7580739"
	for _, id := range []string{"123 456 789 012", "987654321012"} {
		got, err := PublicTopic(id)
		if err != nil || got != want {
			t.Fatalf("PublicTopic(%q) = %q, %v; want %q", id, got, err, want)
		}
	}
	if _, err := PublicTopic("123"); err == nil {
		t.Fatal("invalid device ID accepted")
	}
}

func TestNtfyPostRateLimitMetadata(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Retry-After", "17")
		w.WriteHeader(http.StatusTooManyRequests)
	}))
	defer server.Close()
	client := NewHTTPWSChannelClient(nil)
	code, err := client.PostText(t.Context(), server.URL, nil, "fixture")
	limited, ok := err.(*ntfyRateLimit)
	if code != 429 || !ok || ntfyRetryDelay(limited.retryAfter, time.Now()) != 17*time.Second {
		t.Fatalf("rate limit metadata lost: %d, %v", code, err)
	}
	_, err = client.DialWS(t.Context(), "ws"+strings.TrimPrefix(server.URL, "http"))
	if handshake, ok := err.(*httpws.WSHandshakeError); !ok || handshake.StatusCode != 429 || handshake.RetryAfter != "17" {
		t.Fatalf("WebSocket rate limit metadata lost: %v", err)
	}
}

func TestRelayTransportURLParityWithPascal(t *testing.T) {
	got, err := RelayTransportURL("wss://nos.lol")
	if err != nil || got != "https://nos.lol" {
		t.Fatalf("RelayTransportURL = %q, %v; want https://nos.lol", got, err)
	}
	ws, err := RelayWebSocketURL(got)
	if err != nil || ws != "wss://nos.lol" {
		t.Fatalf("RelayWebSocketURL = %q, %v; want wss://nos.lol", ws, err)
	}
}

func TestOPAQUEAdmissionExchangeAndSealedPayload(t *testing.T) {
	binding := PublicBinding("Nostr|https://nos.lol", strings.Repeat("a", 64), "AAAAAAAAAAAAAAAAAAAAAA==", "BBBB", "CCCC")
	password, err := crypto.GenerateTemporaryPassword()
	if err != nil {
		t.Fatal(err)
	}

	rx, offer, err := NewReceiverExchange("Office-Mac", password, binding)
	if err != nil {
		t.Fatal(err)
	}
	defer rx.Close()

	tx, err := NewAssistantExchange("Tech-Desk")
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Close()
	if err := tx.BindTransport(binding); err != nil {
		t.Fatal(err)
	}

	step, reply := tx.Accept(offer)
	if step != StepAwaitingPassword || reply != "" || tx.PeerName() != "Office-Mac" {
		t.Fatalf("after offer: step=%v reply=%q peer=%q", step, reply, tx.PeerName())
	}

	req, err := tx.SupplyPassword(password)
	if err != nil {
		t.Fatal(err)
	}

	step, resp := rx.Accept(req)
	if step != StepAwaitingProof || !strings.HasPrefix(resp, "admit-response ") {
		t.Fatalf("after request: step=%v resp=%q", step, resp)
	}

	step, proof := tx.Accept(resp)
	if step != StepAwaitingConfirmation || !strings.HasPrefix(proof, "admit-proof ") {
		t.Fatalf("after response: step=%v proof=%q", step, proof)
	}

	step, confirm := rx.Accept(proof)
	if step != StepGranted || confirm != "admit-ok" {
		t.Fatalf("after proof: step=%v confirm=%q", step, confirm)
	}

	step, _ = tx.Accept(confirm)
	if step != StepGranted {
		t.Fatalf("after ok: step=%v", step)
	}

	sealed, err := SealPublicPayload(rx.SessionKey(), FormatTailcatOffer("tc1-mock-address"))
	if err != nil {
		t.Fatal(err)
	}
	opened, err := OpenPublicPayload(tx.SessionKey(), sealed)
	if err != nil {
		t.Fatal(err)
	}
	tcAddr, ok := ParseTailcatOffer(opened)
	if !ok || tcAddr != "tc1-mock-address" {
		t.Fatalf("ParseTailcatOffer(%q) = %q, %v", opened, tcAddr, ok)
	}

	// Wrong password must be refused!
	rx2, offer2, err := NewReceiverExchange("Office-Mac", password, binding)
	if err != nil {
		t.Fatal(err)
	}
	defer rx2.Close()
	txBad, _ := NewAssistantExchange("Tech-Desk")
	defer txBad.Close()
	_ = txBad.BindTransport(binding)
	txBad.Accept(offer2)
	reqBad, _ := txBad.SupplyPassword("WRONGPW1")
	_, resp2 := rx2.Accept(reqBad)
	badStep, _ := txBad.Accept(resp2)
	if badStep != StepRefused {
		t.Fatalf("expected wrong password to fail on client finish, got %v", badStep)
	}
}

// mockHub simulates both a Nostr relay (REQ/EOSE/EVENT) and an ntfy server (/ws + HTTP POST) in memory!
type mockHub struct {
	mu              sync.Mutex
	nostrSubs       map[*mockWSSession]string // ws -> subID
	ntfySubs        map[*mockWSSession]string // ws -> topic
	blockNostr      bool
	dropNostrEvents bool
	rejectNtfyData  bool
	rejectedAt      time.Time
	retriedAt       time.Time
	rejectedBody    string
}

func newMockHub(blockNostr bool) *mockHub {
	return &mockHub{
		nostrSubs:  make(map[*mockWSSession]string),
		ntfySubs:   make(map[*mockWSSession]string),
		blockNostr: blockNostr,
	}
}

type mockWSSession struct {
	hub    *mockHub
	isNtfy bool
	topic  string
	rx     chan string
	closed chan struct{}
	once   sync.Once
}

func (w *mockWSSession) SendText(_ context.Context, text string) error {
	if w.isNtfy {
		return nil
	}
	var arr []json.RawMessage
	if err := json.Unmarshal([]byte(text), &arr); err != nil || len(arr) < 2 {
		return nil
	}
	var kind string
	_ = json.Unmarshal(arr[0], &kind)
	switch kind {
	case "REQ":
		var subID string
		_ = json.Unmarshal(arr[1], &subID)
		w.hub.mu.Lock()
		w.hub.nostrSubs[w] = subID
		w.hub.mu.Unlock()
		eose, _ := json.Marshal([]any{"EOSE", subID})
		select {
		case w.rx <- string(eose):
		case <-w.closed:
		}
	case "EVENT":
		if w.hub.dropNostrEvents {
			return nil
		}
		w.hub.mu.Lock()
		targets := make([]struct {
			ws  *mockWSSession
			sub string
		}, 0, len(w.hub.nostrSubs))
		for peerWS, sub := range w.hub.nostrSubs {
			targets = append(targets, struct {
				ws  *mockWSSession
				sub string
			}{peerWS, sub})
		}
		w.hub.mu.Unlock()
		for _, t := range targets {
			evFrame := `["EVENT",` + strconvQuote(t.sub) + `,` + string(arr[1]) + `]`
			select {
			case t.ws.rx <- evFrame:
			case <-t.ws.closed:
			default:
			}
		}
	}
	return nil
}

func strconvQuote(s string) string {
	b, _ := json.Marshal(s)
	return string(b)
}

func (w *mockWSSession) ReceiveText(ctx context.Context) (string, error) {
	select {
	case msg := <-w.rx:
		return msg, nil
	case <-w.closed:
		return "", context.Canceled
	case <-ctx.Done():
		return "", ctx.Err()
	}
}

func (w *mockWSSession) Close() error {
	w.once.Do(func() {
		close(w.closed)
		w.hub.mu.Lock()
		delete(w.hub.nostrSubs, w)
		delete(w.hub.ntfySubs, w)
		w.hub.mu.Unlock()
	})
	return nil
}

func (h *mockHub) DialWS(ctx context.Context, wsURL string) (WSSession, error) {
	if strings.Contains(wsURL, "/la-v1-") && strings.HasSuffix(wsURL, "/ws") {
		trimmed := strings.TrimSuffix(wsURL, "/ws")
		idx := strings.LastIndex(trimmed, "/")
		topic := trimmed[idx+1:]
		ws := &mockWSSession{
			hub:    h,
			isNtfy: true,
			topic:  topic,
			rx:     make(chan string, 64),
			closed: make(chan struct{}),
		}
		h.mu.Lock()
		h.ntfySubs[ws] = topic
		h.mu.Unlock()
		openMsg, _ := json.Marshal(map[string]any{"topic": topic, "event": "open"})
		ws.rx <- string(openMsg)
		return ws, nil
	}
	if h.blockNostr {
		<-ctx.Done()
		return nil, ctx.Err()
	}
	return &mockWSSession{
		hub:    h,
		rx:     make(chan string, 64),
		closed: make(chan struct{}),
	}, nil
}

func (h *mockHub) PostText(_ context.Context, postURL string, _ map[string]string, body string) (int, error) {
	idx := strings.LastIndex(postURL, "/")
	topic := postURL[idx+1:]
	msgFrame, _ := json.Marshal(map[string]any{
		"topic":   topic,
		"event":   "message",
		"message": body,
	})
	h.mu.Lock()
	if h.rejectNtfyData {
		var packet wirePublicPacket
		if json.Unmarshal([]byte(body), &packet) == nil && packet.Kind == "data" {
			if h.rejectedAt.IsZero() {
				h.rejectedAt = time.Now()
				h.rejectedBody = body
				h.mu.Unlock()
				return 429, &ntfyRateLimit{retryAfter: "1"}
			}
			if body == h.rejectedBody && h.retriedAt.IsZero() {
				h.retriedAt = time.Now()
			}
		}
	}
	for ws, subTopic := range h.ntfySubs {
		if subTopic == topic {
			select {
			case ws.rx <- string(msgFrame):
			default:
			}
		}
	}
	h.mu.Unlock()
	return 200, nil
}

func TestEndToEndCoordinatorOverNostrAndNtfyFallback(t *testing.T) {
	for _, tc := range []struct {
		name       string
		blockNostr bool
		rateLimit  bool
		wantRoute  string
	}{
		{name: "NostrPrimaryRelayPinning", blockNostr: false, wantRoute: "Nostr selected"},
		{name: "NtfyStandbyFallback", blockNostr: true, wantRoute: "ntfy selected"},
		{name: "NtfyRateLimitDuringAdmission", blockNostr: true, rateLimit: true, wantRoute: "ntfy selected"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			rxPub, rxPriv, _ := ed25519.GenerateKey(rand.Reader)
			_, txPriv, _ := ed25519.GenerateKey(rand.Reader)
			rxID, _ := PublicIdentity(rxPub)
			pw, err := crypto.GenerateTemporaryPassword()
			if err != nil {
				t.Fatal(err)
			}
			hub := newMockHub(tc.blockNostr)
			hub.rejectNtfyData = tc.rateLimit
			ntfyURL := ""
			if tc.rateLimit {
				ntfyURL = "https://rate-limit-test.invalid"
			}

			ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
			defer cancel()

			rxSess, err := StartReceiver(ctx, ReceiverConfig{
				ID:           rxID,
				LocalName:    "Assisted-Linux",
				LocalAddress: "192.168.1.50",
				ListenPort:   45820,
				Proxied:      false,
				Password:     func() string { return pw },
				PrivKey:      rxPriv,
				NtfyURL:      ntfyURL,
				Relays:       []string{"wss://nos.lol", "wss://relay.primal.net"},
				ProbeTimeout: 250 * time.Millisecond,
				Client:       hub,
				OnStartTailcat: func(_ context.Context) (string, error) {
					return "tc1-ephemeral-server-addr", nil
				},
			})
			if err != nil {
				t.Fatal(err)
			}
			defer rxSess.Close()

			// Wait until Receiver is attached.
			deadline := time.Now().Add(3 * time.Second)
			for !rxSess.Ready() && time.Now().Before(deadline) {
				time.Sleep(20 * time.Millisecond)
			}
			if !rxSess.Ready() {
				t.Fatal("receiver did not become ready")
			}

			dialSess, err := StartDial(ctx, DialConfig{
				TargetID:      rxID,
				LocalName:     "Technician-Mac",
				PrivKey:       txPriv,
				NtfyURL:       ntfyURL,
				Relays:        []string{"wss://nos.lol", "wss://relay.primal.net"},
				ProbeTimeout:  250 * time.Millisecond,
				AnswerTimeout: 5 * time.Second,
				Client:        hub,
			})
			if err != nil {
				t.Fatal(err)
			}
			defer dialSess.Close()

			// Wait for DialAwaitingPassword.
			for {
				snap := dialSess.Snapshot()
				if snap.State == DialAwaitingPassword {
					if snap.PeerName != "Assisted-Linux" {
						t.Fatalf("PeerName = %q; want Assisted-Linux", snap.PeerName)
					}
					break
				}
				if snap.State == DialFailed {
					t.Fatalf("dial failed early: %s", snap.Detail)
				}
				if ctx.Err() != nil {
					t.Fatal("timed out waiting for DialAwaitingPassword")
				}
				time.Sleep(20 * time.Millisecond)
			}

			if !dialSess.SupplyPassword(pw) {
				t.Fatal("SupplyPassword returned false")
			}

			// Wait for DialGranted.
			for {
				snap := dialSess.Snapshot()
				if snap.State == DialGranted {
					if snap.Route != tc.wantRoute {
						t.Fatalf("Route = %q; want %q", snap.Route, tc.wantRoute)
					}
					break
				}
				if snap.State == DialFailed {
					t.Fatalf("dial failed during auth: %s", snap.Detail)
				}
				if ctx.Err() != nil {
					t.Fatal("timed out waiting for DialGranted")
				}
				time.Sleep(20 * time.Millisecond)
			}

			// First sealed offer should be the unproxied local LAN address offer.
			select {
			case offer1 := <-dialSess.Offers():
				ip, port, ok := ParseLocalAddressOffer(offer1)
				if !ok || ip.String() != "192.168.1.50" || port != 45820 {
					t.Fatalf("unexpected first offer: %q", offer1)
				}
			case <-ctx.Done():
				t.Fatal("timed out waiting for local address offer")
			}

			// Request Tailcat fallback and receive the sealed Tailcat address!
			if !dialSess.RequestTailcat() {
				t.Fatal("RequestTailcat returned false")
			}
			select {
			case offer2 := <-dialSess.Offers():
				tcAddr, ok := ParseTailcatOffer(offer2)
				if !ok || tcAddr != "tc1-ephemeral-server-addr" {
					t.Fatalf("unexpected Tailcat offer: %q", offer2)
				}
			case <-ctx.Done():
				t.Fatal("timed out waiting for Tailcat offer")
			}
			if tc.rateLimit {
				hub.mu.Lock()
				retried := hub.retriedAt.Sub(hub.rejectedAt)
				hub.mu.Unlock()
				if retried < time.Second {
					t.Fatalf("rejected packet was not retried after Retry-After: %v", retried)
				}
			}
		})
	}
}

func TestAdmissionLowercaseAndFormattedPassword(t *testing.T) {
	rxPub, _, _ := ed25519.GenerateKey(rand.Reader)
	rxID, _ := PublicIdentity(rxPub)
	binding := strings.Repeat("b", 64)

	rx, offer, err := NewReceiverExchange(rxID, "a39k9psr", binding)
	if err != nil {
		t.Fatalf("NewReceiverExchange lowercase password: %v", err)
	}
	defer rx.Close()

	tx, err := NewAssistantExchange("Tech-Desk")
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Close()
	if err := tx.BindTransport(binding); err != nil {
		t.Fatal(err)
	}
	if step, _ := tx.Accept(offer); step != StepAwaitingPassword {
		t.Fatalf("expected StepAwaitingPassword, got %v", step)
	}

	// Malformed password format must return an error without aborting StepAwaitingPassword.
	if _, err := tx.SupplyPassword("bad!"); err == nil {
		t.Fatal("expected malformed password to fail")
	}
	if tx.Step() != StepAwaitingPassword {
		t.Fatalf("Step after malformed SupplyPassword = %v; want StepAwaitingPassword", tx.Step())
	}

	// Formatted/uppercase password must normalize to "a39k9psr" and grant OPAQUE admission.
	req, err := tx.SupplyPassword("A39K-9PSR")
	if err != nil {
		t.Fatalf("SupplyPassword(A39K-9PSR): %v", err)
	}
	rxStep, resp := rx.Accept(req)
	if rxStep != StepAwaitingProof || !strings.HasPrefix(resp, "admit-response ") {
		t.Fatalf("after request: step=%v resp=%q", rxStep, resp)
	}
	txStep, proof := tx.Accept(resp)
	if txStep != StepAwaitingConfirmation || !strings.HasPrefix(proof, "admit-proof ") {
		t.Fatalf("after response: step=%v proof=%q", txStep, proof)
	}
	rxStep, confirm := rx.Accept(proof)
	if rxStep != StepGranted || confirm != "admit-ok" {
		t.Fatalf("after proof: step=%v confirm=%q", rxStep, confirm)
	}
	txStep, _ = tx.Accept(confirm)
	if txStep != StepGranted {
		t.Fatalf("after confirm: txStep=%v", txStep)
	}
}

func TestRouterAssistantFallbackWhenNostrRegisteredAndReceiverKeepsPrimary(t *testing.T) {
	rxPub, rxPriv, _ := ed25519.GenerateKey(rand.Reader)
	_, txPriv, _ := ed25519.GenerateKey(rand.Reader)
	rxID, _ := PublicIdentity(rxPub)
	pw := "a39k9psr"

	// Part 1: Assistant falls back to ntfy after ProbeTimeout even if Nostr Registered() == true.
	hub := newMockHub(false)
	hub.dropNostrEvents = true

	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()

	rxSess, err := StartReceiver(ctx, ReceiverConfig{
		ID:           rxID,
		LocalName:    "Assisted-Registered",
		Password:     func() string { return pw },
		PrivKey:      rxPriv,
		Relays:       []string{"wss://nos.lol"},
		ProbeTimeout: 100 * time.Millisecond,
		Client:       hub,
	})
	if err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(3 * time.Second)
	for !rxSess.Ready() && time.Now().Before(deadline) {
		time.Sleep(15 * time.Millisecond)
	}
	if !rxSess.Ready() {
		rxSess.Close()
		t.Fatal("receiver not ready")
	}

	dialSess, err := StartDial(ctx, DialConfig{
		TargetID:      rxID,
		LocalName:     "Tech-Fallback",
		PrivKey:       txPriv,
		Relays:        []string{"wss://nos.lol"},
		ProbeTimeout:  150 * time.Millisecond,
		AnswerTimeout: 5 * time.Second,
		Client:        hub,
	})
	if err != nil {
		rxSess.Close()
		t.Fatal(err)
	}
	for {
		snap := dialSess.Snapshot()
		if snap.State == DialAwaitingPassword {
			break
		}
		if snap.State == DialFailed || ctx.Err() != nil {
			dialSess.Close()
			rxSess.Close()
			t.Fatalf("expected DialAwaitingPassword after ntfy fallback, got %+v (%v)", snap, ctx.Err())
		}
		time.Sleep(15 * time.Millisecond)
	}
	if !dialSess.SupplyPassword(pw) {
		t.Fatal("SupplyPassword returned false")
	}
	for {
		snap := dialSess.Snapshot()
		if snap.State == DialGranted {
			if snap.Route != "ntfy selected" {
				t.Fatalf("Route = %q; want ntfy selected", snap.Route)
			}
			break
		}
		if snap.State == DialFailed || ctx.Err() != nil {
			t.Fatalf("expected DialGranted on ntfy, got %+v (%v)", snap, ctx.Err())
		}
		time.Sleep(15 * time.Millisecond)
	}
	dialSess.Close()
	rxSess.Close()

	// Part 2: Receiver must keep primary Nostr alive past ProbeTimeout and still answer on Nostr.
	nostrHub := newMockHub(false)
	rx2, err := StartReceiver(ctx, ReceiverConfig{
		ID:           rxID,
		LocalName:    "Receiver-Stays-Nostr",
		Password:     func() string { return pw },
		PrivKey:      rxPriv,
		Relays:       []string{"wss://nos.lol"},
		ProbeTimeout: 100 * time.Millisecond,
		Client:       nostrHub,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer rx2.Close()
	for !rx2.Ready() && time.Now().Before(deadline) {
		time.Sleep(15 * time.Millisecond)
	}
	// Sleep > 2x ProbeTimeout while idle; Receiver must NOT fall back and kill Nostr!
	time.Sleep(260 * time.Millisecond)
	if strings.Contains(rx2.RouteDescription(), "fallback") {
		t.Fatalf("Receiver must not fall back when idle; routeDesc=%q", rx2.RouteDescription())
	}

	dial2, err := StartDial(ctx, DialConfig{
		TargetID:      rxID,
		LocalName:     "Tech-Nostr",
		PrivKey:       txPriv,
		Relays:        []string{"wss://nos.lol"},
		ProbeTimeout:  500 * time.Millisecond,
		AnswerTimeout: 5 * time.Second,
		Client:        nostrHub,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer dial2.Close()
	for {
		snap := dial2.Snapshot()
		if snap.State == DialAwaitingPassword {
			break
		}
		if snap.State == DialFailed || ctx.Err() != nil {
			t.Fatalf("Dial2 failed waiting for password over Nostr: %+v (%v)", snap, ctx.Err())
		}
		time.Sleep(15 * time.Millisecond)
	}
	if !dial2.SupplyPassword(pw) {
		t.Fatal("dial2.SupplyPassword failed")
	}
	for {
		snap := dial2.Snapshot()
		if snap.State == DialGranted {
			if snap.Route != "Nostr selected" {
				t.Fatalf("dial2.Route = %q; want Nostr selected", snap.Route)
			}
			break
		}
		if snap.State == DialFailed || ctx.Err() != nil {
			t.Fatalf("dial2 failed during auth: %+v (%v)", snap, ctx.Err())
		}
		time.Sleep(15 * time.Millisecond)
	}
}
