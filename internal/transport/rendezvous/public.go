package rendezvous

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/crypto"
	"github.com/LetsAssistProject/letsassist/pkg/httpws"
)

// Backend identifies the public rendezvous transport backend.
type Backend int

const (
	BackendNostr Backend = iota
	BackendNtfy
)

func (b Backend) Name() string {
	if b == BackendNostr {
		return "Nostr"
	}
	return "ntfy"
}

// EventKind identifies a router-level rendezvous lifecycle or envelope event.
type EventKind int

const (
	EventRegistered EventKind = iota
	EventSessionRequest
	EventPeerReady
	EventEnvelope
	EventPeerGone
	EventClosed
	EventError
)

// Event represents one authenticated event emitted by PublicSocket / Router.
type Event struct {
	Kind    EventKind
	Payload string
	Binding string
}

// WSSession abstracts a live WebSocket stream (implemented by pkg/httpws.WSConn and unit-test mocks).
type WSSession interface {
	SendText(ctx context.Context, text string) error
	ReceiveText(ctx context.Context) (string, error)
	Close() error
}

// ChannelClient abstracts WebSocket dialing and HTTP POST publishing (backed by pkg/httpws.Client).
type ChannelClient interface {
	DialWS(ctx context.Context, wsURL string) (WSSession, error)
	PostText(ctx context.Context, postURL string, headers map[string]string, body string) (int, error)
}

// HTTPWSChannelClient adapts pkg/httpws.Client (with fail-closed pkg/proxy routing) to ChannelClient.
type HTTPWSChannelClient struct {
	Client *httpws.Client
}

func NewHTTPWSChannelClient(c *httpws.Client) *HTTPWSChannelClient {
	if c == nil {
		c = httpws.NewClient()
	}
	return &HTTPWSChannelClient{Client: c}
}

func (h *HTTPWSChannelClient) DialWS(ctx context.Context, wsURL string) (WSSession, error) {
	return h.Client.DialWebSocket(ctx, wsURL, httpws.WSOptions{
		Timeout:    12 * time.Second,
		MaxMessage: 16384,
	})
}

func (h *HTTPWSChannelClient) PostText(ctx context.Context, postURL string, headers map[string]string, body string) (int, error) {
	resp, err := h.Client.Do(ctx, httpws.Request{
		Method:      "POST",
		URL:         postURL,
		Headers:     headers,
		Body:        []byte(body),
		ClearBody:   false,
		Timeout:     12 * time.Second,
		MaxResponse: 16384,
	})
	if err != nil {
		return 0, err
	}
	defer resp.Clear()
	if resp.StatusCode == http.StatusTooManyRequests {
		return resp.StatusCode, &ntfyRateLimit{retryAfter: resp.Header.Get("Retry-After")}
	}
	return resp.StatusCode, nil
}

type ntfyRateLimit struct{ retryAfter string }

func (e *ntfyRateLimit) Error() string {
	if e.retryAfter != "" {
		if delay := ntfyRetryDelay(e.retryAfter, time.Now()); delay > 0 {
			return fmt.Sprintf("ntfy HTTP 429 (Too Many Requests), retry in %s", delay.Round(time.Second))
		}
	}
	return "ntfy HTTP 429 (Too Many Requests)"
}

// Receiver and assistant workers in the same process share the relay's quota.
var ntfyCooldowns = struct {
	sync.Mutex
	until map[string]time.Time
}{until: make(map[string]time.Time)}

func ntfyCooldownRemaining(relay string) time.Duration {
	ntfyCooldowns.Lock()
	until := ntfyCooldowns.until[relay]
	ntfyCooldowns.Unlock()
	return max(0, time.Until(until))
}

func ntfyRetryDelay(value string, now time.Time) time.Duration {
	value = strings.TrimSpace(value)
	if seconds, err := strconv.ParseInt(value, 10, 64); err == nil && seconds >= 0 {
		return time.Duration(min(seconds, int64((1<<63-1)/time.Second))) * time.Second
	}
	if date, err := http.ParseTime(value); err == nil {
		return max(0, date.Sub(now))
	}
	return 10 * time.Second
}

func (w *channelWorker) pauseNtfy(retryAfter string) {
	now := time.Now()
	until := now.Add(max(time.Second, ntfyRetryDelay(retryAfter, now)))
	ntfyCooldowns.Lock()
	for url, expiry := range ntfyCooldowns.until {
		if !expiry.After(now) {
			delete(ntfyCooldowns.until, url)
		}
	}
	if until.After(ntfyCooldowns.until[w.canonicalURL]) {
		ntfyCooldowns.until[w.canonicalURL] = until
	}
	ntfyCooldowns.Unlock()
	w.owner.notifyWake()
}

func (w *channelWorker) ntfyPauseRemaining() time.Duration {
	if w.owner.backend != BackendNtfy {
		return 0
	}
	return ntfyCooldownRemaining(w.canonicalURL)
}

type pendingPacket struct {
	raw     string
	id      string
	next    time.Time
	tries   int
	expires int64
}

type inboxItem struct {
	source string
	raw    string
}

type channelWorker struct {
	owner        *PublicSocket
	canonicalURL string // e.g. "https://nos.lol" or "https://ntfy.sh"
	wsURL        string // e.g. "wss://nos.lol" or "wss://ntfy.sh/la-v1-.../ws"
	incoming     string
	outgoing     string
	secret       [32]byte
	subID        string

	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup

	mu      sync.Mutex
	ready   bool
	failure string
	outbox  chan string
}

func newChannelWorker(owner *PublicSocket, canonicalURL, wsURL, incoming, outgoing string) (*channelWorker, error) {
	var sec [32]byte
	if _, err := rand.Read(sec[:]); err != nil {
		return nil, err
	}
	secHex := hex.EncodeToString(sec[:])
	parentCtx := context.Background()
	if owner != nil && owner.ctx != nil {
		parentCtx = owner.ctx
	}
	ctx, cancel := context.WithCancel(parentCtx)
	w := &channelWorker{
		owner:        owner,
		canonicalURL: canonicalURL,
		wsURL:        wsURL,
		incoming:     incoming,
		outgoing:     outgoing,
		secret:       sec,
		subID:        secHex[:16],
		ctx:          ctx,
		cancel:       cancel,
		outbox:       make(chan string, 32),
	}
	w.wg.Add(1)
	go w.run()
	return w, nil
}

func (w *channelWorker) isReady() bool {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.ready
}

func (w *channelWorker) setReady(v bool, fail string) {
	w.mu.Lock()
	w.ready = v
	if fail != "" {
		w.failure = fail
	}
	w.mu.Unlock()
	w.owner.notifyWake()
}

func (w *channelWorker) queue(raw string) {
	select {
	case w.outbox <- raw:
	default:
	}
}

func (w *channelWorker) stop() {
	w.cancel()
	w.wg.Wait()
}

func (w *channelWorker) run() {
	defer w.wg.Done()
	for {
		if w.ctx.Err() != nil {
			return
		}
		backoff := 2 * time.Second
		sessionErr := w.runOnce(&backoff)
		if sessionErr != nil {
			w.setReady(false, sessionErr.Error())
		} else {
			w.setReady(false, "")
		}
		if w.ctx.Err() != nil {
			return
		}
		timer := time.NewTimer(max(backoff, w.ntfyPauseRemaining()))
		select {
		case <-w.ctx.Done():
			timer.Stop()
			return
		case <-timer.C:
		}
	}
}

func (w *channelWorker) drainOutbox() {
	for {
		select {
		case <-w.outbox:
		default:
			return
		}
	}
}

func (w *channelWorker) runOnce(backoff *time.Duration) error {
	w.drainOutbox()
	if pause := w.ntfyPauseRemaining(); pause > 0 {
		*backoff = pause
		return &ntfyRateLimit{}
	}
	ws, err := w.owner.client.DialWS(w.ctx, w.wsURL)
	if err != nil {
		var handshake *httpws.WSHandshakeError
		if w.owner.backend == BackendNtfy && errors.As(err, &handshake) && handshake.StatusCode == http.StatusTooManyRequests {
			w.pauseNtfy(handshake.RetryAfter)
		}
		return err
	}
	defer ws.Close()

	if w.owner.backend == BackendNostr {
		reqFilter := map[string]any{
			"kinds": []int{29382},
			"#t":    []string{w.owner.topic},
			"limit": 0,
		}
		reqMsg, _ := json.Marshal([]any{"REQ", w.subID, reqFilter})
		if err := ws.SendText(w.ctx, string(reqMsg)); err != nil {
			return err
		}
	}

	confirmDeadline := time.Now().Add(12 * time.Second)

	// Dedicated reader goroutine feeds wsRx so we can multiplex WS reads and outbound publishes cleanly!
	type wsRead struct {
		msg string
		err error
	}
	wsRx := make(chan wsRead, 16)
	readCtx, cancelRead := context.WithCancel(w.ctx)
	defer cancelRead()
	go func() {
		for {
			msg, rerr := ws.ReceiveText(readCtx)
			select {
			case wsRx <- wsRead{msg: msg, err: rerr}:
			case <-readCtx.Done():
				return
			}
			if rerr != nil {
				return
			}
		}
	}()

	confirmTimer := time.NewTimer(time.Until(confirmDeadline))
	defer confirmTimer.Stop()
	retryTimer := time.NewTimer(time.Hour)
	retryTimer.Stop()
	defer retryTimer.Stop()
	var blockedPacket string

	for {
		var outCh <-chan string
		var retryCh <-chan time.Time
		if pause := w.ntfyPauseRemaining(); pause > 0 {
			retryTimer.Reset(pause)
			retryCh = retryTimer.C
		} else if blockedPacket != "" {
			// Retry the rejected POST before newer packets on the same route.
			retryTimer.Reset(0)
			retryCh = retryTimer.C
		} else if w.isReady() {
			outCh = w.outbox
		}

		select {
		case <-w.ctx.Done():
			return nil

		case <-confirmTimer.C:
			if !w.isReady() {
				return errors.New("subscription confirmation timed out")
			}

		case <-retryCh:
			if blockedPacket == "" || w.ntfyPauseRemaining() > 0 {
				continue
			}
			packet := blockedPacket
			blockedPacket = ""
			if err := w.publishNtfy(packet, &blockedPacket); err != nil {
				return err
			}

		case raw := <-outCh:
			if w.owner.backend == BackendNtfy {
				if err := w.publishNtfy(raw, &blockedPacket); err != nil {
					if code, ok := err.(ntfyPOSTError); ok && (code == 401 || code == 403) {
						*backoff = 60 * time.Second
					}
					return err
				}
				continue
			}
			var expCheck struct {
				Expires int64 `json:"expires"`
			}
			if err := json.Unmarshal([]byte(raw), &expCheck); err != nil || expCheck.Expires <= nowUnixSeconds() {
				continue
			}
			signedEvent, err := crypto.SignNostrRendezvousEvent(
				w.secret,
				w.owner.topic,
				raw,
				uint64(nowUnixSeconds()),
				uint64(expCheck.Expires),
			)
			if err != nil {
				continue
			}
			frame := `["EVENT",` + string(signedEvent) + `]`
			if err := ws.SendText(w.ctx, frame); err != nil {
				return err
			}

		case item := <-wsRx:
			if item.err != nil {
				return item.err
			}
			if len(item.msg) > 16384 {
				continue
			}
			if w.owner.backend == BackendNostr {
				var arr []json.RawMessage
				if err := json.Unmarshal([]byte(item.msg), &arr); err != nil || len(arr) < 2 {
					continue
				}
				var kind string
				if err := json.Unmarshal(arr[0], &kind); err != nil {
					continue
				}
				switch kind {
				case "EOSE":
					var sub string
					if json.Unmarshal(arr[1], &sub) == nil && sub == w.subID {
						w.setReady(true, "")
					}
				case "AUTH", "CLOSED":
					return errors.New("relay requires authentication or closed subscription")
				case "OK":
					if len(arr) >= 3 {
						var okVal bool
						if json.Unmarshal(arr[2], &okVal) == nil && !okVal {
							*backoff = 10 * time.Second
							return errors.New("relay rejected publication")
						}
					}
				case "EVENT":
					if len(arr) == 3 {
						var sub string
						if json.Unmarshal(arr[1], &sub) == nil && sub == w.subID {
							content, err := crypto.VerifyNostrRendezvousEvent(arr[2], w.owner.topic, uint64(nowUnixSeconds()))
							if err == nil && content != "" {
								w.owner.pushIncoming(w.canonicalURL, content)
							}
						}
					}
				}
			} else {
				var obj map[string]json.RawMessage
				if err := json.Unmarshal([]byte(item.msg), &obj); err != nil {
					continue
				}
				var topic, ev string
				if rawT, ok := obj["topic"]; ok {
					_ = json.Unmarshal(rawT, &topic)
				}
				if topic != w.incoming {
					continue
				}
				if rawE, ok := obj["event"]; ok {
					_ = json.Unmarshal(rawE, &ev)
				}
				if ev == "open" {
					w.setReady(true, "")
				} else if ev == "message" {
					if _, hasAtt := obj["attachment"]; !hasAtt {
						var body string
						if rawM, ok := obj["message"]; ok && json.Unmarshal(rawM, &body) == nil {
							w.owner.pushIncoming(w.canonicalURL, body)
						}
					}
				}
			}
		}
	}
}

type ntfyPOSTError int

func (e ntfyPOSTError) Error() string { return fmt.Sprintf("ntfy POST HTTP %d", e) }

func (w *channelWorker) publishNtfy(raw string, blockedPacket *string) error {
	var packet struct {
		Expires int64 `json:"expires"`
	}
	if err := json.Unmarshal([]byte(raw), &packet); err != nil || packet.Expires <= nowUnixSeconds() {
		return nil
	}
	if w.ntfyPauseRemaining() > 0 {
		*blockedPacket = raw
		return nil
	}
	postURL := strings.TrimRight(w.canonicalURL, "/") + "/" + w.outgoing
	code, err := w.owner.client.PostText(w.ctx, postURL, map[string]string{
		"Content-Type": "text/plain; charset=utf-8",
		"Cache":        "no",
		"Firebase":     "no",
	}, raw)
	if code == http.StatusTooManyRequests {
		var limited *ntfyRateLimit
		if !errors.As(err, &limited) {
			limited = &ntfyRateLimit{}
		}
		w.pauseNtfy(limited.retryAfter)
		*blockedPacket = raw
		return nil
	}
	if err != nil {
		return err
	}
	if code != http.StatusOK {
		return ntfyPOSTError(code)
	}
	return nil
}

// PublicSocket implements the signed packet, relay-pinning, ACK/retransmit, and sequence-ordering
// state machine from LetsAssistPublicRendezvous.pas over Nostr or ntfy.
type PublicSocket struct {
	backend   Backend
	role      Role
	id        string
	topic     string
	privKey   ed25519.PrivateKey
	pubKeyB64 string
	client    ChannelClient

	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup

	workers []*channelWorker
	inbox   chan inboxItem
	outCmd  chan string
	wakeCh  chan struct{}
	events  chan Event

	mu          sync.Mutex
	registered  bool
	closed      bool
	failure     string
	sendByeFlag bool
}

type PublicSocketConfig struct {
	Backend Backend
	Role    Role
	ID      string
	PrivKey ed25519.PrivateKey
	Relays  []string
	NtfyURL string // Defaults to "https://ntfy.sh"
	Client  ChannelClient
}

func NewPublicSocket(parent context.Context, cfg PublicSocketConfig) (*PublicSocket, error) {
	digits := DigitsOnly(cfg.ID)
	if len(digits) != 12 {
		return nil, errors.New("invalid 12-digit rendezvous ID")
	}
	if len(cfg.PrivKey) != ed25519.PrivateKeySize {
		return nil, errors.New("invalid Ed25519 private key")
	}
	pub := cfg.PrivKey.Public().(ed25519.PublicKey)
	if cfg.Role == RoleReceiver {
		derived, err := PublicIdentity(pub)
		if err != nil || derived != digits {
			return nil, errors.New("receiver Ed25519 key does not match 12-digit ID")
		}
	}
	topic, err := PublicTopic(digits)
	if err != nil {
		return nil, err
	}
	client := cfg.Client
	if client == nil {
		client = NewHTTPWSChannelClient(nil)
	}

	ctx, cancel := context.WithCancel(parent)
	s := &PublicSocket{
		backend:   cfg.Backend,
		role:      cfg.Role,
		id:        digits,
		topic:     topic,
		privKey:   cfg.PrivKey,
		pubKeyB64: base64.StdEncoding.EncodeToString(pub),
		client:    client,
		ctx:       ctx,
		cancel:    cancel,
		inbox:     make(chan inboxItem, 256),
		outCmd:    make(chan string, 64),
		wakeCh:    make(chan struct{}, 1),
		events:    make(chan Event, 128),
	}

	if cfg.Backend == BackendNostr {
		relays, err := NormalizeNostrRelays(cfg.Relays)
		if err != nil {
			cancel()
			return nil, err
		}
		stopWorkers := func() {
			for _, w := range s.workers {
				w.stop()
			}
		}
		for _, wsRelay := range relays {
			canonURL, err := RelayTransportURL(wsRelay)
			if err != nil {
				stopWorkers()
				cancel()
				return nil, err
			}
			w, err := newChannelWorker(s, canonURL, wsRelay, "", "")
			if err != nil {
				stopWorkers()
				cancel()
				return nil, err
			}
			s.workers = append(s.workers, w)
		}
	} else {
		baseURL := strings.TrimSpace(cfg.NtfyURL)
		if baseURL == "" {
			baseURL = "https://ntfy.sh"
		}
		wsBase, err := RelayWebSocketURL(baseURL)
		if err != nil {
			cancel()
			return nil, err
		}
		baseTopic := "la-v1-" + topic[:32]
		inc := baseTopic + "-assisted"
		out := baseTopic + "-technician"
		if cfg.Role == RoleAssistant {
			inc, out = out, inc
		}
		wsURL := strings.TrimRight(wsBase, "/") + "/" + inc + "/ws"
		w, err := newChannelWorker(s, baseURL, wsURL, inc, out)
		if err != nil {
			cancel()
			return nil, err
		}
		s.workers = append(s.workers, w)
	}

	s.wg.Add(1)
	go s.loop()
	return s, nil
}

func (s *PublicSocket) Events() <-chan Event { return s.events }

func (s *PublicSocket) Registered() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.registered && !s.closed
}

func (s *PublicSocket) SendRelay(payload string) {
	select {
	case s.outCmd <- payload:
	case <-s.ctx.Done():
	}
}

func (s *PublicSocket) Close(sendBye bool) {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return
	}
	s.closed = true
	s.sendByeFlag = sendBye
	s.mu.Unlock()
	s.cancel()
	s.wg.Wait()
	for _, w := range s.workers {
		w.stop()
	}
}

func (s *PublicSocket) notifyWake() {
	select {
	case s.wakeCh <- struct{}{}:
	default:
	}
}

func (s *PublicSocket) pushIncoming(source, raw string) {
	if len(raw) > MaxPublicPacketBytes {
		return
	}
	select {
	case s.inbox <- inboxItem{source: source, raw: raw}:
	default:
	}
}

func (s *PublicSocket) emit(kind EventKind, payload, binding string) {
	select {
	case s.events <- Event{Kind: kind, Payload: payload, Binding: binding}:
	default:
	}
}

func (s *PublicSocket) loop() {
	defer s.wg.Done()

	var (
		attempt        string
		peer           string
		binding        string
		selectedRelay  string
		relayConfirmed bool
		sendSeq        int64
		recvSeq        int64
		pending        []pendingPacket
		seen           = make(map[string]time.Time)
		attempts       = make(map[string]int64)
		reorder        = make(map[int64]string)

		unavailableSince time.Time
		lastActivity     time.Time
		nextDiscover     time.Time
		nextRequest      time.Time
		windowStart      = time.Now()
		discoveries      int
	)

	if s.role == RoleAssistant {
		attempt, _ = FreshNonceB64()
	}

	broadcast := func(raw string) {
		for _, w := range s.workers {
			if w.isReady() && (selectedRelay == "" || w.canonicalURL == selectedRelay) {
				w.queue(raw)
			}
		}
	}

	sendPacket := func(kind, payload string, reliable bool) {
		mid, err := FreshNonceB64()
		if err != nil {
			return
		}
		pkt := PublicPacket{
			Topic:     s.topic,
			Attempt:   attempt,
			Sender:    s.pubKeyB64,
			Recipient: peer,
			MessageID: mid,
			Kind:      kind,
			Payload:   payload,
			Expires:   nowUnixSeconds() + PacketTTLSeconds,
		}
		if kind == "data" {
			sendSeq++
			pkt.Sequence = sendSeq
		}
		raw, err := EncodePublicPacket(pkt, s.privKey)
		if err != nil {
			return
		}
		broadcast(raw)
		if reliable && len(pending) < 32 {
			pending = append(pending, pendingPacket{
				raw:     raw,
				id:      mid,
				next:    time.Now().Add(4 * time.Second),
				tries:   1,
				expires: pkt.Expires,
			})
		}
	}

	resetSession := func() {
		peer = ""
		selectedRelay = ""
		relayConfirmed = false
		binding = ""
		pending = nil
		clear(seen)
		clear(reorder)
		sendSeq = 0
		recvSeq = 0
	}

	var processPacket func(raw, source string)
	processPacket = func(raw, source string) {
		nowSec := nowUnixSeconds()
		pkt, ok := DecodePublicPacket(raw, s.topic, nowSec)
		if !ok || pkt.Sender == s.pubKeyB64 {
			return
		}
		if pkt.Recipient != "" && pkt.Recipient != s.pubKeyB64 {
			return
		}
		now := time.Now()

		if s.role == RoleReceiver && pkt.Kind == "discover" && pkt.Recipient == "" {
			if pkt.Attempt != attempt {
				if _, seenAtt := attempts[pkt.Attempt]; seenAtt {
					return
				}
			}
			if peer == pkt.Sender && pkt.Attempt != attempt {
				s.emit(EventPeerGone, "", binding)
				resetSession()
			}
			if peer != "" && (pkt.Attempt != attempt || pkt.Sender != peer) {
				return
			}
			if peer == "" {
				if now.Sub(windowStart) > time.Minute {
					windowStart = now
					discoveries = 0
				}
				if discoveries >= 6 || now.Before(nextRequest) || len(attempts) >= 512 {
					return
				}
				discoveries++
				nextRequest = now.Add(time.Second)
				resetSession()
				attempts[pkt.Attempt] = pkt.Expires
				peer = pkt.Sender
				attempt = pkt.Attempt
				lastActivity = now
				binding = PublicBinding(s.backend.Name(), s.topic, attempt, s.pubKeyB64, peer)
				sendPacket("ready", "", true)
				if s.backend == BackendNtfy {
					s.emit(EventSessionRequest, "", binding)
				}
			}
			return
		}

		if s.role == RoleAssistant && pkt.Kind == "ready" && pkt.Attempt == attempt {
			senderPub, ok := decodeFixedB64(pkt.Sender, ed25519.PublicKeySize)
			if !ok {
				return
			}
			senderDigits, err := PublicIdentity(ed25519.PublicKey(senderPub))
			if err != nil || senderDigits != s.id {
				return
			}
			if peer != "" && peer != pkt.Sender {
				s.emit(EventError, "Ambiguous public identity", binding)
				s.cancel()
				return
			}
			if peer == "" {
				peer = pkt.Sender
				if s.backend == BackendNostr {
					selectedRelay = source
					binding = PublicBinding("Nostr|"+selectedRelay, s.topic, attempt, peer, s.pubKeyB64)
					sendPacket("select", selectedRelay, true)
				} else {
					binding = PublicBinding(s.backend.Name(), s.topic, attempt, peer, s.pubKeyB64)
					s.emit(EventPeerReady, "", binding)
				}
			}
		}

		if peer == "" || pkt.Sender != peer || pkt.Attempt != attempt {
			return
		}

		if s.backend == BackendNostr {
			if selectedRelay != "" && source != selectedRelay {
				return
			}
			if s.role == RoleReceiver && pkt.Kind == "select" && pkt.Payload == source && selectedRelay == "" {
				selectedRelay = source
				relayConfirmed = true
				pending = nil
				binding = PublicBinding("Nostr|"+selectedRelay, s.topic, attempt, s.pubKeyB64, peer)
				sendPacket("selected", selectedRelay, true)
				s.emit(EventSessionRequest, "", binding)
			}
			if s.role == RoleAssistant && pkt.Kind == "selected" && pkt.Payload == selectedRelay && !relayConfirmed {
				relayConfirmed = true
				s.emit(EventPeerReady, "", binding)
			}
			if pkt.Kind == "data" && !relayConfirmed {
				return
			}
		}

		lastActivity = now
		if pkt.Kind == "ack" {
			for i := len(pending) - 1; i >= 0; i-- {
				if pending[i].id == pkt.Payload {
					pending = append(pending[:i], pending[i+1:]...)
				}
			}
			return
		}

		if pkt.Kind == "data" && pkt.Sequence > recvSeq+1 {
			if pkt.Sequence <= recvSeq+32 && len(reorder) < 32 {
				reorder[pkt.Sequence] = raw
			}
			return
		}

		if prevAt, dup := seen[pkt.MessageID]; dup {
			if (pkt.Kind == "data" || pkt.Kind == "ready" || pkt.Kind == "select" || pkt.Kind == "selected") &&
				now.Sub(prevAt) >= time.Second {
				for _, w := range s.workers {
					if w.ntfyPauseRemaining() > 0 {
						return
					}
				}
				sendPacket("ack", pkt.MessageID, false)
				seen[pkt.MessageID] = now
			}
			return
		}
		if pkt.Kind == "data" && pkt.Sequence <= recvSeq {
			return
		}
		if len(seen) >= 512 {
			return
		}
		seen[pkt.MessageID] = now
		if pkt.Kind == "data" || pkt.Kind == "ready" || pkt.Kind == "select" || pkt.Kind == "selected" {
			sendPacket("ack", pkt.MessageID, false)
		}

		switch pkt.Kind {
		case "data":
			recvSeq++
			s.emit(EventEnvelope, pkt.Payload, binding)
			for {
				nextRaw, exists := reorder[recvSeq+1]
				if !exists {
					break
				}
				delete(reorder, recvSeq+1)
				processPacket(nextRaw, selectedRelay)
			}
		case "bye":
			s.emit(EventPeerGone, "", binding)
			resetSession()
			attempt = ""
			if s.role == RoleAssistant {
				s.cancel()
			}
		}
	}

	maintain := func() {
		now := time.Now()
		nowSec := nowUnixSeconds()

		available := false
		rateLimited := false
		for _, w := range s.workers {
			if selectedRelay == "" || w.canonicalURL == selectedRelay {
				rateLimited = w.ntfyPauseRemaining() > 0
				if w.isReady() {
					available = true
					break
				}
			}
		}

		s.mu.Lock()
		wasReg := s.registered
		s.mu.Unlock()

		if available {
			unavailableSince = time.Time{}
			if !wasReg {
				s.mu.Lock()
				s.registered = true
				s.mu.Unlock()
				s.emit(EventRegistered, "", "")
			}
		} else if rateLimited {
			unavailableSince = time.Time{}
		} else if wasReg {
			if unavailableSince.IsZero() {
				unavailableSince = now
			} else if now.Sub(unavailableSince) >= 5*time.Second {
				s.emit(EventClosed, "All "+s.backend.Name()+" subscriptions disconnected", binding)
				s.cancel()
				return
			}
		}

		for att, exp := range attempts {
			if exp <= nowSec {
				delete(attempts, att)
			}
		}

		if available && !rateLimited && s.Registered() && s.role == RoleAssistant && peer == "" && !now.Before(nextDiscover) {
			sendPacket("discover", "", false)
			nextDiscover = now.Add(4 * time.Second)
		}

		if peer != "" && !lastActivity.IsZero() && now.Sub(lastActivity) > 120*time.Second {
			s.emit(EventPeerGone, "", binding)
			resetSession()
		}

		for i := len(pending) - 1; i >= 0; i-- {
			if available && !rateLimited && !now.Before(pending[i].next) {
				if pending[i].expires <= nowSec || pending[i].tries >= 5 {
					s.emit(EventPeerGone, "Public rendezvous delivery timed out", binding)
					resetSession()
					break
				}
				broadcast(pending[i].raw)
				pending[i].tries++
				pending[i].next = now.Add(4 * time.Second)
			}
		}
	}

	ticker := time.NewTicker(50 * time.Millisecond)
	defer ticker.Stop()

	for {
		select {
		case <-s.ctx.Done():
			s.mu.Lock()
			wantBye := s.sendByeFlag
			s.mu.Unlock()
			if wantBye && peer != "" {
				sendPacket("bye", "", false)
				// Allow active channel workers a brief window to flush the "bye" frame before Close stops them.
				time.Sleep(120 * time.Millisecond)
			}
			return

		case item := <-s.inbox:
			processPacket(item.raw, item.source)
			maintain()

		case payload := <-s.outCmd:
			if peer != "" {
				sendPacket("data", payload, true)
			}

		case <-s.wakeCh:
			maintain()

		case <-ticker.C:
			maintain()
		}
	}
}

// Router orchestrates Nostr primary + ntfy standby fallback matching LetsAssistRendezvousRouter.pas.
type Router struct {
	role          Role
	probeTimeout  time.Duration
	nostrDisabled bool
	cfg           RouterConfig

	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup

	events chan Event
	outCmd chan string

	mu               sync.Mutex
	primary          *PublicSocket
	backup           *PublicSocket
	selected         int // 0=none, 1=primary(Nostr), 2=backup(ntfy)
	locked           bool
	fellBack         bool
	attached         bool
	routeDesc        string
	admissionBinding string
	sendByeFlag      bool
}

type RouterConfig struct {
	Role          Role
	ID            string
	PrivKey       ed25519.PrivateKey
	Relays        []string
	NtfyURL       string
	ProbeTimeout  time.Duration
	NostrDisabled bool
	Client        ChannelClient
}

func NewRouter(parent context.Context, cfg RouterConfig) (*Router, error) {
	probe := cfg.ProbeTimeout
	if probe <= 0 {
		probe = 8 * time.Second
	}
	nostrOff := cfg.NostrDisabled || os.Getenv("LETSASSIST_RENDEZVOUS_NOSTR_DISABLED") == "1"

	ctx, cancel := context.WithCancel(parent)
	r := &Router{
		role:          cfg.Role,
		probeTimeout:  probe,
		nostrDisabled: nostrOff,
		cfg:           cfg,
		ctx:           ctx,
		cancel:        cancel,
		events:        make(chan Event, 128),
		outCmd:        make(chan string, 64),
		routeDesc:     "Nostr",
	}

	if !nostrOff {
		ps, err := NewPublicSocket(context.Background(), PublicSocketConfig{
			Backend: BackendNostr,
			Role:    cfg.Role,
			ID:      cfg.ID,
			PrivKey: cfg.PrivKey,
			Relays:  cfg.Relays,
			Client:  cfg.Client,
		})
		if err != nil {
			cancel()
			return nil, err
		}
		r.primary = ps
	} else {
		r.selected = 2
		r.routeDesc = "ntfy"
	}

	// Receiver starts standby ntfy immediately (matching LetsAssistRendezvousRouter.pas line 64).
	if nostrOff || cfg.Role == RoleReceiver {
		if err := r.startBackup(); err != nil {
			if r.primary != nil {
				r.primary.Close(false)
			}
			cancel()
			return nil, err
		}
	}

	r.wg.Add(1)
	go r.loop()
	return r, nil
}

func (r *Router) startBackup() error {
	r.mu.Lock()
	if r.backup != nil {
		r.mu.Unlock()
		return nil
	}
	r.mu.Unlock()

	bs, err := NewPublicSocket(context.Background(), PublicSocketConfig{
		Backend: BackendNtfy,
		Role:    r.cfg.Role,
		ID:      r.cfg.ID,
		PrivKey: r.cfg.PrivKey,
		NtfyURL: r.cfg.NtfyURL,
		Client:  r.cfg.Client,
	})
	if err != nil {
		return err
	}
	r.mu.Lock()
	r.backup = bs
	r.mu.Unlock()
	return nil
}

func (r *Router) Events() <-chan Event { return r.events }

func (r *Router) SendEnvelope(payload string) {
	select {
	case r.outCmd <- payload:
	case <-r.ctx.Done():
	}
}

func (r *Router) Attached() bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.attached
}

func (r *Router) RouteDescription() string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.routeDesc
}

func (r *Router) AdmissionBinding() string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.admissionBinding
}

func (r *Router) ntfyRetryRemaining() time.Duration {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.selected != 2 || r.backup == nil {
		return 0
	}
	for _, worker := range r.backup.workers {
		if wait := worker.ntfyPauseRemaining(); wait > 0 {
			return wait
		}
	}
	return 0
}

func (r *Router) Close(sendBye bool) {
	r.mu.Lock()
	r.sendByeFlag = sendBye
	r.mu.Unlock()
	r.cancel()
	r.wg.Wait()
	r.mu.Lock()
	p, b := r.primary, r.backup
	r.mu.Unlock()
	if p != nil {
		p.Close(sendBye)
	}
	if b != nil {
		b.Close(sendBye)
	}
}

func (r *Router) loop() {
	defer r.wg.Done()

	started := time.Now()
	var selectedAt time.Time
	var authStarted bool
	var pending [3]*Event

	triggerAssistantFallback := func(reason string) {
		r.mu.Lock()
		p := r.primary
		canFallback := r.role == RoleAssistant && p != nil && !r.fellBack && !authStarted
		r.mu.Unlock()
		if !canFallback {
			return
		}
		_ = r.startBackup()
		r.mu.Lock()
		if r.fellBack || authStarted {
			r.mu.Unlock()
			return
		}
		r.fellBack = true
		r.selected = 2
		r.locked = false
		r.routeDesc = "ntfy fallback: " + reason
		r.mu.Unlock()
		go p.Close(false)
	}

	handleFrom := func(route int, ev Event) {
		r.mu.Lock()
		if route == 1 && r.fellBack {
			r.mu.Unlock()
			return
		}
		if route == 1 && r.role == RoleAssistant && !r.fellBack && !authStarted &&
			(ev.Kind == EventClosed || ev.Kind == EventError) {
			reason := ev.Payload
			if reason == "" {
				reason = "Nostr route unavailable"
			}
			r.mu.Unlock()
			triggerAssistantFallback(reason)
			return
		}
		if ev.Kind == EventRegistered {
			r.attached = true
			r.mu.Unlock()
			return
		}

		if r.role == RoleReceiver && ev.Kind == EventSessionRequest && r.locked && r.selected != route {
			if !authStarted && time.Since(selectedAt) >= 6*time.Second {
				r.locked = false
				r.selected = 0
			} else {
				cp := ev
				pending[route] = &cp
				r.mu.Unlock()
				return
			}
		}
		if ev.Kind == EventPeerGone {
			pending[route] = nil
		}

		if !r.locked &&
			((r.role == RoleReceiver && ev.Kind == EventSessionRequest) ||
				(r.role == RoleAssistant && (ev.Kind == EventPeerReady || ev.Kind == EventEnvelope))) {
			r.selected = route
			r.locked = true
			authStarted = false
			selectedAt = time.Now()
			if route == 1 {
				r.routeDesc = "Nostr selected"
			} else {
				r.routeDesc = "ntfy selected"
			}
		}

		accept := r.selected == route
		if accept && ev.Kind == EventEnvelope && strings.HasPrefix(ev.Payload, "admit-") {
			authStarted = true
		}
		if accept && ev.Binding != "" {
			r.admissionBinding = ev.Binding
		}
		if accept && r.role == RoleReceiver && ev.Kind == EventPeerGone {
			r.locked = false
			authStarted = false
			r.selected = 0
		}
		r.mu.Unlock()

		if accept {
			select {
			case r.events <- ev:
			default:
			}
		}
	}

	ticker := time.NewTicker(50 * time.Millisecond)
	defer ticker.Stop()

	for {
		r.mu.Lock()
		p, b := r.primary, r.backup
		fellBack := r.fellBack
		locked := r.locked
		r.mu.Unlock()

		var pCh, bCh <-chan Event
		if p != nil && !fellBack {
			pCh = p.Events()
		}
		if b != nil {
			bCh = b.Events()
		}

		select {
		case <-r.ctx.Done():
			r.mu.Lock()
			sendBye := r.sendByeFlag
			p2, b2 := r.primary, r.backup
			r.mu.Unlock()
			if p2 != nil {
				p2.Close(sendBye)
			}
			if b2 != nil {
				b2.Close(sendBye)
			}
			return

		case ev := <-pCh:
			handleFrom(1, ev)

		case ev := <-bCh:
			handleFrom(2, ev)

		case payload := <-r.outCmd:
			r.mu.Lock()
			sel := r.selected
			lk := r.locked
			r.mu.Unlock()
			if lk {
				if sel == 1 && p != nil {
					p.SendRelay(payload)
				} else if sel == 2 && b != nil {
					b.SendRelay(payload)
				}
			}

		case <-ticker.C:
			// Promote any queued session request on Receiver when unlocked.
			if r.role == RoleReceiver && !locked {
				promoteRoute := 0
				if pending[1] != nil && !fellBack {
					promoteRoute = 1
				} else if pending[2] != nil {
					promoteRoute = 2
				}
				if promoteRoute != 0 {
					ev := *pending[promoteRoute]
					pending[promoteRoute] = nil
					handleFrom(promoteRoute, ev)
				}
			}

			// Probe/answer timeout fallback from Nostr -> ntfy on Assistant when no auth exchange has started.
			if r.role == RoleAssistant && p != nil && !fellBack && !authStarted && time.Since(started) >= r.probeTimeout {
				triggerAssistantFallback("Nostr timed out after " + strconv.FormatInt(r.probeTimeout.Milliseconds(), 10) + "ms")
			}

			r.mu.Lock()
			r.attached = (p != nil && !r.fellBack && p.Registered()) || (r.backup != nil && r.backup.Registered())
			r.mu.Unlock()
		}
	}
}
