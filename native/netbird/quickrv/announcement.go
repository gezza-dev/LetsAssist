package quickrv

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"

	"golang.org/x/crypto/pbkdf2"
)

const announcementContext = "LetsAssist quick announcement v2|"
const announcementIterations = 100000

type sealedAnnouncement struct {
	Version int    `json:"version"`
	Salt    string `json:"salt"`
	Nonce   string `json:"nonce"`
	Data    string `json:"data"`
}
type announcement struct {
	URL     string `json:"url"`
	Expires int64  `json:"expires"`
}

func validID(id string) bool {
	if len(id) != 9 {
		return false
	}
	for _, c := range id {
		if c < '0' || c > '9' {
			return false
		}
	}
	return true
}
func validAnnouncementURL(url string) bool {
	const suffix = ".trycloudflare.com"
	if !strings.HasPrefix(url, "https://") || !strings.HasSuffix(url, suffix) {
		return false
	}
	host := strings.TrimSuffix(strings.TrimPrefix(url, "https://"), suffix)
	if len(host) == 0 || len(host) > 63 || host[0] == '-' || host[len(host)-1] == '-' {
		return false
	}
	for _, c := range host {
		if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-') {
			return false
		}
	}
	return true
}
func announcementCipher(id string, salt []byte) cipher.AEAD {
	key := pbkdf2.Key([]byte(id), salt, announcementIterations, 32, sha256.New)
	defer clear(key)
	block, _ := aes.NewCipher(key)
	gcm, _ := cipher.NewGCM(block)
	return gcm
}

// ID-derived encryption hides plaintext from casual observation, but a short
// public locator is not a strong secret. Session authentication remains required.
func SealAnnouncement(id, url string, expires int64) (string, error) {
	if !validID(id) || !validAnnouncementURL(url) || expires <= 0 {
		return "", errors.New("invalid announcement")
	}
	salt := make([]byte, 16)
	nonce := make([]byte, 12)
	if _, e := rand.Read(salt); e != nil {
		return "", e
	}
	if _, e := rand.Read(nonce); e != nil {
		return "", e
	}
	plain, _ := json.Marshal(announcement{url, expires})
	data := announcementCipher(id, salt).Seal(nil, nonce, plain, []byte(announcementContext+id))
	b64 := base64.StdEncoding.EncodeToString
	raw, _ := json.Marshal(sealedAnnouncement{2, b64(salt), b64(nonce), b64(data)})
	return string(raw), nil
}
func openAnnouncement(id, raw string) (announcement, bool) {
	var result announcement
	var env sealedAnnouncement
	if len(raw) > 4096 || json.Unmarshal([]byte(raw), &env) != nil || env.Version != 2 {
		return result, false
	}
	salt, e := base64.StdEncoding.DecodeString(env.Salt)
	if e != nil || len(salt) != 16 {
		return result, false
	}
	nonce, e := base64.StdEncoding.DecodeString(env.Nonce)
	if e != nil || len(nonce) != 12 {
		return result, false
	}
	data, e := base64.StdEncoding.DecodeString(env.Data)
	if e != nil || len(data) < 16 || len(data) > 1024 {
		return result, false
	}
	plain, e := announcementCipher(id, salt).Open(nil, nonce, data, []byte(announcementContext+id))
	if e != nil || json.Unmarshal(plain, &result) != nil || !validAnnouncementURL(result.URL) {
		return announcement{}, false
	}
	return result, true
}

// Bound expensive KDF work on an unauthenticated public topic; newest first.
func FindAnnouncement(records, id string, now int64) string {
	if len(records) > 262144 || !validID(id) {
		return ""
	}
	lines := strings.Split(records, "\n")
	attempts := 0
	for i := len(lines) - 1; i >= 0 && attempts < 8; i-- {
		var event struct {
			Event   string `json:"event"`
			Message string `json:"message"`
		}
		if len(lines[i]) > 8192 || json.Unmarshal([]byte(lines[i]), &event) != nil || event.Event != "message" {
			continue
		}
		attempts++
		a, ok := openAnnouncement(id, event.Message)
		if ok && a.Expires > now && a.Expires-now <= 360 {
			return a.URL
		}
	}
	return ""
}
