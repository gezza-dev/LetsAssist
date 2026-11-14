package proxy

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

// Separate process: PAC JavaScript cannot block the Go runtime or inherit
// application credentials. Its only native JS helpers are DNS and local IP.
var linuxPACHelper = func() string {
	executable, err := os.Executable()
	if err == nil {
		candidate := filepath.Join(filepath.Dir(executable), "letsassist-pac.py")
		if _, statErr := os.Stat(candidate); statErr == nil {
			return candidate
		}
	}
	const systemPath = "/usr/lib/letsassist/letsassist-pac.py"
	if _, statErr := os.Stat(systemPath); statErr == nil {
		return systemPath
	}
	return ""
}

type pacOutput struct {
	Route string `json:"route"`
}

func resolveCustomLinuxPAC(parent context.Context, source, target string) (string, error) {
	ctx, cancel := context.WithTimeout(parent, 5*time.Second)
	defer cancel()
	target = normalizeTargetURLForPAC(target)
	destination, err := url.Parse(target)
	if err != nil || destination.Hostname() == "" || destination.User != nil || destination.Fragment != "" || (destination.Scheme != "http" && destination.Scheme != "https") {
		return "", fmt.Errorf("invalid PAC destination")
	}
	origin, err := url.Parse(source)
	if err != nil || origin.Hostname() == "" || origin.User != nil || origin.Fragment != "" || (origin.Scheme != "http" && origin.Scheme != "https") {
		return "", fmt.Errorf("invalid PAC address")
	}
	transport := &http.Transport{Proxy: nil}
	defer transport.CloseIdleConnections()
	client := &http.Client{Transport: transport, CheckRedirect: func(req *http.Request, via []*http.Request) error { return fmt.Errorf("PAC redirects are not allowed") }}
	request, err := http.NewRequestWithContext(ctx, "GET", source, nil)
	if err != nil {
		return "", fmt.Errorf("PAC fetch failed")
	}
	response, err := client.Do(request)
	if err != nil {
		return "", fmt.Errorf("PAC fetch failed")
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return "", fmt.Errorf("PAC fetch failed")
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, 1024*1024+1))
	if err != nil || len(data) == 0 || len(data) > 1024*1024 {
		return "", fmt.Errorf("invalid PAC script size")
	}
	payload, err := json.Marshal(map[string]string{"script": string(data), "target": target, "host": destination.Hostname()})
	if err != nil {
		return "", fmt.Errorf("invalid PAC script")
	}
	helper := linuxPACHelper()
	if helper == "" {
		return "", fmt.Errorf("PAC evaluator unavailable")
	}
	cmd := exec.CommandContext(ctx, "/usr/bin/python3", "-I", helper)
	cmd.Env = []string{"PATH=/usr/bin:/bin", "LANG=C.UTF-8"}
	cmd.Stdin = bytes.NewReader(payload)
	var output boundedPACOutput
	cmd.Stdout = &output
	cmd.Stderr = io.Discard
	if err = cmd.Run(); err != nil {
		return "", fmt.Errorf("PAC evaluation failed")
	}
	var result pacOutput
	if json.Unmarshal(output.Bytes(), &result) != nil {
		return "", fmt.Errorf("invalid PAC evaluator response")
	}
	return parseLinuxPACRoute(result.Route)
}

type boundedPACOutput struct{ bytes.Buffer }

func (b *boundedPACOutput) Write(p []byte) (int, error) {
	if b.Len()+len(p) > 8192 {
		return 0, fmt.Errorf("PAC output too large")
	}
	return b.Buffer.Write(p)
}

func parseLinuxPACRoute(route string) (string, error) {
	entries := strings.Split(strings.TrimSpace(strings.TrimSuffix(strings.TrimSpace(route), ";")), ";")
	if len(entries) != 1 {
		return "", fmt.Errorf("PAC must select exactly one route")
	}
	parts := strings.Fields(entries[0])
	if len(parts) == 1 && strings.EqualFold(parts[0], "DIRECT") {
		return "", nil
	}
	if len(parts) != 2 {
		return "", fmt.Errorf("invalid PAC route")
	}
	scheme := ""
	switch strings.ToUpper(parts[0]) {
	case "PROXY", "HTTP":
		scheme = "http"
	case "HTTPS":
		scheme = "https"
	case "SOCKS", "SOCKS5":
		scheme = "socks5"
	default:
		return "", fmt.Errorf("unsupported PAC proxy type")
	}
	value := scheme + "://" + parts[1]
	p, err := Parse(value)
	if err != nil || p == nil || p.User != nil || p.Path != "" || p.RawQuery != "" || p.Fragment != "" {
		return "", fmt.Errorf("invalid PAC proxy address")
	}
	return value, nil
}
