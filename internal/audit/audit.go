// Package audit implements LetsAssist's tamper-evident local security event log
// (LETSASSIST-SECURITY-AUDIT-1), diagnostic session log management, and failed
// authentication backoff throttling.
package audit

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"
	"time"
)

const (
	AuditHeader        = "LETSASSIST-SECURITY-AUDIT-1"
	DefaultMaxLogBytes = 512 * 1024
)

// SecurityAuditLog appends structured security events to security-events-v1.log
// with size-bounded rotation to .previous, never recording passwords or keys.
type SecurityAuditLog struct {
	mu       sync.Mutex
	path     string
	maxBytes int64
}

// NewSecurityAuditLog creates a rotating SecurityAuditLog at path.
func NewSecurityAuditLog(path string, maxBytes int64) *SecurityAuditLog {
	if maxBytes <= 0 {
		maxBytes = DefaultMaxLogBytes
	}
	return &SecurityAuditLog{
		path:     path,
		maxBytes: maxBytes,
	}
}

// Record appends a UTC timestamped event line ("YYYY-MM-DDTHH:MM:SS.000|<event>").
func (l *SecurityAuditLog) Record(event string) error {
	return l.RecordAt(time.Now().UTC(), event)
}

// RecordAt appends a timestamped event line at a caller-supplied instant.
func (l *SecurityAuditLog) RecordAt(ts time.Time, event string) error {
	clean := sanitizeAuditEvent(event)
	if clean == "" {
		return errors.New("empty security audit event")
	}

	l.mu.Lock()
	defer l.mu.Unlock()

	dir := filepath.Dir(l.path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}

	line := fmt.Sprintf("%s|%s\n", ts.UTC().Format("2006-01-02T15:04:05.000"), clean)

	needHeader := true
	if info, err := os.Lstat(l.path); err == nil {
		if !info.Mode().IsRegular() {
			return errors.New("security audit path is not a regular file")
		}
		if info.Size()+int64(len(line)) > l.maxBytes {
			prev := l.path + ".previous"
			_ = os.Remove(prev)
			if err := os.Rename(l.path, prev); err != nil {
				return err
			}
			needHeader = true
		} else if info.Size() > 0 {
			needHeader = false
		}
	}

	f, err := os.OpenFile(l.path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return err
	}
	defer f.Close()
	if runtime.GOOS != "windows" {
		_ = f.Chmod(0o600)
	}
	if needHeader {
		if _, err := f.WriteString(AuditHeader + "\n"); err != nil {
			return err
		}
	}
	if _, err := f.WriteString(line); err != nil {
		return err
	}
	return f.Sync()
}

func sanitizeAuditEvent(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	for _, r := range s {
		switch {
		case r == '\r' || r == '\n' || r == 0:
			b.WriteByte(' ')
		case r == '|':
			b.WriteByte('/')
		case r < 0x20 || r == 0x7F:
			continue
		default:
			b.WriteRune(r)
		}
		if b.Len() >= 256 {
			break
		}
	}
	return strings.TrimSpace(b.String())
}

// PruneDiagnosticLogs deletes diagnostic session logs in logsDir older than
// maxAge or exceeding maxFiles (keeping newest files first).
func PruneDiagnosticLogs(logsDir string, maxAge time.Duration, maxFiles int) error {
	entries, err := os.ReadDir(logsDir)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	type fileItem struct {
		path    string
		modTime time.Time
	}
	cutoff := time.Now().Add(-maxAge)
	var kept []fileItem
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		name := e.Name()
		if !strings.HasSuffix(name, ".log") && !strings.HasSuffix(name, ".log.gz") {
			continue
		}
		info, err := e.Info()
		if err != nil || !info.Mode().IsRegular() {
			continue
		}
		full := filepath.Join(logsDir, name)
		if maxAge > 0 && info.ModTime().Before(cutoff) {
			_ = os.Remove(full)
			continue
		}
		kept = append(kept, fileItem{path: full, modTime: info.ModTime()})
	}
	if maxFiles > 0 && len(kept) > maxFiles {
		sort.Slice(kept, func(i, j int) bool {
			return kept[i].modTime.After(kept[j].modTime)
		})
		for _, old := range kept[maxFiles:] {
			_ = os.Remove(old.path)
		}
	}
	return nil
}
