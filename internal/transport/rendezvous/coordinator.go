package rendezvous

import (
	"context"
	"crypto/ed25519"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/audit"
	"github.com/LetsAssistProject/letsassist/internal/crypto"
)

// DialState represents the Assistant's public rendezvous dial state.
type DialState int

const (
	DialConnecting DialState = iota
	DialAwaitingPassword
	DialAuthenticating
	DialGranted
	DialFailed
	DialCancelled
)

// DialSnapshot summarizes the Assistant's live rendezvous progress.
type DialSnapshot struct {
	State    DialState
	Detail   string
	Route    string
	PeerName string
}

// DialConfig configures one outbound Assistant public rendezvous attempt.
type DialConfig struct {
	TargetID      string
	LocalName     string
	PrivKey       ed25519.PrivateKey
	Relays        []string
	NtfyURL       string
	ProbeTimeout  time.Duration
	AnswerTimeout time.Duration // Default: 20s
	AuthTimeout   time.Duration // Default: 60s
	NostrDisabled bool
	Client        ChannelClient
}

// DialSession orchestrates one Assistant public rendezvous discovery, OPAQUE admission,
// and sealed endpoint negotiation (LAN offer or Tailcat request/offer).
type DialSession struct {
	cfg    DialConfig
	router *Router

	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup

	pwCh      chan string
	tailcatCh chan struct{}
	offersCh  chan string

	mu       sync.Mutex
	state    DialState
	detail   string
	peerName string
	step     AdmissionStep
}

func StartDial(parent context.Context, cfg DialConfig) (*DialSession, error) {
	digits := DigitsOnly(cfg.TargetID)
	if len(digits) != 12 {
		return nil, errors.New("invalid 12-digit peer ID")
	}
	if cfg.AnswerTimeout <= 0 {
		cfg.AnswerTimeout = 25 * time.Second
	}
	if cfg.AuthTimeout <= 0 {
		cfg.AuthTimeout = 60 * time.Second
	}

	ctx, cancel := context.WithCancel(parent)
	router, err := NewRouter(ctx, RouterConfig{
		Role:          RoleAssistant,
		ID:            digits,
		PrivKey:       cfg.PrivKey,
		Relays:        cfg.Relays,
		NtfyURL:       cfg.NtfyURL,
		ProbeTimeout:  cfg.ProbeTimeout,
		NostrDisabled: cfg.NostrDisabled,
		Client:        cfg.Client,
	})
	if err != nil {
		cancel()
		return nil, err
	}

	d := &DialSession{
		cfg:       cfg,
		router:    router,
		ctx:       ctx,
		cancel:    cancel,
		pwCh:      make(chan string, 1),
		tailcatCh: make(chan struct{}, 1),
		offersCh:  make(chan string, 8),
		state:     DialConnecting,
		detail:    "Looking for the remote computer",
		step:      StepIdle,
	}
	d.wg.Add(1)
	go d.loop()
	return d, nil
}

func (d *DialSession) Snapshot() DialSnapshot {
	d.mu.Lock()
	defer d.mu.Unlock()
	return DialSnapshot{
		State:    d.state,
		Detail:   d.detail,
		Route:    d.router.RouteDescription(),
		PeerName: d.peerName,
	}
}

// Offers returns decrypted endpoint strings ("address <ip> <port>" or "tailcat <addr>") once DialGranted.
func (d *DialSession) Offers() <-chan string { return d.offersCh }

// SupplyPassword submits the user-entered remote password once State == DialAwaitingPassword.
func (d *DialSession) SupplyPassword(password string) bool {
	if password == "" || len(password) > 128 {
		return false
	}
	d.mu.Lock()
	if d.state != DialAwaitingPassword {
		d.mu.Unlock()
		return false
	}
	d.state = DialAuthenticating
	d.detail = "Checking password"
	d.mu.Unlock()

	select {
	case d.pwCh <- password:
		return true
	default:
		return false
	}
}

// RequestTailcat sends the sealed "transport tailcat-derp-v1" request once State == DialGranted.
func (d *DialSession) RequestTailcat() bool {
	d.mu.Lock()
	ok := d.state == DialGranted
	d.mu.Unlock()
	if !ok {
		return false
	}
	select {
	case d.tailcatCh <- struct{}{}:
		return true
	default:
		return false
	}
}

func (d *DialSession) Close() {
	d.mu.Lock()
	sendBye := d.step == StepAwaitingPassword
	if d.state != DialFailed && d.state != DialGranted {
		d.state = DialCancelled
		d.detail = "Connection cancelled"
	}
	d.mu.Unlock()
	d.cancel()
	d.wg.Wait()
	d.router.Close(sendBye)
}

func (d *DialSession) setState(st DialState, detail string) {
	d.mu.Lock()
	if d.ctx.Err() != nil && st != DialCancelled {
		d.mu.Unlock()
		return
	}
	d.state = st
	d.detail = detail
	d.mu.Unlock()
}

func (d *DialSession) loop() {
	defer d.wg.Done()

	ex, err := NewAssistantExchange(d.cfg.LocalName)
	if err != nil {
		d.setState(DialFailed, err.Error())
		return
	}
	defer ex.Close()

	var (
		pinnedBinding  string
		sessionKey     []byte
		answerDeadline = time.Now().Add(d.cfg.AnswerTimeout)
		authDeadline   time.Time
	)
	defer func() { clear(sessionKey) }()

	ticker := time.NewTicker(100 * time.Millisecond)
	defer ticker.Stop()

	for {
		select {
		case <-d.ctx.Done():
			d.mu.Lock()
			st := d.state
			d.mu.Unlock()
			if st != DialGranted && st != DialFailed && st != DialCancelled {
				if errors.Is(d.ctx.Err(), context.Canceled) {
					d.setState(DialCancelled, "Connection cancelled")
				} else {
					d.setState(DialFailed, "Connection timed out")
				}
			}
			return

		case pw := <-d.pwCh:
			req, err := ex.SupplyPassword(pw)
			if err != nil {
				d.setState(DialAwaitingPassword, "Invalid password format")
				continue
			}
			authDeadline = time.Now().Add(d.cfg.AuthTimeout)
			d.mu.Lock()
			d.step = ex.Step()
			d.mu.Unlock()
			d.router.SendEnvelope(req)

		case <-d.tailcatCh:
			if len(sessionKey) == crypto.OpaqueSessionKeyLen {
				if sealed, err := SealPublicPayload(sessionKey, TailcatRequestPayload); err == nil {
					d.router.SendEnvelope(sealed)
				}
			}

		case ev := <-d.router.Events():
			switch ev.Kind {
			case EventPeerReady:
				// Wait for Receiver's signed admit-offer envelope.
			case EventPeerGone, EventClosed:
				d.setState(DialFailed, "Remote peer disconnected")
				return
			case EventError:
				d.setState(DialFailed, "Rendezvous refused the connection")
				return
			case EventEnvelope:
				if ev.Binding == "" {
					d.setState(DialFailed, "Missing authenticated rendezvous binding")
					return
				}
				if pinnedBinding != "" && pinnedBinding != ev.Binding {
					d.setState(DialFailed, "Rendezvous route changed during authentication")
					return
				}
				if IsAdmissionEnvelope(ev.Payload) {
					if ex.Step() == StepGranted {
						continue
					}
					if pinnedBinding == "" {
						if err := ex.BindTransport(ev.Binding); err != nil {
							d.setState(DialFailed, err.Error())
							return
						}
						pinnedBinding = ev.Binding
					}
					step, reply := ex.Accept(ev.Payload)
					d.mu.Lock()
					d.step = step
					if step == StepAwaitingPassword {
						d.peerName = ex.PeerName()
					}
					d.mu.Unlock()
					if reply != "" {
						d.router.SendEnvelope(reply)
					}
					switch step {
					case StepAwaitingPassword:
						answerDeadline = time.Time{}
						d.setState(DialAwaitingPassword, "Enter the remote password")
					case StepGranted:
						authDeadline = time.Time{}
						sessionKey = ex.SessionKey()
						ex.Close()
						d.setState(DialGranted, "Password verified")
					case StepFailed, StepRefused:
						d.setState(DialFailed, "Password authentication failed")
						return
					}
				} else if strings.HasPrefix(ev.Payload, "sealed ") {
					if len(sessionKey) != crypto.OpaqueSessionKeyLen || ev.Binding != pinnedBinding {
						continue
					}
					plain, err := OpenPublicPayload(sessionKey, ev.Payload)
					if err != nil {
						continue
					}
					select {
					case d.offersCh <- plain:
					default:
					}
				}
			}

		case <-ticker.C:
			now := time.Now()
			var timeoutDetail string
			if !answerDeadline.IsZero() && now.After(answerDeadline) {
				timeoutDetail = "No computer answered for this ID"
			} else if !authDeadline.IsZero() && now.After(authDeadline) {
				timeoutDetail = "Password authentication timed out"
			}
			if timeoutDetail != "" {
				if wait := d.router.ntfyRetryRemaining(); wait > 0 {
					timeoutDetail = fmt.Sprintf("ntfy is rate limited. Retry in %s", wait.Round(time.Second))
				}
				d.setState(DialFailed, timeoutDetail)
				return
			}
		}
	}
}

// ReceiverState represents the Receiver's public rendezvous listener state.
type ReceiverState int

const (
	ReceiverListening ReceiverState = iota
	ReceiverPassword
	ReceiverAwaitingTransport
	ReceiverJoiningTailcat
	ReceiverWaitingQUIC
	ReceiverActive
	ReceiverRefused
	ReceiverStopped
	ReceiverFailed
)

// TailcatStarter starts an ephemeral Tailcat listener for the Receiver and returns its Tailcat address!
type TailcatStarter func(ctx context.Context) (tailcatAddr string, err error)

// ReceiverConfig configures the Receiver's persistent/cycle public rendezvous listener.
type ReceiverConfig struct {
	ID             string
	LocalName      string
	LocalAddress   string // Optional LAN IP offered when !Proxied
	ListenPort     uint16
	Proxied        bool
	Password       func() string // Live temporary password provider
	PrivKey        ed25519.PrivateKey
	Throttle       *audit.AuthenticationThrottle
	Relays         []string
	NtfyURL        string
	ProbeTimeout   time.Duration
	NostrDisabled  bool
	Client         ChannelClient
	OnStartTailcat TailcatStarter
}

// ReceiverSession accepts incoming Assistant discovery requests over Nostr/ntfy, enforces
// AuthenticationThrottle, verifies OPAQUE admission, and seals LAN / Tailcat endpoint offers!
type ReceiverSession struct {
	cfg    ReceiverConfig
	router *Router

	ctx            context.Context
	cancel         context.CancelFunc
	wg             sync.WaitGroup
	attemptResetCh chan struct{}

	mu       sync.Mutex
	state    ReceiverState
	detail   string
	underway bool
}

func StartReceiver(parent context.Context, cfg ReceiverConfig) (*ReceiverSession, error) {
	digits := DigitsOnly(cfg.ID)
	if len(digits) != 12 {
		return nil, errors.New("invalid 12-digit Receiver ID")
	}
	if cfg.Password == nil {
		return nil, errors.New("receiver password provider is required")
	}
	if cfg.Throttle == nil {
		cfg.Throttle = audit.NewAuthenticationThrottle()
	}

	ctx, cancel := context.WithCancel(parent)
	router, err := NewRouter(ctx, RouterConfig{
		Role:          RoleReceiver,
		ID:            digits,
		PrivKey:       cfg.PrivKey,
		Relays:        cfg.Relays,
		NtfyURL:       cfg.NtfyURL,
		ProbeTimeout:  cfg.ProbeTimeout,
		NostrDisabled: cfg.NostrDisabled,
		Client:        cfg.Client,
	})
	if err != nil {
		cancel()
		return nil, err
	}

	r := &ReceiverSession{
		cfg:            cfg,
		router:         router,
		ctx:            ctx,
		cancel:         cancel,
		attemptResetCh: make(chan struct{}, 1),
		state:          ReceiverListening,
		detail:         "Waiting for a support technician",
	}
	r.wg.Add(1)
	go r.loop()
	return r, nil
}

func (r *ReceiverSession) Ready() bool              { return r.router.Attached() }
func (r *ReceiverSession) RouteDescription() string { return r.router.RouteDescription() }

func (r *ReceiverSession) State() (ReceiverState, string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.state, r.detail
}

func (r *ReceiverSession) MarkSessionUnderway(active bool) {
	r.mu.Lock()
	r.underway = active
	if active {
		r.state = ReceiverActive
		r.detail = "Remote support session underway"
		select {
		case r.attemptResetCh <- struct{}{}:
		default:
		}
	} else {
		r.state = ReceiverListening
		r.detail = "Waiting for a support technician"
	}
	r.mu.Unlock()
}

func (r *ReceiverSession) Close() {
	r.mu.Lock()
	r.state = ReceiverStopped
	r.mu.Unlock()
	r.cancel()
	r.wg.Wait()
	r.router.Close(false)
}

func (r *ReceiverSession) setState(st ReceiverState, detail string) {
	r.mu.Lock()
	r.state = st
	r.detail = detail
	r.mu.Unlock()
}

func (r *ReceiverSession) loop() {
	defer r.wg.Done()

	var (
		ex              *AdmissionExchange
		pinnedBinding   string
		sessionKey      []byte
		tailcatIssued   bool
		offerAnswered   bool
		attemptDeadline time.Time
	)
	resetAttempt := func() {
		if ex != nil {
			ex.Close()
			ex = nil
		}
		clear(sessionKey)
		sessionKey = nil
		pinnedBinding = ""
		tailcatIssued = false
		offerAnswered = false
		attemptDeadline = time.Time{}
	}
	defer resetAttempt()

	const attemptTimeout = 60 * time.Second
	ticker := time.NewTicker(500 * time.Millisecond)
	defer ticker.Stop()

	for {
		select {
		case <-r.ctx.Done():
			return

		case <-r.attemptResetCh:
			resetAttempt()

		case <-ticker.C:
			r.mu.Lock()
			busySession := r.underway
			r.mu.Unlock()
			if busySession || attemptDeadline.IsZero() || time.Now().Before(attemptDeadline) {
				continue
			}
			resetAttempt()
			st, _ := r.State()
			if st == ReceiverPassword || st == ReceiverAwaitingTransport ||
				st == ReceiverJoiningTailcat || st == ReceiverWaitingQUIC {
				r.setState(ReceiverListening, "Waiting for a support technician")
			}

		case ev := <-r.router.Events():
			r.mu.Lock()
			busySession := r.underway
			r.mu.Unlock()
			if busySession {
				continue
			}

			switch ev.Kind {
			case EventSessionRequest:
				// Ignore duplicate requests once OPAQUE auth or post-password transport setup is underway;
				// allow replacing an unanswered StepOffered offer.
				if (ex != nil && offerAnswered) || len(sessionKey) > 0 {
					continue
				}
				now := time.Now()
				if r.cfg.Throttle.RemainingDelay(now) > 0 {
					continue
				}
				pw := r.cfg.Password()
				if pw == "" || ev.Binding == "" {
					continue
				}
				resetAttempt()
				newEx, offer, err := NewReceiverExchange(r.cfg.LocalName, pw, ev.Binding)
				if err != nil {
					continue
				}
				ex = newEx
				pinnedBinding = ev.Binding
				attemptDeadline = time.Now().Add(attemptTimeout)
				r.setState(ReceiverPassword, "Receiver admission opened")
				r.router.SendEnvelope(offer)

			case EventEnvelope:
				if pinnedBinding == "" || ev.Binding != pinnedBinding {
					continue
				}
				if IsAdmissionEnvelope(ev.Payload) {
					if ex == nil {
						continue
					}
					step, reply := ex.Accept(ev.Payload)
					if reply != "" || step == StepGranted || step == StepRefused || step == StepFailed {
						offerAnswered = true
					}
					if reply != "" {
						r.router.SendEnvelope(reply)
					}
					switch step {
					case StepGranted:
						r.cfg.Throttle.RecordSuccess()
						sessionKey = ex.SessionKey()
						ex.Close()
						ex = nil
						attemptDeadline = time.Now().Add(attemptTimeout)
						if !r.cfg.Proxied && r.cfg.LocalAddress != "" && r.cfg.ListenPort != 0 {
							offer := FormatLocalAddressOffer(r.cfg.LocalAddress, r.cfg.ListenPort)
							if sealed, err := SealPublicPayload(sessionKey, offer); err == nil {
								r.router.SendEnvelope(sealed)
							}
						}
						r.setState(ReceiverAwaitingTransport, "Password verified; awaiting transport request")

					case StepRefused, StepFailed:
						r.cfg.Throttle.RecordFailure(time.Now())
						resetAttempt()
						r.setState(ReceiverRefused, "Receiver admission refused")
					}
				} else if strings.HasPrefix(ev.Payload, "sealed ") {
					if len(sessionKey) != crypto.OpaqueSessionKeyLen || tailcatIssued {
						continue
					}
					plain, err := OpenPublicPayload(sessionKey, ev.Payload)
					if err != nil || plain != TailcatRequestPayload {
						continue
					}
					if r.cfg.OnStartTailcat == nil {
						continue
					}
					tailcatIssued = true
					attemptDeadline = time.Now().Add(attemptTimeout)
					r.setState(ReceiverJoiningTailcat, "Starting Tailcat")
					tcAddr, err := r.cfg.OnStartTailcat(r.ctx)
					if err != nil || tcAddr == "" {
						r.setState(ReceiverFailed, "Failed to start Tailcat listener")
						resetAttempt()
						continue
					}
					sealed, err := SealPublicPayload(sessionKey, FormatTailcatOffer(tcAddr))
					if err != nil {
						continue
					}
					r.router.SendEnvelope(sealed)
					r.setState(ReceiverWaitingQUIC, "Tailcat endpoint ready; waiting for QUIC")
				}

			case EventPeerGone, EventClosed:
				resetAttempt()
				r.setState(ReceiverListening, "Waiting for a support technician")
			}
		}
	}
}
