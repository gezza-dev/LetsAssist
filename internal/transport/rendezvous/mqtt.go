package rendezvous

import (
	"bytes"
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"unicode/utf8"
)

const (
	mqttPktConnect    byte = 0x10
	mqttPktConnAck    byte = 0x20
	mqttPktPublish    byte = 0x30
	mqttPktSubscribe  byte = 0x80
	mqttPktSubAck     byte = 0x90
	mqttPktPingReq    byte = 0xC0
	mqttPktPingResp   byte = 0xD0
	mqttPktDisconnect byte = 0xE0

	mqttKeepAliveSeconds = 45
	mqttMaxPacketLen     = 16384
	mqttMaxStreamBuf     = 32768
)

var (
	errMQTTProtocol = errors.New("invalid MQTT packet")
	errMQTTTooLarge = errors.New("MQTT packet exceeds limit")
)

type mqttFrame struct {
	PacketType byte
	Flags      byte
	Body       []byte
}

// mqttClientID generates a strict MQTT 3.1.1 §3.1.3.1 compliant ClientID (14 alphanumeric chars <= 23).
func mqttClientID() (string, error) {
	var raw [6]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", err
	}
	return "la" + hex.EncodeToString(raw[:]), nil
}

func mqttEncodeVarInt(n int) ([]byte, error) {
	if n < 0 || n > mqttMaxPacketLen {
		return nil, errMQTTTooLarge
	}
	var out [4]byte
	i := 0
	for {
		b := byte(n % 128)
		n /= 128
		if n > 0 {
			b |= 0x80
		}
		out[i] = b
		i++
		if n == 0 {
			break
		}
	}
	return out[:i], nil
}

// mqttDecodeVarInt decodes an MQTT Remaining Length field.
// Returns (value, bytesConsumed, complete, err).
func mqttDecodeVarInt(b []byte) (int, int, bool, error) {
	mul := 1
	val := 0
	for i := 0; i < len(b) && i < 4; i++ {
		val += int(b[i]&0x7f) * mul
		if val > mqttMaxPacketLen {
			return 0, 0, false, errMQTTTooLarge
		}
		if b[i]&0x80 == 0 {
			return val, i + 1, true, nil
		}
		if i == 3 {
			return 0, 0, false, errMQTTProtocol
		}
		mul *= 128
	}
	return 0, 0, false, nil
}

func mqttAppendString(dst *bytes.Buffer, s string) error {
	if len(s) > 0xffff {
		return errMQTTTooLarge
	}
	var l [2]byte
	binary.BigEndian.PutUint16(l[:], uint16(len(s)))
	dst.Write(l[:])
	dst.WriteString(s)
	return nil
}

func mqttBuildPacket(header byte, body []byte) ([]byte, error) {
	rem, err := mqttEncodeVarInt(len(body))
	if err != nil {
		return nil, err
	}
	out := make([]byte, 0, 1+len(rem)+len(body))
	out = append(out, header)
	out = append(out, rem...)
	out = append(out, body...)
	return out, nil
}

func mqttEncodeConnect(clientID, username, password string, keepAlive uint16) ([]byte, error) {
	if clientID == "" || len(clientID) > 23 {
		return nil, errMQTTProtocol
	}
	var body bytes.Buffer
	_ = mqttAppendString(&body, "MQTT") // Protocol Name
	body.WriteByte(0x04)                // Protocol Level 4 (MQTT 3.1.1)

	flags := byte(0x02) // CleanSession=1
	if username != "" {
		flags |= 0x80
	}
	if password != "" {
		flags |= 0x40
	}
	body.WriteByte(flags)

	var ka [2]byte
	binary.BigEndian.PutUint16(ka[:], keepAlive)
	body.Write(ka[:])

	if err := mqttAppendString(&body, clientID); err != nil {
		return nil, err
	}
	if username != "" {
		if err := mqttAppendString(&body, username); err != nil {
			return nil, err
		}
	}
	if password != "" {
		if err := mqttAppendString(&body, password); err != nil {
			return nil, err
		}
	}
	return mqttBuildPacket(mqttPktConnect, body.Bytes())
}

func mqttEncodeSubscribe(packetID uint16, topic string) ([]byte, error) {
	if packetID == 0 || topic == "" {
		return nil, errMQTTProtocol
	}
	var body bytes.Buffer
	var id [2]byte
	binary.BigEndian.PutUint16(id[:], packetID)
	body.Write(id[:])
	if err := mqttAppendString(&body, topic); err != nil {
		return nil, err
	}
	body.WriteByte(0x00) // Requested QoS 0
	return mqttBuildPacket(mqttPktSubscribe|0x02, body.Bytes())
}

func mqttEncodePublishQoS0(topic string, payload []byte) ([]byte, error) {
	if topic == "" || len(payload) > MaxPublicPacketBytes {
		return nil, errMQTTTooLarge
	}
	var body bytes.Buffer
	if err := mqttAppendString(&body, topic); err != nil {
		return nil, err
	}
	body.Write(payload)
	return mqttBuildPacket(mqttPktPublish, body.Bytes()) // DUP=0, QoS=0, RETAIN=0
}

func mqttEncodePingReq() []byte {
	return []byte{mqttPktPingReq, 0x00}
}

func mqttEncodeDisconnect() []byte {
	return []byte{mqttPktDisconnect, 0x00}
}

func mqttParseConnAck(body []byte) error {
	if len(body) != 2 {
		return errMQTTProtocol
	}
	if body[1] != 0x00 {
		return fmt.Errorf("MQTT CONNACK rejected (code=%d)", body[1])
	}
	return nil
}

func mqttParseSubAck(body []byte, expectedPacketID uint16) error {
	if len(body) < 3 {
		return errMQTTProtocol
	}
	gotID := binary.BigEndian.Uint16(body[0:2])
	if gotID != expectedPacketID {
		return fmt.Errorf("MQTT SUBACK packet id mismatch: got %d want %d", gotID, expectedPacketID)
	}
	if body[2] == 0x80 {
		return errors.New("MQTT broker rejected subscription")
	}
	return nil
}

// mqttParsePublish decodes a PUBLISH packet body.
// Retained messages are flagged via retained=true so callers can ignore stale broker state.
func mqttParsePublish(flags byte, body []byte) (topic string, payload string, retained bool, err error) {
	retained = (flags & 0x01) != 0
	qos := (flags >> 1) & 0x03
	if qos == 3 || len(body) < 2 {
		return "", "", false, errMQTTProtocol
	}
	tlen := int(binary.BigEndian.Uint16(body[0:2]))
	offset := 2 + tlen
	if offset > len(body) {
		return "", "", false, errMQTTProtocol
	}
	topic = string(body[2:offset])
	if qos > 0 {
		if offset+2 > len(body) {
			return "", "", false, errMQTTProtocol
		}
		offset += 2 // Skip Packet Identifier for QoS 1/2
	}
	rawPayload := body[offset:]
	if len(rawPayload) > MaxPublicPacketBytes || !utf8.Valid(rawPayload) {
		return topic, "", retained, errMQTTTooLarge
	}
	return topic, string(rawPayload), retained, nil
}

// mqttStreamDecoder buffers binary WebSocket frames and emits complete MQTT packets,
// handling both fragmented MQTT packets across multiple WS frames and coalesced MQTT
// packets within a single WS frame.
type mqttStreamDecoder struct {
	buf []byte
}

func (d *mqttStreamDecoder) Push(chunk []byte) ([]mqttFrame, error) {
	if len(d.buf)+len(chunk) > mqttMaxStreamBuf {
		clear(d.buf)
		d.buf = nil
		return nil, errMQTTTooLarge
	}
	d.buf = append(d.buf, chunk...)

	var frames []mqttFrame
	for len(d.buf) >= 2 {
		remLen, consumed, complete, err := mqttDecodeVarInt(d.buf[1:])
		if err != nil {
			clear(d.buf)
			d.buf = nil
			return nil, err
		}
		if !complete {
			break
		}
		total := 1 + consumed + remLen
		if len(d.buf) < total {
			break
		}
		hdr := d.buf[0]
		body := make([]byte, remLen)
		copy(body, d.buf[1+consumed:total])
		frames = append(frames, mqttFrame{
			PacketType: hdr & 0xf0,
			Flags:      hdr & 0x0f,
			Body:       body,
		})
		remaining := len(d.buf) - total
		copy(d.buf, d.buf[total:])
		clear(d.buf[remaining:])
		d.buf = d.buf[:remaining]
	}
	return frames, nil
}

func (d *mqttStreamDecoder) Clear() {
	clear(d.buf)
	d.buf = nil
}
