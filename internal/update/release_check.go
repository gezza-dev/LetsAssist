package update

import (
	"context"
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/version"
	"github.com/LetsAssistProject/letsassist/pkg/httpws"
)

const (
	// LatestReleasePage is opened in the browser when the user clicks the update banner.
	LatestReleasePage = "https://github.com/LetsAssistProject/LetsAssist/releases/latest"
	latestReleaseAPI  = "https://api.github.com/repos/LetsAssistProject/LetsAssist/releases/latest"
	requestTimeout    = 2500 * time.Millisecond
	maxResponseBytes  = 262144
)

type githubRelease struct {
	TagName    string `json:"tag_name"`
	Draft      *bool  `json:"draft"`
	Prerelease *bool  `json:"prerelease"`
}

// NewerStableRelease parses a GitHub latest-release JSON response and returns the
// normalized semantic version (X.Y.Z) when it represents a newer stable release than
// currentVersion. Malformed, draft, prerelease, equal, or older versions return "".
func NewerStableRelease(response []byte, currentVersion string) string {
	var rel githubRelease
	if err := json.Unmarshal(response, &rel); err != nil {
		return ""
	}
	if rel.Draft == nil || *rel.Draft || rel.Prerelease == nil || *rel.Prerelease {
		return ""
	}
	tag := strings.TrimSpace(rel.TagName)
	if len(tag) > 0 && (tag[0] == 'v' || tag[0] == 'V') {
		tag = tag[1:]
	}
	if len(tag) < 5 || len(tag) > 32 {
		return ""
	}
	remoteVer, ok := parseThreePartVersion(tag)
	if !ok {
		return ""
	}
	curVer, ok := parseThreePartVersion(strings.TrimPrefix(strings.TrimPrefix(strings.TrimSpace(currentVersion), "v"), "V"))
	if !ok {
		return ""
	}
	for i := 0; i < 3; i++ {
		if remoteVer[i] != curVer[i] {
			if remoteVer[i] > curVer[i] {
				return tag
			}
			return ""
		}
	}
	return ""
}

func parseThreePartVersion(s string) ([3]int, bool) {
	var out [3]int
	parts := strings.Split(s, ".")
	if len(parts) != 3 {
		return out, false
	}
	for i, part := range parts {
		if len(part) == 0 {
			return out, false
		}
		for j := 0; j < len(part); j++ {
			if part[j] < '0' || part[j] > '9' {
				return out, false
			}
		}
		n, err := strconv.Atoi(part)
		if err != nil || n < 0 {
			return out, false
		}
		out[i] = n
	}
	return out, true
}

// CheckLatestRelease queries GitHub Releases through LetsAssist's proxy-aware HTTP client
// with a bounded 2.5s timeout and 256 KiB payload limit, matching GuiReleaseUpdate.pas.
// Any network, proxy, rate-limit, or parse error returns "".
func CheckLatestRelease(ctx context.Context) string {
	return checkLatestReleaseFromURL(ctx, latestReleaseAPI, version.Version)
}

func checkLatestReleaseFromURL(ctx context.Context, apiURL, currentVersion string) string {
	client := httpws.NewClient(httpws.Config{
		DefaultTimeout: requestTimeout,
	})
	resp, err := client.Do(ctx, httpws.Request{
		Method: http.MethodGet,
		URL:    apiURL,
		Headers: map[string]string{
			"Accept":     "application/vnd.github+json",
			"User-Agent": "LetsAssist/" + currentVersion,
		},
		Timeout:     requestTimeout,
		MaxResponse: maxResponseBytes,
	})
	if err != nil || resp == nil {
		return ""
	}
	defer resp.Clear()
	if resp.StatusCode != http.StatusOK {
		return ""
	}
	return NewerStableRelease(resp.Body, currentVersion)
}
