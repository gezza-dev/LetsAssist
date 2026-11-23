package rendezvous

import (
	"bytes"
	"context"
	"encoding/binary"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/pkg/httpws"
	"github.com/LetsAssistProject/letsassist/pkg/proxy"
	"github.com/coder/websocket"
)

func TestMQTTClientIDConstraints(t *testing.T) {
	id1, err := mqttClientID()
	if err != nil {
		t.Fatal(err)
	}
	id2, err := mqttClientID()
	if err != nil {
		t.Fatal(err)
	}
	if len(id1) == 0 || len(id1) > 23 {
		t.Fatalf("ClientID length out of MQTT 3.1.1 bounds: %q (%d)", id1, len(id1))
	}
	for _, r := range id1 {
		if !((r >= '0' && r <= '9') || (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z')) {
			t.Fatalf("ClientID %q contains non-alphanumeric rune %q", id1, r)
		}
	}
	if id1 == id2 {
		t.Fatalf("expected distinct random ClientIDs, got %q twice", id1)
	}
}

func TestMQTTPacketCodecsAndStreamFraming(t *testing.T) {
	connectPkt, err := mqttEncodeConnect("la0123456789ab", "public", "secret", 45)
	if err != nil {
		t.Fatal(err)
	}
	subPkt, err := mqttEncodeSubscribe(1, "la/v2/deadbeef/r")
	if err != nil {
		t.Fatal(err)
	}
	pubPkt, err := mqttEncodePublishQoS0("la/v2/deadbeef/r", []byte("hello-mqtt-rendezvous"))
	if err != nil {
		t.Fatal(err)
	}
	pingPkt := mqttEncodePingReq()

	// 1. Coalesced frames: feed all 4 packets inside a single WebSocket binary chunk.
	var dec mqttStreamDecoder
	defer dec.Clear()
	joined := bytes.Join([][]byte{connectPkt, subPkt, pubPkt, pingPkt}, nil)
	frames, err := dec.Push(joined)
	if err != nil {
		t.Fatalf("coalesced Push failed: %v", err)
	}
	if len(frames) != 4 {
		t.Fatalf("got %d frames, want 4", len(frames))
	}
	if frames[0].PacketType != mqttPktConnect || frames[1].PacketType != mqttPktSubscribe ||
		frames[2].PacketType != mqttPktPublish || frames[3].PacketType != mqttPktPingReq {
		t.Fatalf("unexpected coalesced packet types: %+v", frames)
	}
	topic, payload, retained, err := mqttParsePublish(frames[2].Flags, frames[2].Body)
	if err != nil || retained || topic != "la/v2/deadbeef/r" || payload != "hello-mqtt-rendezvous" {
		t.Fatalf("mqttParsePublish=(%q, %q, %v, %v)", topic, payload, retained, err)
	}

	// 2. Fragmented frame: split a 4 KB PUBLISH packet across 3 binary chunks.
	bigPayload := strings.Repeat("Z", MaxPublicPacketBytes)
	bigPub, err := mqttEncodePublishQoS0("la/v2/abcd/a", []byte(bigPayload))
	if err != nil {
		t.Fatal(err)
	}
	c1, c2, c3 := bigPub[:1], bigPub[1:1200], bigPub[1200:]
	if f, err := dec.Push(c1); err != nil || len(f) != 0 {
		t.Fatalf("chunk 1: frames=%d err=%v", len(f), err)
	}
	if f, err := dec.Push(c2); err != nil || len(f) != 0 {
		t.Fatalf("chunk 2: frames=%d err=%v", len(f), err)
	}
	f3, err := dec.Push(c3)
	if err != nil || len(f3) != 1 {
		t.Fatalf("chunk 3: frames=%d err=%v", len(f3), err)
	}
	gotTopic, gotPayload, gotRetained, err := mqttParsePublish(f3[0].Flags, f3[0].Body)
	if err != nil || gotRetained || gotTopic != "la/v2/abcd/a" || gotPayload != bigPayload {
		t.Fatalf("fragmented PUBLISH mismatch: topic=%q len=%d retained=%v err=%v", gotTopic, len(gotPayload), gotRetained, err)
	}

	// 3. Retained PUBLISH flag must be detected so callers can discard stale broker state.
	_, _, retainedFlag, err := mqttParsePublish(0x01, f3[0].Body)
	if err != nil || !retainedFlag {
		t.Fatalf("expected retained=true, got retained=%v err=%v", retainedFlag, err)
	}

	// 4. CONNACK / SUBACK validation.
	if err := mqttParseConnAck([]byte{0x00, 0x00}); err != nil {
		t.Fatalf("valid CONNACK rejected: %v", err)
	}
	if err := mqttParseConnAck([]byte{0x00, 0x05}); err == nil {
		t.Fatal("unauthorized CONNACK accepted")
	}
	if err := mqttParseSubAck([]byte{0x00, 0x01, 0x00}, 1); err != nil {
		t.Fatalf("valid SUBACK rejected: %v", err)
	}
	if err := mqttParseSubAck([]byte{0x00, 0x01, 0x80}, 1); err == nil {
		t.Fatal("rejected SUBACK (0x80) accepted")
	}

	// 5. Oversized RemainingLength must fail closed.
	oversized := []byte{mqttPktPublish, 0xff, 0xff, 0x01, 0x00}
	if _, err := dec.Push(oversized); err == nil {
		t.Fatal("oversized MQTT frame accepted")
	}
}

func TestHTTPWSChannelClientBinaryMQTTHandshake(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, err := websocket.Accept(w, r, &websocket.AcceptOptions{
			Subprotocols: []string{"mqtt"},
		})
		if err != nil {
			return
		}
		defer c.CloseNow()

		var dec mqttStreamDecoder
		defer dec.Clear()
		for {
			typ, data, err := c.Read(r.Context())
			if err != nil || typ != websocket.MessageBinary {
				return
			}
			frames, err := dec.Push(data)
			if err != nil {
				return
			}
			for _, f := range frames {
				switch f.PacketType {
				case mqttPktConnect:
					_ = c.Write(r.Context(), websocket.MessageBinary, []byte{mqttPktConnAck, 0x02, 0x00, 0x00})
				case mqttPktSubscribe:
					if len(f.Body) >= 2 {
						id := binary.BigEndian.Uint16(f.Body[:2])
						var resp [5]byte
						resp[0] = mqttPktSubAck
						resp[1] = 3
						binary.BigEndian.PutUint16(resp[2:4], id)
						resp[4] = 0x00
						_ = c.Write(r.Context(), websocket.MessageBinary, resp[:])
					}
				case mqttPktPingReq:
					_ = c.Write(r.Context(), websocket.MessageBinary, []byte{mqttPktPingResp, 0x00})
				}
			}
		}
	}))
	defer srv.Close()

	directCfg := proxy.Config{}
	client := NewHTTPWSChannelClient(httpws.NewClient(httpws.Config{ProxySnapshot: &directCfg}))
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()

	wsURL := "ws" + strings.TrimPrefix(srv.URL, "http") + "/mqtt"
	ws, err := client.DialWSBinary(ctx, wsURL, []string{"mqtt"})
	if err != nil {
		t.Fatal(err)
	}
	defer ws.Close()

	cid, _ := mqttClientID()
	connPkt, _ := mqttEncodeConnect(cid, "", "", 45)
	if err := ws.SendBinary(ctx, connPkt); err != nil {
		t.Fatal(err)
	}
	raw, err := ws.ReceiveBinary(ctx)
	if err != nil {
		t.Fatal(err)
	}
	var dec mqttStreamDecoder
	frames, err := dec.Push(raw)
	if err != nil || len(frames) != 1 || frames[0].PacketType != mqttPktConnAck {
		t.Fatalf("expected CONNACK, got frames=%+v err=%v", frames, err)
	}
	if err := mqttParseConnAck(frames[0].Body); err != nil {
		t.Fatal(err)
	}
}
