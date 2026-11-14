package config

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sync"
)

const (
	SettingsFileName = "settings.json"
	MaxSettingsBytes = 1024 * 1024
	SchemaVersion    = 1
)

// Store provides thread-safe and cross-process-locked access to settings.json,
// preserving unknown top-level JSON sections (such as native macOS Secure Enclave
// vault entries) across read-modify-write transactions.
type Store struct {
	mu  sync.Mutex
	dir string
}

// NewStore creates a Store rooted at dir (e.g. DataDir()).
func NewStore(dir string) (*Store, error) {
	if dir == "" {
		var err error
		dir, err = DataDir()
		if err != nil {
			return nil, err
		}
	}
	return &Store{dir: dir}, nil
}

func (s *Store) Dir() string { return s.dir }

func (s *Store) SettingsPath() string {
	return filepath.Join(s.dir, SettingsFileName)
}

// ReadSection unmarshals a single named section from settings.json into dst.
// Returns (false, nil) if settings.json or the section does not exist yet.
func (s *Store) ReadSection(section string, dst any) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	lock, err := acquireStoreLock(s.dir)
	if err != nil {
		return false, err
	}
	defer lock.release()

	doc, err := s.loadDocumentLocked()
	if err != nil {
		return false, err
	}
	raw, ok := doc[section]
	if !ok || len(raw) == 0 || bytes.Equal(bytes.TrimSpace(raw), []byte("null")) {
		return false, nil
	}
	if err := json.Unmarshal(raw, dst); err != nil {
		return false, fmt.Errorf("decode settings section %q: %w", section, err)
	}
	return true, nil
}

// WriteSection marshals val into the named section of settings.json and atomically
// commits the updated document while preserving all other top-level sections.
// If createOnly is true and the section already exists, ErrSectionExists is returned.
var ErrSectionExists = errors.New("settings section already exists")

func (s *Store) WriteSection(section string, val any, createOnly bool) error {
	s.mu.Lock()
	defer s.mu.Unlock()

	lock, err := acquireStoreLock(s.dir)
	if err != nil {
		return err
	}
	defer lock.release()

	doc, err := s.loadDocumentLocked()
	if err != nil {
		return err
	}
	if createOnly {
		if existing, ok := doc[section]; ok && len(existing) > 0 && !bytes.Equal(bytes.TrimSpace(existing), []byte("null")) {
			return ErrSectionExists
		}
	}
	encoded, err := json.Marshal(val)
	if err != nil {
		return fmt.Errorf("encode settings section %q: %w", section, err)
	}
	doc[section] = encoded
	return s.saveDocumentLocked(doc)
}

// Update atomically runs fn against the raw top-level JSON map under the store lock.
func (s *Store) Update(fn func(doc map[string]json.RawMessage) error) error {
	s.mu.Lock()
	defer s.mu.Unlock()

	lock, err := acquireStoreLock(s.dir)
	if err != nil {
		return err
	}
	defer lock.release()

	doc, err := s.loadDocumentLocked()
	if err != nil {
		return err
	}
	if err := fn(doc); err != nil {
		return err
	}
	return s.saveDocumentLocked(doc)
}

func (s *Store) loadDocumentLocked() (map[string]json.RawMessage, error) {
	path := s.SettingsPath()
	info, err := os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		doc := make(map[string]json.RawMessage)
		doc["schemaVersion"] = json.RawMessage("1")
		return doc, nil
	}
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() {
		return nil, errors.New("settings.json is not a regular file")
	}
	if info.Size() > MaxSettingsBytes {
		return nil, errors.New("settings.json exceeds 1 MiB limit")
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	if len(bytes.TrimSpace(data)) == 0 {
		doc := make(map[string]json.RawMessage)
		doc["schemaVersion"] = json.RawMessage("1")
		return doc, nil
	}
	var doc map[string]json.RawMessage
	if err := json.Unmarshal(data, &doc); err != nil || doc == nil {
		return nil, fmt.Errorf("invalid settings.json object: %w", err)
	}
	if _, ok := doc["schemaVersion"]; !ok {
		doc["schemaVersion"] = json.RawMessage("1")
	}
	return doc, nil
}

func (s *Store) saveDocumentLocked(doc map[string]json.RawMessage) error {
	if _, ok := doc["schemaVersion"]; !ok {
		doc["schemaVersion"] = json.RawMessage("1")
	}
	encoded, err := json.MarshalIndent(doc, "", "  ")
	if err != nil {
		return err
	}
	encoded = append(encoded, '\n')
	if len(encoded) > MaxSettingsBytes {
		return errors.New("settings.json output exceeds 1 MiB limit")
	}

	tmp, err := os.CreateTemp(s.dir, ".settings-*.tmp")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpName)
		}
	}()
	if runtime.GOOS != "windows" {
		if err := tmp.Chmod(0o600); err != nil {
			_ = tmp.Close()
			return err
		}
	}
	if _, err := tmp.Write(encoded); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmpName, s.SettingsPath()); err != nil {
		return err
	}
	cleanup = false
	return nil
}
