package config

import (
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/url"
	"reflect"
	"strconv"
	"strings"

	"github.com/LetsAssistProject/letsassist/pkg/proxy"
)

const (
	DefaultListeningPort uint16 = 45820
	MaxRecentTargets            = 12
	MaxCustomNostrRelays        = 5
	MaxCustomMQTTRelays         = 5
)

// DefaultNostrRelays lists the 5 built-in public WSS Nostr relays.
var DefaultNostrRelays = []string{
	"wss://nos.lol",
	"wss://relay.primal.net",
	"wss://nostr.mom",
	"wss://nostr.oxtr.dev",
	"wss://relay.ditto.pub",
}

// MQTTBroker describes one MQTT-over-WSS rendezvous endpoint and optional CONNECT credentials.
// Credentials are kept separate from URL so they are never logged or embedded in OPAQUE bindings.
type MQTTBroker struct {
	URL      string
	Username string
	Password string
}

// DefaultMQTTBrokers lists the 4 built-in public MQTT-over-WSS fallback brokers.
var DefaultMQTTBrokers = []MQTTBroker{
	{URL: "wss://public.cloud.shiftr.io/mqtt", Username: "public", Password: "public"},
	{URL: "wss://broker.hivemq.com:8884/mqtt"},
	{URL: "wss://test.mosquitto.org:8081/mqtt"},
	{URL: "wss://broker.emqx.io:8084/mqtt"},
}

// DefaultMQTTRelayURLs returns the display URLs of DefaultMQTTBrokers.
func DefaultMQTTRelayURLs() []string {
	out := make([]string, len(DefaultMQTTBrokers))
	for i, b := range DefaultMQTTBrokers {
		out[i] = b.URL
	}
	return out
}

// ThemeMode controls application appearance (Default: ThemeDark).
type ThemeMode string

const (
	ThemeDark   ThemeMode = "dark"
	ThemeLight  ThemeMode = "light"
	ThemeSystem ThemeMode = "system"
)

// ProxyMode represents the user's outbound proxy mode selection.
type ProxyMode string

const (
	ProxyModeNone   ProxyMode = "none"
	ProxyModeSystem ProxyMode = "system"
	ProxyModePAC    ProxyMode = "pac"
	ProxyModeManual ProxyMode = "manual"
)

// ProxySettings maps cleanly to settings.json's "proxy" section from Pascal 1.0.0.
type ProxySettings struct {
	Mode                    ProxyMode           `json:"mode"`
	Type                    string              `json:"type"` // "http", "https", "socks5"
	Host                    string              `json:"host"`
	Port                    string              `json:"port"`
	Authenticate            string              `json:"authenticate"` // "0" or "1"
	Username                string              `json:"username"`
	PasswordProtected       string              `json:"passwordProtected"`
	VerifyCertificate       string              `json:"verifyCertificate"` // "0" or "1"
	PACURL                  string              `json:"pacUrl,omitempty"`
	SystemCredentialProxy   string              `json:"systemCredentialProxy"`
	SystemUsername          string              `json:"systemUsername"`
	SystemPasswordProtected string              `json:"systemPasswordProtected"`
	ManualProfiles          manualProxyProfiles `json:"manualProfiles"`
}

// ToProxyConfig converts persisted ProxySettings into a live pkg/proxy.Config.
func (p ProxySettings) ToProxyConfig() (proxy.Config, error) {
	switch p.Mode {
	case "", "direct", ProxyModeNone:
		return proxy.Config{}, nil
	case ProxyModeSystem:
		return proxy.Config{
			PAC:               "auto",
			CredentialScope:   strings.TrimSpace(p.SystemCredentialProxy),
			User:              strings.TrimSpace(p.SystemUsername),
			PasswordProtected: strings.TrimSpace(p.SystemPasswordProtected),
		}, nil
	case ProxyModePAC:
		pacURL := strings.TrimSpace(p.PACURL)
		if pacURL == "" {
			pacURL = "auto"
		}
		return proxy.Config{
			PAC:               pacURL,
			CredentialScope:   strings.TrimSpace(p.SystemCredentialProxy),
			User:              strings.TrimSpace(p.SystemUsername),
			PasswordProtected: strings.TrimSpace(p.SystemPasswordProtected),
		}, nil
	case ProxyModeManual:
		scheme := strings.ToLower(strings.TrimSpace(p.Type))
		if scheme == "" {
			scheme = "http"
		}
		if scheme != "http" && scheme != "https" && scheme != "socks5" {
			return proxy.Config{}, fmt.Errorf("unsupported proxy scheme %q", scheme)
		}
		host := strings.TrimSpace(p.Host)
		portNum, err := strconv.Atoi(strings.TrimSpace(p.Port))
		if err != nil || host == "" || portNum < 1 || portNum > 65535 {
			return proxy.Config{}, fmt.Errorf("invalid manual proxy host/port")
		}
		u := &url.URL{
			Scheme: scheme,
			Host:   net.JoinHostPort(strings.Trim(host, "[]"), strconv.Itoa(portNum)),
		}
		cfg := proxy.Config{
			URL:           u.String(),
			SkipTLSVerify: p.VerifyCertificate == "0" || strings.EqualFold(p.VerifyCertificate, "false"),
		}
		if p.Authenticate == "1" || strings.EqualFold(p.Authenticate, "true") {
			cfg.User = strings.TrimSpace(p.Username)
			cfg.PasswordProtected = strings.TrimSpace(p.PasswordProtected)
		}
		return cfg, nil
	default:
		return proxy.Config{}, fmt.Errorf("unknown proxy mode %q", p.Mode)
	}
}

// AppSettings aggregates all user-configurable LetsAssist settings (Tailcat-only; NetBird removed).
type AppSettings struct {
	Language                string
	Theme                   ThemeMode
	ListeningPort           uint16
	DisplaySelection        string
	QualityMonitorEnabled   bool
	SaveLocalDiagnosticLogs bool
	WallpaperRestore        bool
	GrayscaleFontSmoothing  bool
	AlwaysElevateWindows    bool
	RecentTargets           []string
	CustomNostrRelays       []string
	CustomMQTTRelays        []string
	Proxy                   ProxySettings
}

// DefaultAppSettings returns LetsAssist's out-of-the-box settings matching Pascal 1.0.0.
func DefaultAppSettings() AppSettings {
	return AppSettings{
		Language:                "", // Auto-detect system locale
		Theme:                   ThemeDark,
		ListeningPort:           DefaultListeningPort,
		DisplaySelection:        "primary",
		QualityMonitorEnabled:   false,
		SaveLocalDiagnosticLogs: false,
		WallpaperRestore:        true,
		GrayscaleFontSmoothing:  true,
		AlwaysElevateWindows:    false,
		Proxy: ProxySettings{
			Mode:              ProxyModeNone,
			Type:              "http",
			VerifyCertificate: "1",
		},
	}
}

type singleField[T any] struct {
	Value T
}

// LoadAppSettings loads all sections from Store, falling back to safe defaults for missing sections.
func LoadAppSettings(store *Store) (AppSettings, error) {
	cfg := DefaultAppSettings()

	var lang struct {
		Code string `json:"code"`
	}
	if ok, err := store.ReadSection("language", &lang); err == nil && ok {
		cfg.Language = strings.TrimSpace(lang.Code)
	}

	var theme struct {
		Mode string `json:"mode"`
	}
	if ok, err := store.ReadSection("theme", &theme); err == nil && ok {
		switch ThemeMode(strings.ToLower(strings.TrimSpace(theme.Mode))) {
		case ThemeDark, ThemeLight, ThemeSystem:
			cfg.Theme = ThemeMode(strings.ToLower(strings.TrimSpace(theme.Mode)))
		}
	}

	var portSec struct {
		Port string `json:"port"`
	}
	if ok, err := store.ReadSection("listeningPort", &portSec); err == nil && ok {
		if p, err := strconv.ParseUint(strings.TrimSpace(portSec.Port), 10, 16); err == nil && p > 0 {
			cfg.ListeningPort = uint16(p)
		}
	}

	var disp struct {
		Selection string `json:"selection"`
	}
	if ok, err := store.ReadSection("display", &disp); err == nil && ok && strings.TrimSpace(disp.Selection) != "" {
		cfg.DisplaySelection = strings.TrimSpace(disp.Selection)
	}

	var qm struct {
		Enabled string `json:"enabled"`
	}
	if ok, err := store.ReadSection("qualityMonitor", &qm); err == nil && ok {
		cfg.QualityMonitorEnabled = parseBoolString(qm.Enabled, false)
	}

	var diag struct {
		SaveLocal string `json:"saveLocal"`
	}
	if ok, err := store.ReadSection("diagnosticLogs", &diag); err == nil && ok {
		cfg.SaveLocalDiagnosticLogs = parseBoolString(diag.SaveLocal, false)
	}

	var wp struct {
		RestoreEnabled string `json:"restoreEnabled"`
	}
	if ok, err := store.ReadSection("wallpaperRecovery", &wp); err == nil && ok {
		cfg.WallpaperRestore = parseBoolString(wp.RestoreEnabled, true)
	}

	var ss struct {
		Grayscale string `json:"grayscaleFontSmoothing"`
	}
	if ok, err := store.ReadSection("screenSharing", &ss); err == nil && ok {
		cfg.GrayscaleFontSmoothing = parseBoolString(ss.Grayscale, true)
	}

	var adm struct {
		AlwaysElevate string `json:"alwaysElevate"`
	}
	if ok, err := store.ReadSection("administrator", &adm); err == nil && ok {
		cfg.AlwaysElevateWindows = parseBoolString(adm.AlwaysElevate, false)
	}

	var recents []string
	if ok, err := store.ReadSection("recentTargets", &recents); err == nil && ok {
		cfg.RecentTargets = sanitizeRecentTargets(recents)
	}

	var relays []string
	if ok, err := store.ReadSection("nostrRelays", &relays); err == nil && ok {
		if valid, err := ValidateCustomNostrRelays(relays); err == nil {
			cfg.CustomNostrRelays = valid
		}
	}

	var mqttRelays []string
	if ok, err := store.ReadSection("mqttRelays", &mqttRelays); err == nil && ok {
		if valid, err := ValidateCustomMQTTRelays(mqttRelays); err == nil {
			cfg.CustomMQTTRelays = valid
		}
	}

	var proxySec ProxySettings
	if ok, err := store.ReadSection("proxy", &proxySec); err != nil {
		return cfg, err
	} else if ok {
		switch {
		case proxySec.Mode == "direct":
			proxySec.Mode = ProxyModeNone
		case proxySec.Mode == ProxyModeSystem && proxySec.PACURL != "":
			proxySec.Mode = ProxyModePAC
		}
		cfg.Proxy = proxySec
	}

	return cfg, nil
}

// SaveQualityMonitorEnabled updates only the session monitor preference.
func SaveQualityMonitorEnabled(store *Store, enabled bool) error {
	return store.WriteSection("qualityMonitor", map[string]string{"enabled": formatBoolString(enabled)}, false)
}

// SaveRecentTargets updates the connection history without rewriting other settings.
func SaveRecentTargets(store *Store, targets []string) error {
	return store.WriteSection("recentTargets", sanitizeRecentTargets(targets), false)
}

// SaveAppSettings writes the user-configurable sections while preserving unrelated sections.
func SaveAppSettings(store *Store, cfg AppSettings) error {
	return saveSettingsSections(store, nil, cfg)
}

func SaveChangedAppSettings(store *Store, previous, updated AppSettings) error {
	return saveSettingsSections(store, &previous, updated)
}

func saveSettingsSections(store *Store, previous *AppSettings, cfg AppSettings) error {
	relays, err := ValidateCustomNostrRelays(cfg.CustomNostrRelays)
	if err != nil {
		return err
	}
	cfg.CustomNostrRelays = relays
	mqttRelays, err := ValidateCustomMQTTRelays(cfg.CustomMQTTRelays)
	if err != nil {
		return err
	}
	cfg.CustomMQTTRelays = mqttRelays
	sections := func(c AppSettings) map[string]any {
		return map[string]any{
			"language":          map[string]string{"code": c.Language},
			"theme":             map[string]string{"mode": string(c.Theme)},
			"listeningPort":     map[string]string{"port": strconv.Itoa(int(c.ListeningPort))},
			"display":           map[string]string{"selection": c.DisplaySelection},
			"qualityMonitor":    map[string]string{"enabled": formatBoolString(c.QualityMonitorEnabled)},
			"diagnosticLogs":    map[string]string{"saveLocal": formatBoolString(c.SaveLocalDiagnosticLogs)},
			"wallpaperRecovery": map[string]string{"restoreEnabled": formatBoolString(c.WallpaperRestore)},
			"screenSharing":     map[string]string{"grayscaleFontSmoothing": formatBoolString(c.GrayscaleFontSmoothing)},
			"administrator":     map[string]string{"alwaysElevate": formatBoolString(c.AlwaysElevateWindows)},
			"internetTransport": map[string]string{"provider": "tailcat"},
			"recentTargets":     sanitizeRecentTargets(c.RecentTargets),
			"nostrRelays":       c.CustomNostrRelays,
			"mqttRelays":        c.CustomMQTTRelays,
		}
	}
	var before map[string]any
	if previous != nil {
		before = sections(*previous)
	}
	return store.Update(func(doc map[string]json.RawMessage) error {
		for key, value := range sections(cfg) {
			if previous != nil && reflect.DeepEqual(before[key], value) {
				continue
			}
			encoded, err := json.Marshal(value)
			if err != nil {
				return err
			}
			doc[key] = encoded
		}
		if previous == nil || !reflect.DeepEqual(previous.Proxy, cfg.Proxy) {
			return writeProxySettings(doc, cfg.Proxy)
		}
		return nil
	})
}

// RecordRecentTarget prepends target to the MRU list (capped at 12 unique entries).
func RecordRecentTarget(existing []string, target string) []string {
	trimmed := strings.TrimSpace(target)
	if trimmed == "" {
		return existing
	}
	out := make([]string, 0, min(len(existing)+1, MaxRecentTargets))
	out = append(out, trimmed)
	for _, item := range existing {
		item = strings.TrimSpace(item)
		if item == "" || strings.EqualFold(item, trimmed) {
			continue
		}
		out = append(out, item)
		if len(out) >= MaxRecentTargets {
			break
		}
	}
	return out
}

// ValidateCustomNostrRelays normalizes up to five WS or WSS relay URLs.
func ValidateCustomNostrRelays(relays []string) ([]string, error) {
	return validateCustomWSRelays(relays, MaxCustomNostrRelays)
}

// ValidateCustomMQTTRelays normalizes up to five WS or WSS MQTT relay URLs.
func ValidateCustomMQTTRelays(relays []string) ([]string, error) {
	return validateCustomWSRelays(relays, MaxCustomMQTTRelays)
}

// ResolveMQTTBrokers converts validated custom MQTT relay URLs into MQTTBroker entries,
// falling back to DefaultMQTTBrokers when custom is empty and attaching built-in public
// credentials if a custom entry explicitly references a known default public broker.
func ResolveMQTTBrokers(custom []string) ([]MQTTBroker, error) {
	urls, err := ValidateCustomMQTTRelays(custom)
	if err != nil {
		return nil, err
	}
	if len(urls) == 0 {
		out := make([]MQTTBroker, len(DefaultMQTTBrokers))
		copy(out, DefaultMQTTBrokers)
		return out, nil
	}
	defaultsByURL := make(map[string]MQTTBroker, len(DefaultMQTTBrokers))
	for _, b := range DefaultMQTTBrokers {
		defaultsByURL[strings.ToLower(b.URL)] = b
	}
	out := make([]MQTTBroker, 0, len(urls))
	for _, u := range urls {
		if def, ok := defaultsByURL[strings.ToLower(u)]; ok {
			out = append(out, def)
		} else {
			out = append(out, MQTTBroker{URL: u})
		}
	}
	return out, nil
}

func validateCustomWSRelays(relays []string, maxCount int) ([]string, error) {
	out := []string{}
	seen := make(map[string]struct{})
	for _, raw := range relays {
		for _, line := range strings.Split(raw, "\n") {
			s := strings.TrimSpace(line)
			if s == "" {
				continue
			}
			if len(out) >= maxCount {
				return nil, errors.New("enter no more than five relays")
			}
			if len(s) > 2048 || strings.IndexFunc(s, func(r rune) bool { return r <= 32 || r >= 127 || r == '#' || r == 92 }) >= 0 {
				return nil, errors.New("invalid relay URL")
			}
			if !strings.Contains(s, "://") {
				s = "wss://" + s
			}
			u, err := url.Parse(s)
			if err != nil {
				return nil, errors.New("invalid relay URL")
			}
			scheme := strings.ToLower(u.Scheme)
			if scheme != "wss" && scheme != "ws" {
				return nil, errors.New("relay URLs must use wss:// or ws://")
			}
			if u.User != nil || u.Hostname() == "" || strings.HasSuffix(u.Host, ":") {
				return nil, errors.New("invalid relay host")
			}
			host := strings.ToLower(u.Hostname())
			if strings.HasPrefix(u.Host, "[") {
				if net.ParseIP(host) == nil || !strings.Contains(host, ":") {
					return nil, errors.New("invalid IPv6 relay host")
				}
			} else {
				if len(host) > 253 {
					return nil, errors.New("invalid relay host")
				}
				for _, label := range strings.Split(host, ".") {
					if len(label) == 0 || strings.HasPrefix(label, "-") || strings.HasSuffix(label, "-") || strings.IndexFunc(label, func(r rune) bool { return !(r >= 'a' && r <= 'z' || r >= '0' && r <= '9' || r == '-') }) >= 0 {
						return nil, errors.New("invalid relay host")
					}
				}
			}
			port := u.Port()
			if port != "" {
				n, err := strconv.Atoi(port)
				if err != nil || n < 1 || n > 65535 {
					return nil, errors.New("invalid relay port")
				}
				if (scheme == "wss" && n == 443) || (scheme == "ws" && n == 80) {
					port = ""
				}
			}
			authority := host
			if strings.Contains(host, ":") {
				authority = "[" + host + "]"
			}
			if port != "" {
				authority += ":" + port
			}
			path := u.EscapedPath()
			if path == "/" {
				path = ""
			}
			norm := scheme + "://" + authority + path
			if u.RawQuery != "" {
				norm += "?" + u.RawQuery
			}
			if _, dup := seen[norm]; dup {
				return nil, errors.New("duplicate relay URL")
			}
			seen[norm] = struct{}{}
			out = append(out, norm)
		}
	}
	return out, nil
}

// EffectiveNostrRelays merges custom relays ahead of DefaultNostrRelays without duplicates.
func EffectiveNostrRelays(custom []string) []string {
	seen := make(map[string]struct{}, len(custom)+len(DefaultNostrRelays))
	var out []string
	for _, list := range [][]string{custom, DefaultNostrRelays} {
		for _, r := range list {
			c := strings.TrimRight(strings.TrimSpace(r), "/")
			if c == "" {
				continue
			}
			k := strings.ToLower(c)
			if _, ok := seen[k]; !ok {
				seen[k] = struct{}{}
				out = append(out, c)
			}
		}
	}
	return out
}

func sanitizeRecentTargets(in []string) []string {
	out := make([]string, 0, min(len(in), MaxRecentTargets))
	seen := make(map[string]struct{}, len(in))
	for _, s := range in {
		s = strings.TrimSpace(s)
		if s == "" || len(s) > 128 || strings.ContainsAny(s, "\r\n\x00") {
			continue
		}
		k := strings.ToLower(s)
		if _, dup := seen[k]; dup {
			continue
		}
		seen[k] = struct{}{}
		out = append(out, s)
		if len(out) >= MaxRecentTargets {
			break
		}
	}
	return out
}

func parseBoolString(v string, fallback bool) bool {
	switch strings.ToLower(strings.TrimSpace(v)) {
	case "1", "true", "yes", "enabled":
		return true
	case "0", "false", "no", "disabled":
		return false
	default:
		return fallback
	}
}

func formatBoolString(b bool) string {
	if b {
		return "1"
	}
	return "0"
}
