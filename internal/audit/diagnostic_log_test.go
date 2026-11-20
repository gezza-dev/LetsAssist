package audit

import (
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"testing"
)

func TestLocalDiagnosticLogsUsePascalNamesAndFormat(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "Logs")
	logger := NewDiagnosticLogger(dir, false)
	incoming := logger.BeginSession()
	outgoing := logger.BeginSession()
	if err := logger.Log(DiagnosticInfo, "application", "before opt-in"); err != nil {
		t.Fatal(err)
	}
	if err := incoming.Log(DiagnosticInfo, "receiver", "before opt-in"); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(dir); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("logging while disabled created the directory: %v", err)
	}

	logger.SetEnabled(true)
	if err := logger.Log(DiagnosticInfo, "application", "Application started"); err != nil {
		t.Fatal(err)
	}
	if err := incoming.Log(DiagnosticWarning, "receiver", "Accessibilité\r\nSecond line"); err != nil {
		t.Fatal(err)
	}
	if err := outgoing.Log(DiagnosticError, "assistant", "Connection failed"); err != nil {
		t.Fatal(err)
	}
	incoming.Close()
	if err := incoming.Log(DiagnosticInfo, "receiver", "after session close"); err != nil {
		t.Fatal(err)
	}
	logger.SetEnabled(false)
	if err := outgoing.Log(DiagnosticInfo, "assistant", "after opt-out"); err != nil {
		t.Fatal(err)
	}
	logger.SetEnabled(true)
	if err := logger.Log(DiagnosticInfo, "application", "Application stopped"); err != nil {
		t.Fatal(err)
	}

	name := regexp.MustCompile(`^LetsAssist-(application|session)-[0-9]{8}-[0-9]{6}-[0-9A-F]{32}\.log$`)
	line := regexp.MustCompile(`^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3} \[(INFO|WARN|ERROR)\] `)
	ending := "\n"
	if runtime.GOOS == "windows" {
		ending = "\r\n"
	}
	for _, file := range []struct {
		path     string
		messages []string
	}{
		{logger.application.path, []string{"[INFO] [application] Application started", "[INFO] [application] Application stopped"}},
		{incoming.file.path, []string{"[WARN] [receiver] Accessibilité", "[WARN] [receiver] Second line"}},
		{outgoing.file.path, []string{"[ERROR] [assistant] Connection failed"}},
	} {
		if filepath.Dir(file.path) != dir || !name.MatchString(filepath.Base(file.path)) {
			t.Fatalf("invalid Pascal log filename: %q", file.path)
		}
		data, err := os.ReadFile(file.path)
		if err != nil {
			t.Fatal(err)
		}
		content, hasEnding := strings.CutSuffix(string(data), ending)
		lines := strings.Split(content, ending)
		if !hasEnding || len(lines) != len(file.messages) {
			t.Fatalf("unexpected lines in %q: %q", file.path, data)
		}
		for i, want := range file.messages {
			if !line.MatchString(lines[i]) || !strings.HasSuffix(lines[i], want) {
				t.Errorf("line %d = %q, want Pascal format and %q", i, lines[i], want)
			}
		}
	}
	if files, err := os.ReadDir(dir); err != nil || len(files) != 3 {
		t.Fatalf("expected one application and two session logs: %v (%v)", files, err)
	}
}
