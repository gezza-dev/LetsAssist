// Package config manages LetsAssist's application data paths, process-locked
// atomic settings.json store (preserving unknown sections such as native macOS
// Secure Enclave vault data), device identity persistence, and user preferences.
package config

import (
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

const AppDirName = "LetsAssist"

// DataDir returns the per-user LetsAssist application data directory:
//   - macOS: ~/Library/Application Support/LetsAssist
//   - Linux: $XDG_DATA_HOME/LetsAssist or ~/.local/share/LetsAssist
//   - Windows: %LOCALAPPDATA%\LetsAssist
func DataDir() (string, error) {
	switch runtime.GOOS {
	case "darwin":
		home, err := os.UserHomeDir()
		if err != nil || strings.TrimSpace(home) == "" {
			return "", errors.New("cannot resolve user home directory")
		}
		return filepath.Join(home, "Library", "Application Support", AppDirName), nil
	case "windows":
		localAppData := strings.TrimSpace(os.Getenv("LOCALAPPDATA"))
		if localAppData == "" {
			cfgDir, err := os.UserConfigDir()
			if err != nil {
				return "", err
			}
			localAppData = cfgDir
		}
		return filepath.Join(localAppData, AppDirName), nil
	default: // linux and other unix
		if xdg := strings.TrimSpace(os.Getenv("XDG_DATA_HOME")); xdg != "" && filepath.IsAbs(xdg) {
			return filepath.Join(xdg, AppDirName), nil
		}
		home, err := os.UserHomeDir()
		if err != nil || strings.TrimSpace(home) == "" {
			return "", errors.New("cannot resolve user home directory")
		}
		return filepath.Join(home, ".local", "share", AppDirName), nil
	}
}

// LogsDir returns the directory shared with the Pascal diagnostic logs.
func LogsDir(baseDir string) string {
	return filepath.Join(baseDir, "Logs")
}

// SecurityAuditPath returns <DataDir>/security-events-v1.log.
func SecurityAuditPath(baseDir string) string {
	return filepath.Join(baseDir, "security-events-v1.log")
}
