package i18n

import (
	"strings"
	"testing"

	"golang.org/x/sys/windows"
)

func TestSystemUsesWindowsDisplayLanguage(t *testing.T) {
	preferred, err := windows.GetUserPreferredUILanguages(windows.MUI_LANGUAGE_NAME)
	if err != nil {
		t.Fatal(err)
	}
	var want string
	for _, tag := range preferred {
		base, _, _ := strings.Cut(tag, "-")
		for _, option := range SupportedLanguages {
			if strings.EqualFold(base, option.Code) {
				want = option.Code
				break
			}
		}
		if want != "" {
			break
		}
	}
	if want == "" {
		t.Skipf("no supported Windows display language in %v", preferred)
	}

	conflictingLocale := "en-US"
	if want == "en" {
		conflictingLocale = "it-IT"
	}
	t.Setenv("LC_ALL", conflictingLocale)
	loc := mustNewEmbeddedLocalizer()
	loc.SetLanguage(conflictingLocale)
	loc.SetLanguage("system")
	if got := loc.EffectiveLanguage(); got != want {
		t.Fatalf("System language = %q, want %q from Windows preferences %v", got, want, preferred)
	}
}
