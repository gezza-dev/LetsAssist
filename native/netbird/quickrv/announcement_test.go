package quickrv

import (
	"encoding/base64"
	"encoding/json"
	"strings"
	"testing"
)

func eventFor(raw string) string {
	b, _ := json.Marshal(map[string]string{"event": "message", "message": raw})
	return string(b)
}
func TestEncryptedAnnouncements(t *testing.T) {
	const id = "123456789"
	const url = "https://sample-test.trycloudflare.com"
	raw, e := SealAnnouncement(id, url, 1300)
	if e != nil {
		t.Fatal(e)
	}
	second, _ := SealAnnouncement(id, url, 1300)
	if raw == second || strings.Contains(raw, id) || strings.Contains(raw, url) || strings.Contains(raw, `"id"`) {
		t.Fatal("plaintext leak or missing randomness")
	}
	a, ok := openAnnouncement(id, raw)
	if !ok || a.URL != url || a.Expires != 1300 {
		t.Fatal("round trip")
	}
	// Check the authenticated plaintext contains only URL and expiry, not ID.
	var env sealedAnnouncement
	json.Unmarshal([]byte(raw), &env)
	salt, _ := base64.StdEncoding.DecodeString(env.Salt)
	nonce, _ := base64.StdEncoding.DecodeString(env.Nonce)
	data, _ := base64.StdEncoding.DecodeString(env.Data)
	plain, e := announcementCipher(id, salt).Open(nil, nonce, data, []byte(announcementContext+id))
	if e != nil || strings.Contains(string(plain), `"id"`) || strings.Contains(string(plain), id) {
		t.Fatal("ID in plaintext")
	}
	var fields map[string]any
	json.Unmarshal(plain, &fields)
	if len(fields) != 2 {
		t.Fatal("unexpected encrypted fields")
	}
	for _, field := range []string{"salt", "nonce", "data"} {
		var fields map[string]any
		json.Unmarshal([]byte(raw), &fields)
		b, _ := base64.StdEncoding.DecodeString(fields[field].(string))
		b[0] ^= 1
		fields[field] = base64.StdEncoding.EncodeToString(b)
		changed, _ := json.Marshal(fields)
		if _, ok := openAnnouncement(id, string(changed)); ok {
			t.Fatalf("tampered %s accepted", field)
		}
	}
	if _, ok := openAnnouncement("987654321", raw); ok {
		t.Fatal("wrong ID accepted")
	}
	records := eventFor(raw)
	if FindAnnouncement(records, id, 1000) != url {
		t.Fatal("valid record rejected")
	}
	if FindAnnouncement(records, id, 1300) != "" || FindAnnouncement(records, id, 900) != "" {
		t.Fatal("expiry bypass")
	}
	if FindAnnouncement(eventFor(`{"version":1,"id":"123456789","url":"`+url+`","expires":1300}`), id, 1000) != "" {
		t.Fatal("plaintext fallback")
	}
	if FindAnnouncement(records+"\n"+eventFor("invalid"), id, 1000) != url {
		t.Fatal("malformed suffix hides valid record")
	}
	newer, _ := SealAnnouncement(id, "https://new-test.trycloudflare.com", 1300)
	if FindAnnouncement(records+"\n"+eventFor(newer), id, 1000) != "https://new-test.trycloudflare.com" {
		t.Fatal("newest record not selected")
	}
	if FindAnnouncement(strings.Repeat("x", 262145), id, 1000) != "" {
		t.Fatal("oversize accepted")
	}
	if _, e := SealAnnouncement(id, "https://a.trycloudflare.com.evil.example", 1300); e == nil {
		t.Fatal("invalid URL sealed")
	}
	var old sealedAnnouncement
	json.Unmarshal([]byte(raw), &old)
	old.Version = 1
	b, _ := json.Marshal(old)
	if _, ok := openAnnouncement(id, string(b)); ok {
		t.Fatal("version downgrade accepted")
	}
}
