package i18n

import (
	"bufio"
	"bytes"
	"fmt"
	"io"
	"os"
	"runtime"
	"strings"
	"sync"

	"github.com/LetsAssistProject/letsassist/languages"
)

// LanguageOption describes a selectable UI language.
type LanguageOption struct {
	Code  string // "system", "en", "de", "es", "fr", "it", "pt"
	Label string
}

var SupportedLanguages = []LanguageOption{
	{Code: "system", Label: "System"},
	{Code: "en", Label: "English"},
	{Code: "de", Label: "Deutsch"},
	{Code: "es", Label: "Español"},
	{Code: "fr", Label: "Français"},
	{Code: "it", Label: "Italiano"},
	{Code: "pt", Label: "Português"},
}

// Localizer manages embedded Gettext .po catalogs and live UI language switching.
type Localizer struct {
	mu        sync.RWMutex
	catalogs  map[string]map[string]string
	requested string
	effective string
	nextObsID int
	observers map[int]func(lang string)
}

var defaultLocalizer = mustNewEmbeddedLocalizer()

func Default() *Localizer { return defaultLocalizer }

func mustNewEmbeddedLocalizer() *Localizer {
	l := &Localizer{
		catalogs:  make(map[string]map[string]string),
		requested: "system",
		effective: "en",
		observers: make(map[int]func(lang string)),
	}
	files := map[string]string{
		"en": "letsassist.po",
		"de": "letsassist.de.po",
		"es": "letsassist.es.po",
		"fr": "letsassist.fr.po",
		"it": "letsassist.it.po",
		"pt": "letsassist.pt.po",
	}
	for code, fileName := range files {
		raw, err := languages.FS.ReadFile(fileName)
		if err != nil {
			l.catalogs[code] = make(map[string]string)
			continue
		}
		cat, err := ParsePO(bytes.NewReader(raw))
		if err != nil {
			l.catalogs[code] = make(map[string]string)
			continue
		}
		l.catalogs[code] = cat
	}
	l.SetLanguage("system")
	return l
}

// ParsePO parses a UTF-8 Gettext .po stream into a msgid -> msgstr map.
func ParsePO(r io.Reader) (map[string]string, error) {
	out := make(map[string]string, 256)
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 0, 64*1024), 1024*1024)

	const (
		secNone = iota
		secCtxt
		secID
		secStr
	)
	sec := secNone
	var curID, curStr strings.Builder

	commit := func() {
		id := curID.String()
		str := curStr.String()
		if id != "" && str != "" {
			out[id] = str
		}
		curID.Reset()
		curStr.Reset()
		sec = secNone
	}

	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			if line == "" && sec == secStr {
				commit()
			}
			continue
		}
		switch {
		case strings.HasPrefix(line, "msgctxt "):
			if sec == secStr {
				commit()
			}
			sec = secCtxt
		case strings.HasPrefix(line, "msgid "):
			if sec == secStr {
				commit()
			}
			sec = secID
			curID.Reset()
			curID.WriteString(unquotePO(strings.TrimSpace(strings.TrimPrefix(line, "msgid "))))
		case strings.HasPrefix(line, "msgstr "):
			sec = secStr
			curStr.Reset()
			curStr.WriteString(unquotePO(strings.TrimSpace(strings.TrimPrefix(line, "msgstr "))))
		case strings.HasPrefix(line, "\"") && strings.HasSuffix(line, "\""):
			val := unquotePO(line)
			if sec == secID {
				curID.WriteString(val)
			} else if sec == secStr {
				curStr.WriteString(val)
			}
		}
	}
	if sec == secStr {
		commit()
	}
	return out, sc.Err()
}

func unquotePO(s string) string {
	if len(s) < 2 || s[0] != '"' || s[len(s)-1] != '"' {
		return ""
	}
	inner := s[1 : len(s)-1]
	var b strings.Builder
	b.Grow(len(inner))
	for i := 0; i < len(inner); i++ {
		if inner[i] != '\\' || i+1 >= len(inner) {
			b.WriteByte(inner[i])
			continue
		}
		i++
		switch inner[i] {
		case 'n':
			b.WriteByte('\n')
		case 'r':
			b.WriteByte('\r')
		case 't':
			b.WriteByte('\t')
		case '"':
			b.WriteByte('"')
		case '\\':
			b.WriteByte('\\')
		default:
			b.WriteByte(inner[i])
		}
	}
	return b.String()
}

// DetectSystemLanguage matches the system's language preferences to a supported catalog.
func DetectSystemLanguage() string {
	candidates := []string{
		os.Getenv("LC_ALL"),
		os.Getenv("LC_MESSAGES"),
		os.Getenv("LANG"),
		os.Getenv("LANGUAGE"),
	}
	preferred := detectOSPreferredLanguages()
	if runtime.GOOS == "windows" {
		candidates = append(preferred, candidates...)
	} else {
		candidates = append(candidates, preferred...)
	}

	for _, raw := range candidates {
		v := strings.ToLower(strings.TrimSpace(raw))
		if len(v) >= 2 {
			code := v[:2]
			switch code {
			case "en", "de", "es", "fr", "it", "pt":
				return code
			}
		}
	}
	return "en"
}

func normalizeLanguageCode(code string) (requested, effective string) {
	c := strings.ToLower(strings.TrimSpace(code))
	if c == "" || c == "system" || c == "auto" {
		return "system", DetectSystemLanguage()
	}
	if len(c) > 2 {
		c = c[:2]
	}
	switch c {
	case "en", "de", "es", "fr", "it", "pt":
		return c, c
	default:
		return "en", "en"
	}
}

// SetLanguage switches the active language and notifies all registered live UI observers.
func (l *Localizer) SetLanguage(code string) {
	req, eff := normalizeLanguageCode(code)
	l.mu.Lock()
	changed := l.requested != req || l.effective != eff
	l.requested = req
	l.effective = eff
	var cbs []func(string)
	if changed {
		cbs = make([]func(string), 0, len(l.observers))
		for _, fn := range l.observers {
			cbs = append(cbs, fn)
		}
	}
	l.mu.Unlock()

	for _, fn := range cbs {
		fn(eff)
	}
}

func (l *Localizer) RequestedLanguage() string {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return l.requested
}

func (l *Localizer) EffectiveLanguage() string {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return l.effective
}

// OnChange registers a callback invoked whenever the effective UI language changes.
// Returns an unsubscribe function.
func (l *Localizer) OnChange(fn func(lang string)) func() {
	if fn == nil {
		return func() {}
	}
	l.mu.Lock()
	l.nextObsID++
	id := l.nextObsID
	l.observers[id] = fn
	l.mu.Unlock()
	return func() {
		l.mu.Lock()
		delete(l.observers, id)
		l.mu.Unlock()
	}
}

// T translates msgid in the active language, stripping LCL '&' mnemonics cleanly.
func (l *Localizer) T(msgid string) string {
	l.mu.RLock()
	cat := l.catalogs[l.effective]
	val := ""
	if cat != nil {
		val = cat[msgid]
	}
	l.mu.RUnlock()
	if val == "" {
		val = msgid
	}
	return stripMnemonic(val)
}

// Tf translates a format string and interpolates args via fmt.Sprintf.
func (l *Localizer) Tf(msgid string, args ...any) string {
	return fmt.Sprintf(l.T(msgid), args...)
}

func stripMnemonic(s string) string {
	if !strings.ContainsRune(s, '&') {
		return s
	}
	var b strings.Builder
	b.Grow(len(s))
	for i := 0; i < len(s); i++ {
		if s[i] == '&' {
			if i+1 < len(s) && s[i+1] == '&' {
				b.WriteByte('&')
				i++
				continue
			}
			// Preserve standalone '&' when followed by whitespace or end-of-string
			// (e.g. "Screen & System Audio Recording").
			if i+1 >= len(s) || s[i+1] == ' ' || s[i+1] == '\t' || s[i+1] == '\n' || s[i+1] == '\r' {
				b.WriteByte('&')
				continue
			}
			continue
		}
		b.WriteByte(s[i])
	}
	return b.String()
}

// OneTimePassword labels the local password and titles the remote password prompt.
const OneTimePassword = "One-time password"

func T(msgid string) string                   { return defaultLocalizer.T(msgid) }
func Tf(msgid string, args ...any) string     { return defaultLocalizer.Tf(msgid, args...) }
func SetLanguage(code string)                 { defaultLocalizer.SetLanguage(code) }
func OnLanguageChange(fn func(string)) func() { return defaultLocalizer.OnChange(fn) }
