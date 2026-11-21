package update

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestNewerStableRelease(t *testing.T) {
	cases := []struct {
		name    string
		body    string
		current string
		want    string
	}{
		{"newer patch", `{"tag_name":"v1.0.1","draft":false,"prerelease":false}`, "1.0.0", "1.0.1"},
		{"newer minor", `{"tag_name":"V1.2.0","draft":false,"prerelease":false}`, "1.0.9", "1.2.0"},
		{"newer major", `{"tag_name":"2.0.0","draft":false,"prerelease":false}`, "1.9.9", "2.0.0"},
		{"same version", `{"tag_name":"v1.0.0","draft":false,"prerelease":false}`, "1.0.0", ""},
		{"older version", `{"tag_name":"v0.9.9","draft":false,"prerelease":false}`, "1.0.0", ""},
		{"draft ignored", `{"tag_name":"v1.1.0","draft":true,"prerelease":false}`, "1.0.0", ""},
		{"prerelease ignored", `{"tag_name":"v1.1.0","draft":false,"prerelease":true}`, "1.0.0", ""},
		{"missing flags ignored", `{"tag_name":"v1.1.0"}`, "1.0.0", ""},
		{"suffix ignored", `{"tag_name":"v1.1.0-rc1","draft":false,"prerelease":false}`, "1.0.0", ""},
		{"invalid json", `{not-json`, "1.0.0", ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := NewerStableRelease([]byte(tc.body), tc.current); got != tc.want {
				t.Fatalf("NewerStableRelease(%s, %s) = %q; want %q", tc.body, tc.current, got, tc.want)
			}
		})
	}
}

func TestCheckLatestReleaseFromLoopbackServer(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Accept") != "application/vnd.github+json" {
			t.Errorf("unexpected Accept header: %q", r.Header.Get("Accept"))
		}
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"tag_name":"v1.2.3","draft":false,"prerelease":false}`))
	}))
	defer srv.Close()

	if got := checkLatestReleaseFromURL(context.Background(), srv.URL, "1.0.0"); got != "1.2.3" {
		t.Fatalf("checkLatestReleaseFromURL = %q; want %q", got, "1.2.3")
	}
}
