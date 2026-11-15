package config

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
)

// Pascal stores one object keyed by proxy type. Keep the profile payloads opaque
// so credentials and fields introduced by either app survive a settings save.
type manualProxyProfiles map[string]json.RawMessage

func (p *manualProxyProfiles) UnmarshalJSON(data []byte) error {
	data = bytes.TrimSpace(data)
	if len(data) != 0 && data[0] == '"' {
		var legacy string
		if err := json.Unmarshal(data, &legacy); err != nil {
			return err
		}
		data = bytes.TrimSpace([]byte(legacy))
	}
	if len(data) == 0 || bytes.Equal(data, []byte("null")) {
		*p = nil
		return nil
	}
	var profiles map[string]json.RawMessage
	if err := json.Unmarshal(data, &profiles); err != nil {
		return errors.New("invalid manual proxy profiles: expected a JSON object")
	}
	*p = profiles
	return nil
}

func (p manualProxyProfiles) MarshalJSON() ([]byte, error) {
	if p == nil {
		return []byte("{}"), nil
	}
	return json.Marshal(map[string]json.RawMessage(p))
}

func saveProxySettings(store *Store, cfg ProxySettings) error {
	return store.Update(func(doc map[string]json.RawMessage) error {
		// Go edits the active proxy fields. Keep the profiles last saved by
		// Lazarus, even if it updated them after Go loaded its settings.
		var fields map[string]json.RawMessage
		if existing := doc["proxy"]; len(existing) != 0 {
			if err := json.Unmarshal(existing, &fields); err != nil {
				return fmt.Errorf("decode proxy settings: %w", err)
			}
		}
		if saved, ok := fields["manualProfiles"]; ok {
			if err := json.Unmarshal(saved, &cfg.ManualProfiles); err != nil {
				return err
			}
		}
		switch cfg.Mode {
		case "", ProxyModeNone:
			cfg.Mode = "direct"
		case ProxyModePAC:
			// Pascal treats an explicit PAC URL as system mode. Go can
			// restore its explicit URL from the additional pacUrl field.
			cfg.Mode = ProxyModeSystem
			if cfg.PACURL == "" {
				cfg.PACURL = "auto"
			}
		}
		encoded, err := json.Marshal(cfg)
		if err != nil {
			return err
		}
		doc["proxy"] = encoded
		return nil
	})
}
