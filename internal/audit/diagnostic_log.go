package audit

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

type DiagnosticLevel string

const (
	DiagnosticDebug   DiagnosticLevel = "DEBUG"
	DiagnosticInfo    DiagnosticLevel = "INFO"
	DiagnosticWarning DiagnosticLevel = "WARN"
	DiagnosticError   DiagnosticLevel = "ERROR"
)

type diagnosticFile struct {
	kind    string
	started time.Time
	path    string
}

// DiagnosticLogger writes local application and session logs in Pascal's format.
// The preference applies to each new entry, including during an active session.
type DiagnosticLogger struct {
	mu          sync.Mutex
	dir         string
	enabled     bool
	application diagnosticFile
}

type DiagnosticSession struct {
	logger *DiagnosticLogger
	file   diagnosticFile
	closed bool // protected by logger.mu
}

func NewDiagnosticLogger(dir string, enabled bool) *DiagnosticLogger {
	return &DiagnosticLogger{dir: dir, enabled: enabled, application: diagnosticFile{kind: "application", started: time.Now()}}
}

func (l *DiagnosticLogger) SetEnabled(enabled bool) (changed bool) {
	l.mu.Lock()
	defer l.mu.Unlock()
	changed = l.enabled != enabled
	l.enabled = enabled
	return changed
}

func (l *DiagnosticLogger) Log(level DiagnosticLevel, prefix, block string) error {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.writeLocked(&l.application, level, prefix, block)
}

func (l *DiagnosticLogger) BeginSession() *DiagnosticSession {
	return &DiagnosticSession{logger: l, file: diagnosticFile{kind: "session", started: time.Now()}}
}

func (s *DiagnosticSession) Log(level DiagnosticLevel, prefix, block string) error {
	s.logger.mu.Lock()
	defer s.logger.mu.Unlock()
	if s.closed {
		return nil
	}
	return s.logger.writeLocked(&s.file, level, prefix, block)
}

func (s *DiagnosticSession) Close() {
	s.logger.mu.Lock()
	s.closed = true
	s.logger.mu.Unlock()
}

func (l *DiagnosticLogger) writeLocked(dst *diagnosticFile, level DiagnosticLevel, prefix, block string) error {
	if !l.enabled || strings.TrimSpace(block) == "" {
		return nil
	}
	ending := "\n"
	if runtime.GOOS == "windows" {
		ending = "\r\n"
	}
	if prefix != "" {
		prefix = "[" + prefix + "] "
	}
	stamp := time.Now().Format("2006-01-02 15:04:05.000")
	var lines strings.Builder
	for line := range strings.SplitSeq(strings.ReplaceAll(block, "\r\n", "\n"), "\n") {
		if line = strings.TrimRight(line, "\r"); line != "" {
			fmt.Fprintf(&lines, "%s [%s] %s%s%s", stamp, level, prefix, line, ending)
		}
	}
	flags := os.O_WRONLY | os.O_APPEND
	path := dst.path
	if path == "" {
		if err := os.MkdirAll(l.dir, 0o700); err != nil {
			return err
		}
		var id [16]byte
		if _, err := rand.Read(id[:]); err != nil {
			return err
		}
		id[6] = id[6]&0x0f | 0x40 // UUIDv4, formatted like Pascal's GUID without braces or dashes.
		id[8] = id[8]&0x3f | 0x80
		name := "LetsAssist-" + dst.kind + "-" + dst.started.Format("20060102-150405") + "-" + strings.ToUpper(hex.EncodeToString(id[:])) + ".log"
		path = filepath.Join(l.dir, name)
		flags |= os.O_CREATE | os.O_EXCL
	}
	f, err := os.OpenFile(path, flags, 0o600)
	if err != nil {
		return err
	}
	dst.path = path
	_, err = f.WriteString(lines.String())
	return errors.Join(err, f.Close())
}
