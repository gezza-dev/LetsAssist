package config

import (
	"fmt"
	"net/url"
	"strconv"
	"strings"

	"github.com/LetsAssistProject/letsassist/pkg/proxy"
)

const (
	DefaultListeningPort uint16 = 45820
	MaxRecentTargets            = 12
	MaxCustomNostrRelays        = 5
)

// DefaultNostrRelays lists the exact 5 built-in public WSS Nostr relays from PROJECT_NOSTR_RELAYS in Pascal 1.0.0.
var DefaultNostrRelays = []string{
	"wss://nos.lol",
	"wss://relay.primal.net",
	"wss://nostr.mom",
	"wss://nostr.oxtr.dev",
	"wss://relay.ditto.pub",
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
			Host:   fmt.Sprintf("%s:%d", host, portNum),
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
	Language               string
	Theme                  ThemeMode
	ListeningPort          uint16
	DisplaySelection       string
	QualityMonitorEnabled  bool
	DiagnosticLogSharing   bool
	WallpaperRestore       bool
	GrayscaleFontSmoothing bool
	AlwaysElevateWindows   bool
	RecentTargets          []string
	CustomNostrRelays      []string
	Proxy                  ProxySettings
}

// DefaultAppSettings returns LetsAssist's out-of-the-box settings matching Pascal 1.0.0.
func DefaultAppSettings() AppSettings {
	return AppSettings{
		Language:               "", // Auto-detect system locale
		Theme:                  ThemeDark,
		ListeningPort:          DefaultListeningPort,
		DisplaySelection:       "primary",
		QualityMonitorEnabled:  false,
		DiagnosticLogSharing:   false,
		WallpaperRestore:       true,
		GrayscaleFontSmoothing: true,
		AlwaysElevateWindows:   false,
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
		if p, err := strconv.ParseUint(strings.TrimSpace(portSec.Port), 10, 16); err == nil && p >= 1024 {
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
		Sharing string `json:"sharing"`
	}
	if ok, err := store.ReadSection("diagnosticLogs", &diag); err == nil && ok {
		cfg.DiagnosticLogSharing = parseBoolString(diag.Sharing, false)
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
	relays, err := ValidateCustomNostrRelays(cfg.CustomNostrRelays)
	if err != nil {
		return err
	}

	if err := store.WriteSection("language", map[string]string{"code": cfg.Language}, false); err != nil {
		return err
	}
	if err := store.WriteSection("theme", map[string]string{"mode": string(cfg.Theme)}, false); err != nil {
		return err
	}
	if err := store.WriteSection("listeningPort", map[string]string{"port": strconv.FormatUint(uint64(cfg.ListeningPort), 10)}, false); err != nil {
		return err
	}
	if err := store.WriteSection("display", map[string]string{"selection": cfg.DisplaySelection}, false); err != nil {
		return err
	}
	if err := SaveQualityMonitorEnabled(store, cfg.QualityMonitorEnabled); err != nil {
		return err
	}
	if err := store.WriteSection("diagnosticLogs", map[string]string{"sharing": formatBoolString(cfg.DiagnosticLogSharing)}, false); err != nil {
		return err
	}
	if err := store.WriteSection("wallpaperRecovery", map[string]string{"restoreEnabled": formatBoolString(cfg.WallpaperRestore)}, false); err != nil {
		return err
	}
	if err := store.WriteSection("screenSharing", map[string]string{"grayscaleFontSmoothing": formatBoolString(cfg.GrayscaleFontSmoothing)}, false); err != nil {
		return err
	}
	if err := store.WriteSection("administrator", map[string]string{"alwaysElevate": formatBoolString(cfg.AlwaysElevateWindows)}, false); err != nil {
		return err
	}
	if err := store.WriteSection("internetTransport", map[string]string{"provider": "tailcat"}, false); err != nil {
		return err
	}
	if err := SaveRecentTargets(store, cfg.RecentTargets); err != nil {
		return err
	}
	if err := store.WriteSection("nostrRelays", relays, false); err != nil {
		return err
	}
	return saveProxySettings(store, cfg.Proxy)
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

// ValidateCustomNostrRelays validates custom wss:// Nostr relay URLs (no credentials,
// no query/fragment, max 8 entries).
func ValidateCustomNostrRelays(relays []string) ([]string, error) {
	if len(relays) == 0 {
		return []string{}, nil
	}
	seen := make(map[string]struct{}, len(relays))
	out := make([]string, 0, len(relays))
	for _, raw := range relays {
		trimmed := strings.TrimSpace(raw)
		if trimmed == "" {
			continue
		}
		u, err := url.Parse(trimmed)
		if err != nil || !strings.EqualFold(u.Scheme, "wss") || u.Hostname() == "" ||
			u.User != nil || u.RawQuery != "" || u.Fragment != "" {
			return nil, fmt.Errorf("invalid Nostr relay URL %q (must be wss://host)", trimmed)
		}
		canonical := strings.TrimRight(u.String(), "/")
		if _, dup := seen[strings.ToLower(canonical)]; dup {
			continue
		}
		seen[strings.ToLower(canonical)] = struct{}{}
		out = append(out, canonical)
		if len(out) > MaxCustomNostrRelays {
			return nil, fmt.Errorf("at most %d custom Nostr relays are allowed", MaxCustomNostrRelays)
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
