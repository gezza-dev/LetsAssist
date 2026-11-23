package rendezvous

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/config"
	"github.com/LetsAssistProject/letsassist/internal/crypto"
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

func TestPublicBindingBytes(t *testing.T) {
	const topic = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	const attempt = "AAECAwQFBgcICQoLDA0ODw=="
	for _, backend := range []string{
		"Nostr|https://relay.example/path?x=1&y=2",
		"MQTT|https://broker.hivemq.com:8884/mqtt",
	} {
		want := `["LetsAssist/public-rendezvous/admission/v1", "` + backend + `", "` + topic + `", "` + attempt + `", "receiver", "assistant"]`
		if got := PublicBinding(backend, topic, attempt, "receiver", "assistant"); got != want {
			t.Errorf("PublicBinding(%q) = %q; want %q", backend, got, want)
		}
	}
}

func TestPublicTopicV2IsolatedPerID(t *testing.T) {
	t1, err := PublicTopic("123 456 789 012")
	if err != nil {
		t.Fatal(err)
	}
	t1Plain, err := PublicTopic("123456789012")
	if err != nil {
		t.Fatal(err)
	}
	if t1 != t1Plain || len(t1) != 64 {
		t.Fatalf("expected deterministic 64-hex topic, got %q vs %q", t1, t1Plain)
	}
	t2, err := PublicTopic("987654321012")
	if err != nil {
		t.Fatal(err)
	}
	if t1 == t2 {
		t.Fatalf("distinct device IDs produced identical topic %q", t1)
	}
	if _, err := PublicTopic("123"); err == nil {
		t.Fatal("invalid device ID accepted")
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

// mockHub simulates both Nostr relays (REQ/EOSE/EVENT) and MQTT-over-WSS brokers in memory.
type mockHub struct {
	mu              sync.Mutex
	nostrSubs       map[*mockWSSession]string          // ws -> subID
	mqttSubs        map[string]map[*mockMQTTConn]string // brokerURL -> (conn -> topic)
	blockNostr      bool
	dropNostrEvents bool
	blockedMQTTURL  string
	requireMQTTAuth map[string][2]string // brokerURL -> {user, pass}
}

func newMockHub(blockNostr bool) *mockHub {
	return &mockHub{
		nostrSubs:       make(map[*mockWSSession]string),
		mqttSubs:        make(map[string]map[*mockMQTTConn]string),
		blockNostr:      blockNostr,
		requireMQTTAuth: make(map[string][2]string),
	}
}

type mockWSSession struct {
	hub    *mockHub
	rx     chan string
	closed chan struct{}
	once   sync.Once
}

func (w *mockWSSession) SendText(_ context.Context, text string) error {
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
		w.hub.mu.Unlock()
	})
	return nil
}

type mockMQTTConn struct {
	hub       *mockHub
	brokerURL string
	dec       mqttStreamDecoder
	rx        chan []byte
	closed    chan struct{}
	once      sync.Once
}

func (m *mockMQTTConn) enqueue(pkt []byte) {
	select {
	case m.rx <- pkt:
	case <-m.closed:
	default:
	}
}

func parseMockMQTTConnectAuth(body []byte) (user, pass string, ok bool) {
	// Variable header: protoName (2+4=6), level (1), flags (1), keepAlive (2) => offset 10
	if len(body) < 12 {
		return "", "", false
	}
	flags := body[7]
	off := 10
	readStr := func() (string, bool) {
		if off+2 > len(body) {
			return "", false
		}
		l := int(binary.BigEndian.Uint16(body[off : off+2]))
		off += 2
		if off+l > len(body) {
			return "", false
		}
		s := string(body[off : off+l])
		off += l
		return s, true
	}
	if _, ok := readStr(); !ok { // ClientID
		return "", "", false
	}
	if flags&0x80 != 0 {
		u, ok := readStr()
		if !ok {
			return "", "", false
		}
		user = u
	}
	if flags&0x40 != 0 {
		p, ok := readStr()
		if !ok {
			return "", "", false
		}
		pass = p
	}
	return user, pass, true
}

func (m *mockMQTTConn) SendBinary(_ context.Context, data []byte) error {
	frames, err := m.dec.Push(data)
	if err != nil {
		return err
	}
	for _, f := range frames {
		switch f.PacketType {
		case mqttPktConnect:
			user, pass, ok := parseMockMQTTConnectAuth(f.Body)
			if !ok {
				m.enqueue([]byte{mqttPktConnAck, 0x02, 0x00, 0x02})
				continue
			}
			m.hub.mu.Lock()
			reqAuth, needAuth := m.hub.requireMQTTAuth[m.brokerURL]
			m.hub.mu.Unlock()
			if needAuth && (user != reqAuth[0] || pass != reqAuth[1]) {
				m.enqueue([]byte{mqttPktConnAck, 0x02, 0x00, 0x05})
				continue
			}
			m.enqueue([]byte{mqttPktConnAck, 0x02, 0x00, 0x00})

		case mqttPktSubscribe:
			if len(f.Body) < 5 {
				continue
			}
			pktID := binary.BigEndian.Uint16(f.Body[0:2])
			tlen := int(binary.BigEndian.Uint16(f.Body[2:4]))
			if 4+tlen > len(f.Body) {
				continue
			}
			topic := string(f.Body[4 : 4+tlen])
			m.hub.mu.Lock()
			if m.hub.mqttSubs[m.brokerURL] == nil {
				m.hub.mqttSubs[m.brokerURL] = make(map[*mockMQTTConn]string)
			}
			m.hub.mqttSubs[m.brokerURL][m] = topic
			m.hub.mu.Unlock()
			var subAck [5]byte
			subAck[0] = mqttPktSubAck
			subAck[1] = 3
			binary.BigEndian.PutUint16(subAck[2:4], pktID)
			subAck[4] = 0x00
			m.enqueue(subAck[:])

		case mqttPktPublish:
			topic, payload, _, err := mqttParsePublish(f.Flags, f.Body)
			if err != nil {
				continue
			}
			fwd, err := mqttEncodePublishQoS0(topic, []byte(payload))
			if err != nil {
				continue
			}
			m.hub.mu.Lock()
			var targets []*mockMQTTConn
			for peer, subTopic := range m.hub.mqttSubs[m.brokerURL] {
				if subTopic == topic {
					targets = append(targets, peer)
				}
			}
			m.hub.mu.Unlock()
			for _, peer := range targets {
				peer.enqueue(fwd)
			}

		case mqttPktPingReq:
			m.enqueue([]byte{mqttPktPingResp, 0x00})
		}
	}
	return nil
}

func (m *mockMQTTConn) ReceiveBinary(ctx context.Context) ([]byte, error) {
	select {
	case pkt := <-m.rx:
		return pkt, nil
	case <-m.closed:
		return nil, context.Canceled
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func (m *mockMQTTConn) Close() error {
	m.once.Do(func() {
		close(m.closed)
		m.dec.Clear()
		m.hub.mu.Lock()
		if subs := m.hub.mqttSubs[m.brokerURL]; subs != nil {
			delete(subs, m)
		}
		m.hub.mu.Unlock()
	})
	return nil
}

func (h *mockHub) DialWS(ctx context.Context, _ string) (WSSession, error) {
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

func (h *mockHub) DialWSBinary(_ context.Context, wsURL string, subprotocols []string) (WSBinarySession, error) {
	if len(subprotocols) == 0 || subprotocols[0] != "mqtt" {
		return nil, errors.New("missing mqtt WebSocket subprotocol")
	}
	h.mu.Lock()
	blocked := h.blockedMQTTURL != "" && wsURL == h.blockedMQTTURL
	h.mu.Unlock()
	if blocked {
		return nil, errors.New("proxy blocked non-443 MQTT port")
	}
	return &mockMQTTConn{
		hub:       h,
		brokerURL: wsURL,
		rx:        make(chan []byte, 64),
		closed:    make(chan struct{}),
	}, nil
}

func TestEndToEndCoordinatorOverNostrAndMQTTFallback(t *testing.T) {
	for _, tc := range []struct {
		name           string
		blockNostr     bool
		blockedMQTTURL string
		wantRoute      string
	}{
		{name: "NostrPrimaryRelayPinning", blockNostr: false, wantRoute: "Nostr selected"},
		{name: "MQTTStandbyFallback", blockNostr: true, wantRoute: "MQTT selected"},
		{name: "MQTTMultiBrokerFailover", blockNostr: true, blockedMQTTURL: "wss://broker.hivemq.com:8884/mqtt", wantRoute: "MQTT selected"},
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
			hub.blockedMQTTURL = tc.blockedMQTTURL
			hub.requireMQTTAuth["wss://public.cloud.shiftr.io/mqtt"] = [2]string{"public", "public"}

			brokers := []config.MQTTBroker{
				{URL: "wss://broker.hivemq.com:8884/mqtt"},
				{URL: "wss://public.cloud.shiftr.io/mqtt", Username: "public", Password: "public"},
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
				Relays:       []string{"wss://nos.lol", "wss://relay.primal.net"},
				MQTTBrokers:  brokers,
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
				Relays:        []string{"wss://nos.lol", "wss://relay.primal.net"},
				MQTTBrokers:   brokers,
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

	// Part 1: Assistant falls back to MQTT after ProbeTimeout even if Nostr Registered() == true.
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
			t.Fatalf("expected DialAwaitingPassword after MQTT fallback, got %+v (%v)", snap, ctx.Err())
		}
		time.Sleep(15 * time.Millisecond)
	}
	if !dialSess.SupplyPassword(pw) {
		t.Fatal("SupplyPassword returned false")
	}
	for {
		snap := dialSess.Snapshot()
		if snap.State == DialGranted {
			if snap.Route != "MQTT selected" {
				t.Fatalf("Route = %q; want MQTT selected", snap.Route)
			}
			break
		}
		if snap.State == DialFailed || ctx.Err() != nil {
			t.Fatalf("expected DialGranted on MQTT, got %+v (%v)", snap, ctx.Err())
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
