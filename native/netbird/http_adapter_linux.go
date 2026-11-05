//go:build linux

package main

/*
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
*/
import "C"

import (
	"bytes"
	"context"
	"io"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
	"unsafe"

	"github.com/coder/websocket"
	"golang.org/x/net/http/httpguts"
)

type nativeHTTPRequest struct {
	mu               sync.Mutex
	ctx              context.Context
	cancel           context.CancelFunc
	workers          sync.WaitGroup
	opened, finished bool
	status           int
	failure          string
	body             []byte
	socket           *websocket.Conn
	transport        *http.Transport
	messages         chan []byte
	consumed         chan struct{}
	limit            int
}

var nativeHTTPRequests = struct {
	sync.Mutex
	items map[unsafe.Pointer]*nativeHTTPRequest
}{items: make(map[unsafe.Pointer]*nativeHTTPRequest)}

func httpRequest(handle unsafe.Pointer) *nativeHTTPRequest {
	nativeHTTPRequests.Lock()
	defer nativeHTTPRequests.Unlock()
	return nativeHTTPRequests.items[handle]
}
func (r *nativeHTTPRequest) fail(message string) {
	r.mu.Lock()
	if r.failure == "" {
		r.failure = message
	}
	r.finished = true
	connection := r.socket
	r.mu.Unlock()
	r.cancel()
	if connection != nil {
		connection.CloseNow()
	}
}
func (r *nativeHTTPRequest) readMessages(connection *websocket.Conn) {
	defer r.workers.Done()
	for {
		kind, data, err := connection.Read(r.ctx)
		if err != nil {
			r.fail("WebSocket receive closed")
			return
		}
		if kind != websocket.MessageText || !utf8.Valid(data) || len(data) > r.limit {
			r.fail("Invalid or oversized WebSocket message")
			return
		}
		select {
		case r.messages <- data:
		case <-r.ctx.Done():
			return
		}
		// Do not accumulate another complete message until this one is consumed.
		select {
		case <-r.consumed:
		case <-r.ctx.Done():
			return
		}
	}
}
func newNativeHTTP(rawURL, method, rawHeaders string, payload []byte, ws bool, timeout time.Duration, limit, proxyPort int, proxyToken string) *nativeHTTPRequest {
	started := false
	defer func() {
		if !started {
			clear(payload)
		}
	}()
	ctx, cancel := context.WithCancel(context.Background())
	r := &nativeHTTPRequest{ctx: ctx, cancel: cancel, limit: limit, messages: make(chan []byte, 1), consumed: make(chan struct{}, 1)}
	u, err := url.Parse(rawURL)
	if err != nil || u.Hostname() == "" || u.User != nil || strings.Contains(rawURL, "#") ||
		limit < 1 || limit > 16*1024*1024 || len(payload) > limit || timeout <= 0 ||
		proxyPort < 0 || proxyPort > 65535 || (proxyPort != 0 && proxyToken == "") {
		r.fail("Invalid transport request")
		return r
	}
	ip := net.ParseIP(u.Hostname())
	secure := u.Scheme == "https"
	plain := u.Scheme == "http" && ip != nil && ip.IsLoopback()
	if ws {
		secure = u.Scheme == "wss"
		plain = u.Scheme == "ws"
	}
	if !secure && !plain {
		r.fail("Insecure or unsupported transport URL")
		return r
	}
	header := make(http.Header)
	for _, line := range strings.Split(rawHeaders, "\r\n") {
		if line == "" {
			continue
		}
		name, value, ok := strings.Cut(line, ":")
		if !ok || !httpguts.ValidHeaderFieldName(name) || !httpguts.ValidHeaderFieldValue(value) {
			r.fail("Invalid HTTP header")
			return r
		}
		switch strings.ToLower(name) {
		case "host", "content-length", "proxy-authorization", "connection", "upgrade":
			r.fail("Reserved HTTP header")
			return r
		}
		header.Add(name, strings.TrimSpace(value))
	}
	transport := &http.Transport{Proxy: nil, DisableCompression: true, ForceAttemptHTTP2: false,
		DialContext:         (&net.Dialer{Timeout: timeout, KeepAlive: 30 * time.Second}).DialContext,
		TLSHandshakeTimeout: timeout, ResponseHeaderTimeout: timeout, MaxResponseHeaderBytes: 64 * 1024}
	if proxyPort != 0 {
		proxy := &url.URL{Scheme: "http", Host: net.JoinHostPort("127.0.0.1", strconv.Itoa(proxyPort)), User: url.UserPassword("letsassist", proxyToken)}
		transport.Proxy = http.ProxyURL(proxy)
	}
	r.transport = transport
	client := &http.Client{Transport: transport, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	request, err := http.NewRequest(method, rawURL, bytes.NewReader(payload))
	if err != nil {
		r.fail("Invalid HTTP method or URL")
		return r
	}
	request.Header = header
	r.workers.Add(1)
	started = true
	go func() {
		defer r.workers.Done()
		defer clear(payload)
		operation, stop := context.WithTimeout(ctx, timeout)
		defer stop()
		if ws {
			connection, response, err := websocket.Dial(operation, rawURL, &websocket.DialOptions{HTTPClient: client, HTTPHeader: header, CompressionMode: websocket.CompressionDisabled})
			if err != nil {
				r.fail("WebSocket handshake failed")
				return
			}
			connection.SetReadLimit(int64(limit))
			r.mu.Lock()
			r.socket = connection
			r.status = response.StatusCode
			r.opened = true
			r.mu.Unlock()
			if ctx.Err() != nil {
				connection.CloseNow()
				return
			}
			r.workers.Add(1)
			go r.readMessages(connection)
			return
		}
		response, err := client.Do(request.WithContext(operation))
		if err != nil {
			r.fail("HTTP request failed")
			return
		}
		defer response.Body.Close()
		data, err := io.ReadAll(io.LimitReader(response.Body, int64(limit)+1))
		if err != nil || len(data) > limit {
			clear(data)
			r.fail("HTTP response failed or exceeds limit")
			return
		}
		r.mu.Lock()
		r.body = data
		r.status = response.StatusCode
		r.finished = true
		r.mu.Unlock()
	}()
	return r
}

//export la_http_abi
func la_http_abi() C.int32_t { return 1 }

//export la_http_start_proxy
func la_http_start_proxy(rawURL, method, headers *C.char, body unsafe.Pointer, length C.uint32_t, ws C.int32_t, timeout, limit C.uint32_t, direct, proxyPort C.int32_t, proxyToken *C.char) unsafe.Pointer {
	// Direct routing is explicit. Platform proxy discovery belongs to the shared adapter.
	if direct != 1 || length > 16*1024*1024 || (length > 0 && body == nil) {
		return nil
	}
	payload := C.GoBytes(body, C.int(length))
	r := newNativeHTTP(C.GoString(rawURL), C.GoString(method), C.GoString(headers), payload, ws != 0, time.Duration(timeout)*time.Millisecond, int(limit), int(proxyPort), C.GoString(proxyToken))
	handle := C.malloc(1)
	if handle == nil {
		r.fail("Request allocation failed")
		r.workers.Wait()
		return nil
	}
	nativeHTTPRequests.Lock()
	nativeHTTPRequests.items[handle] = r
	nativeHTTPRequests.Unlock()
	return handle
}

//export la_http_poll
func la_http_poll(handle unsafe.Pointer, status *C.int32_t) C.int32_t {
	r := httpRequest(handle)
	if r == nil || status == nil {
		return -1
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	*status = C.int32_t(r.status)
	if r.opened {
		return 1
	}
	if r.failure != "" {
		return -1
	}
	if r.opened || r.finished {
		return 1
	}
	return 0
}

//export la_http_copy
func la_http_copy(handle, buffer unsafe.Pointer, capacity C.uint32_t, wantError C.int32_t) C.int32_t {
	r := httpRequest(handle)
	if r == nil {
		return -1
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	data := r.body
	if wantError != 0 {
		data = []byte(r.failure)
	}
	if len(data) > 0 && buffer != nil && int(capacity) >= len(data) {
		C.memcpy(buffer, unsafe.Pointer(&data[0]), C.size_t(len(data)))
	}
	return C.int32_t(len(data))
}

//export la_http_abort
func la_http_abort(handle unsafe.Pointer) {
	if r := httpRequest(handle); r != nil {
		r.fail("Transport cancelled")
	}
}

//export la_ws_send
func la_ws_send(handle unsafe.Pointer, text *C.char, length, timeout C.uint32_t) C.int32_t {
	r := httpRequest(handle)
	if r == nil {
		return -1
	}
	if int(length) > r.limit || (length > 0 && text == nil) {
		r.fail("Invalid or oversized WebSocket send")
		return -1
	}
	r.mu.Lock()
	connection := r.socket
	r.mu.Unlock()
	if connection == nil {
		return -1
	}
	data := C.GoBytes(unsafe.Pointer(text), C.int(length))
	defer clear(data)
	if !utf8.Valid(data) {
		r.fail("Invalid WebSocket text")
		return -1
	}
	ctx, cancel := context.WithTimeout(r.ctx, time.Duration(timeout)*time.Millisecond)
	defer cancel()
	if connection.Write(ctx, websocket.MessageText, data) != nil {
		r.fail("WebSocket send failed")
		return -1
	}
	return 0
}

//export la_ws_receive
func la_ws_receive(handle, buffer unsafe.Pointer, capacity, timeout C.uint32_t) C.int32_t {
	r := httpRequest(handle)
	if r == nil {
		return -2
	}
	timer := time.NewTimer(time.Duration(timeout) * time.Millisecond)
	defer timer.Stop()
	select {
	case data := <-r.messages:
		defer clear(data)
		if len(data) > int(capacity) || (len(data) > 0 && buffer == nil) {
			r.fail("WebSocket message exceeds limit")
			return -2
		}
		if len(data) > 0 {
			C.memcpy(buffer, unsafe.Pointer(&data[0]), C.size_t(len(data)))
		}
		r.consumed <- struct{}{}
		return C.int32_t(len(data))
	case <-r.ctx.Done():
		return -2
	case <-timer.C:
		return -1
	}
}

//export la_ws_close
func la_ws_close(handle unsafe.Pointer) {
	if r := httpRequest(handle); r != nil {
		r.fail("WebSocket closed")
	}
}

//export la_http_free
func la_http_free(handle unsafe.Pointer) {
	nativeHTTPRequests.Lock()
	r := nativeHTTPRequests.items[handle]
	delete(nativeHTTPRequests.items, handle)
	nativeHTTPRequests.Unlock()
	if r == nil {
		return
	}
	r.fail("Transport closed")
	r.workers.Wait()
	if r.transport != nil {
		r.transport.CloseIdleConnections()
	}
	clear(r.body)
	select {
	case data := <-r.messages:
		clear(data)
	default:
	}
	C.free(handle)
}
