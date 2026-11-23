package httpws

import (
	"context"
	"fmt"
	"net/http"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/coder/websocket"
)

// WSOptions configures a WebSocket dial and session.
type WSOptions struct {
	Headers      map[string]string
	RawHeaders   string
	Subprotocols []string
	Binary       bool
	Timeout      time.Duration
	MaxMessage   int
}

// WSHandshakeError retains the HTTP response metadata for retry decisions.
type WSHandshakeError struct {
	StatusCode int
	RetryAfter string
	Err        error
}

func (e *WSHandshakeError) Error() string { return "WebSocket handshake failed: " + e.Err.Error() }
func (e *WSHandshakeError) Unwrap() error { return e.Err }

// WSConn wraps a coder/websocket connection with LetsAssist's frame-type validation,
// bounded message sizes, single-message backpressure reader, and clean shutdown.
type WSConn struct {
	mu        sync.Mutex
	ctx       context.Context
	cancel    context.CancelFunc
	wg        sync.WaitGroup
	conn      *websocket.Conn
	transport *http.Transport
	status    int
	subproto  string
	binary    bool
	limit     int
	messages  chan []byte
	consumed  chan struct{}
	failure   string
	closed    bool
}

// DialWebSocket opens a validated WebSocket session (wss:// or ws://) routed via pkg/proxy.
func (c *Client) DialWebSocket(parent context.Context, rawURL string, opts WSOptions) (*WSConn, error) {
	timeout := opts.Timeout
	if timeout <= 0 {
		timeout = c.cfg.DefaultTimeout
	}
	limit := opts.MaxMessage
	if limit <= 0 {
		limit = DefaultPayloadLimit
	}

	u, hdr, err := validateURLAndHeaders(rawURL, true, opts.Headers, opts.RawHeaders, limit, 0, timeout)
	if err != nil {
		return nil, err
	}

	httpClient, transport, err := c.buildHTTPClient(u, true, timeout)
	if err != nil {
		return nil, err
	}

	wsCtx, cancel := context.WithCancel(parent)
	dialCtx, dialCancel := context.WithTimeout(wsCtx, timeout)
	defer dialCancel()

	conn, resp, err := websocket.Dial(dialCtx, rawURL, &websocket.DialOptions{
		HTTPClient:      httpClient,
		HTTPHeader:      hdr,
		Subprotocols:    opts.Subprotocols,
		CompressionMode: websocket.CompressionDisabled,
	})
	if err != nil {
		cancel()
		transport.CloseIdleConnections()
		if resp != nil {
			return nil, &WSHandshakeError{StatusCode: resp.StatusCode, RetryAfter: resp.Header.Get("Retry-After"), Err: err}
		}
		return nil, fmt.Errorf("WebSocket handshake failed: %w", err)
	}
	conn.SetReadLimit(int64(limit))

	status := http.StatusSwitchingProtocols
	if resp != nil {
		status = resp.StatusCode
	}

	w := &WSConn{
		ctx:       wsCtx,
		cancel:    cancel,
		conn:      conn,
		transport: transport,
		status:    status,
		subproto:  conn.Subprotocol(),
		binary:    opts.Binary,
		limit:     limit,
		messages:  make(chan []byte, 1),
		consumed:  make(chan struct{}, 1),
	}
	w.wg.Add(1)
	go w.readLoop()
	return w, nil
}

// StatusCode returns the HTTP upgrade status code (typically 101).
func (w *WSConn) StatusCode() int { return w.status }

// Subprotocol returns the negotiated WebSocket subprotocol, if any.
func (w *WSConn) Subprotocol() string { return w.subproto }

func (w *WSConn) fail(reason string) {
	w.mu.Lock()
	if w.failure == "" {
		w.failure = reason
	}
	conn := w.conn
	w.mu.Unlock()
	w.cancel()
	if conn != nil {
		_ = conn.CloseNow()
	}
}

func (w *WSConn) readLoop() {
	defer w.wg.Done()
	for {
		kind, data, err := w.conn.Read(w.ctx)
		if err != nil {
			w.fail("WebSocket receive closed")
			return
		}
		if w.binary {
			if kind != websocket.MessageBinary || len(data) > w.limit {
				clear(data)
				w.fail(ErrInvalidWSMessage.Error())
				return
			}
		} else {
			if kind != websocket.MessageText || !utf8.Valid(data) || len(data) > w.limit {
				clear(data)
				w.fail(ErrInvalidWSMessage.Error())
				return
			}
		}
		select {
		case w.messages <- data:
		case <-w.ctx.Done():
			clear(data)
			return
		}
		// Bounded backpressure: do not accumulate another complete message until consumed.
		select {
		case <-w.consumed:
		case <-w.ctx.Done():
			return
		}
	}
}

// SendText validates UTF-8 and frame size, writes a text message, and zeroes its internal buffer.
func (w *WSConn) SendText(ctx context.Context, text string) error {
	if w.binary || len(text) > w.limit {
		w.fail("Invalid or oversized WebSocket send")
		return ErrInvalidWSMessage
	}
	if !utf8.ValidString(text) {
		w.fail("Invalid WebSocket text")
		return ErrInvalidWSMessage
	}
	data := []byte(text)
	defer clear(data)

	if err := w.conn.Write(ctx, websocket.MessageText, data); err != nil {
		w.fail("WebSocket send failed")
		return fmt.Errorf("WebSocket send failed: %w", err)
	}
	return nil
}

// SendBinary validates frame size, writes a binary message, and zeroes its internal buffer.
func (w *WSConn) SendBinary(ctx context.Context, payload []byte) error {
	if !w.binary || len(payload) > w.limit {
		w.fail("Invalid or oversized WebSocket send")
		return ErrInvalidWSMessage
	}
	data := make([]byte, len(payload))
	copy(data, payload)
	defer clear(data)

	if err := w.conn.Write(ctx, websocket.MessageBinary, data); err != nil {
		w.fail("WebSocket send failed")
		return fmt.Errorf("WebSocket send failed: %w", err)
	}
	return nil
}

// ReceiveText blocks until the next validated UTF-8 text message arrives or ctx expires.
// Notice that ctx expiration only cancels this wait, leaving the underlying reader alive!
func (w *WSConn) ReceiveText(ctx context.Context) (string, error) {
	if w.binary {
		return "", ErrInvalidWSMessage
	}
	select {
	case data := <-w.messages:
		msg := string(data)
		clear(data)
		select {
		case w.consumed <- struct{}{}:
		case <-w.ctx.Done():
		}
		return msg, nil
	case <-w.ctx.Done():
		w.mu.Lock()
		reason := w.failure
		w.mu.Unlock()
		if reason == "" {
			reason = "WebSocket closed"
		}
		return "", fmt.Errorf("%s", reason)
	case <-ctx.Done():
		return "", ctx.Err()
	}
}

// ReceiveBinary blocks until the next validated binary message arrives or ctx expires.
func (w *WSConn) ReceiveBinary(ctx context.Context) ([]byte, error) {
	if !w.binary {
		return nil, ErrInvalidWSMessage
	}
	select {
	case data := <-w.messages:
		out := make([]byte, len(data))
		copy(out, data)
		clear(data)
		select {
		case w.consumed <- struct{}{}:
		case <-w.ctx.Done():
		}
		return out, nil
	case <-w.ctx.Done():
		w.mu.Lock()
		reason := w.failure
		w.mu.Unlock()
		if reason == "" {
			reason = "WebSocket closed"
		}
		return nil, fmt.Errorf("%s", reason)
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

// Done returns a channel closed when the WebSocket connection terminates.
func (w *WSConn) Done() <-chan struct{} {
	return w.ctx.Done()
}

// Close terminates the WebSocket connection, waits for the reader goroutine, and scrubs buffered data.
func (w *WSConn) Close() error {
	w.mu.Lock()
	if w.closed {
		w.mu.Unlock()
		return nil
	}
	w.closed = true
	w.mu.Unlock()

	w.fail("WebSocket closed")
	w.wg.Wait()
	if w.transport != nil {
		w.transport.CloseIdleConnections()
	}
	select {
	case data := <-w.messages:
		clear(data)
	default:
	}
	return nil
}
