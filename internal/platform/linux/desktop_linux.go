//go:build linux

package linux

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

func desktopNamed(name string) bool {
	if cur := os.Getenv("XDG_CURRENT_DESKTOP"); cur != "" {
		for _, desktop := range strings.Split(cur, ":") {
			if strings.EqualFold(strings.TrimSpace(desktop), name) {
				return true
			}
		}
		return false
	}
	// Fallback to XDG_SESSION_DESKTOP / DESKTOP_SESSION when XDG_CURRENT_DESKTOP is unset.
	for _, envVar := range []string{"XDG_SESSION_DESKTOP", "DESKTOP_SESSION"} {
		v := strings.ToUpper(strings.TrimSpace(os.Getenv(envVar)))
		if v == "" {
			continue
		}
		switch strings.ToUpper(name) {
		case "GNOME":
			if v == "GNOME" || v == "UBUNTU" || v == "GNOME-WAYLAND" || v == "GNOME-XORG" || strings.HasPrefix(v, "GNOME") {
				return true
			}
		case "KDE":
			if v == "KDE" || v == "PLASMA" || v == "PLASMAWAYLAND" || v == "PLASMAX11" || strings.HasPrefix(v, "PLASMA") {
				return true
			}
		default:
			if strings.EqualFold(v, name) {
				return true
			}
		}
	}
	return false
}

func desktopHelper(name string) string {
	if exe, err := os.Executable(); err == nil {
		if _, err := os.Stat(filepath.Join(filepath.Dir(exe), name)); err == nil {
			return filepath.Join(filepath.Dir(exe), name)
		}
	}
	return ""
}

func desktopCommand(name string, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, name, args...)
	out, err := cmd.Output()
	if err != nil {
		return nil, fmt.Errorf("%s: %w", filepath.Base(name), err)
	}
	return out, nil
}

type screenRegion struct {
	X, Y, Width, Height int
}
