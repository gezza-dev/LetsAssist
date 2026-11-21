package platform

import (
	"context"
	"sync"

	"fyne.io/fyne/v2"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/session"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	"github.com/LetsAssistProject/letsassist/internal/ui/settings"
)

// SessionIndicator displays the capture-excluded border and passive banner.
// It also listens for the assisted user's Escape key where supported.
type SessionIndicator interface {
	Show(onDisconnect func()) error
	Hide()
}

func SessionIndicatorCaption() string {
	return i18n.T("Press the ESC key to end the remote session")
}

// WallpaperController hides and restores the Receiver's desktop wallpaper during a session.
type WallpaperController interface {
	Supported() bool
	Hide() error
	Restore() error
}

// FontSmoothingController temporarily adjusts the shared desktop's font rendering.
type FontSmoothingController interface {
	Apply(context.Context) error
	Restore() error
	Close() error
}

// DisplayModeController enumerates and switches Receiver display resolutions during a session.
type DisplayModeController interface {
	Supported() bool
	CatalogWire() (string, error)
	ApplyWire(setPayload string) (string, error)
	Restore()
}

const ElevationRestartFlag = "--elevation-restart"

// PrivilegeManager manages Windows UAC elevation and restart.
type PrivilegeManager interface {
	NeedsElevationBanner() bool
	RestartElevated(args []string) error
	WaitForElevationRestart(args []string)
}

// PermissionsChecker inspects and opens macOS TCC privacy panes.
type PermissionsChecker interface {
	State() settings.PermissionsState
	NeedsBanner() bool
	OpenSystemPane(kind string)
}

// Provider supplies all OS-specific media, input, indicator, display, and security backends.
type Provider interface {
	Name() string
	SupportedEncodeProfiles() []protocol.VideoCodecProfile
	SupportedDecodeProfiles() []protocol.VideoCodecProfile
	NewCapturer() (media.ScreenCapturer, error)
	NewEncoder(profile protocol.VideoCodecProfile) (media.VideoEncoder, error)
	NewDecoder(profile protocol.VideoCodecProfile) (media.VideoDecoder, error)
	NewInputInjector() session.InputInjector
	NewClipboard(app fyne.App) session.TextClipboard
	Indicator() SessionIndicator
	Wallpaper() WallpaperController
	DisplayModes() DisplayModeController
	Privileges() PrivilegeManager
	Permissions() PermissionsChecker
	TryWrapZeroCopyPresenter(fallback media.VideoPresenter) media.VideoPresenter
	Close() error
}

// NewFyneTextClipboard wraps a fyne.App clipboard into a revision-tracked session.TextClipboard.
func NewFyneTextClipboard(app fyne.App) session.TextClipboard {
	return &fyneTextClipboard{app: app}
}

type fyneTextClipboard struct {
	app      fyne.App
	mu       sync.Mutex
	seq      uint64
	lastSeen string
}

func (c *fyneTextClipboard) contentLocked() string {
	if c.app == nil {
		return ""
	}
	res := c.lastSeen
	fyne.DoAndWait(func() {
		for _, w := range c.app.Driver().AllWindows() {
			if cb := w.Clipboard(); cb != nil {
				res = cb.Content()
				return
			}
		}
	})
	return res
}

func (c *fyneTextClipboard) setContentLocked(s string) {
	c.lastSeen = s
	if c.app == nil {
		return
	}
	fyne.DoAndWait(func() {
		for _, w := range c.app.Driver().AllWindows() {
			if cb := w.Clipboard(); cb != nil {
				cb.SetContent(s)
				return
			}
		}
	})
}

func (c *fyneTextClipboard) Sequence() uint64 {
	c.mu.Lock()
	defer c.mu.Unlock()
	cur := c.contentLocked()
	if cur != c.lastSeen {
		c.lastSeen = cur
		c.seq++
	}
	return c.seq
}

func (c *fyneTextClipboard) ReadText() (string, uint64, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	cur := c.contentLocked()
	if cur != c.lastSeen {
		c.lastSeen = cur
		c.seq++
	}
	return cur, c.seq, cur != ""
}

func (c *fyneTextClipboard) WriteText(text string) uint64 {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.setContentLocked(text)
	c.seq++
	return c.seq
}

func (c *fyneTextClipboard) ClearIfUnchanged(expected string, expectedSeq uint64) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	cur := c.contentLocked()
	if cur != expected || c.seq != expectedSeq {
		return false
	}
	c.setContentLocked("")
	c.seq++
	return true
}

// No-op baseline helpers shared across platforms when a sub-feature does not apply on that OS.

type NoopIndicator struct{}

func (NoopIndicator) Show(func()) error { return nil }
func (NoopIndicator) Hide()             {}

type NoopWallpaper struct{}

func (NoopWallpaper) Supported() bool { return false }
func (NoopWallpaper) Hide() error     { return nil }
func (NoopWallpaper) Restore() error  { return nil }

type NoopDisplayModes struct{}

func (NoopDisplayModes) Supported() bool                  { return false }
func (NoopDisplayModes) CatalogWire() (string, error)     { return "", nil }
func (NoopDisplayModes) ApplyWire(string) (string, error) { return "", nil }
func (NoopDisplayModes) Restore()                         {}

type NoopPrivileges struct{}

func (NoopPrivileges) NeedsElevationBanner() bool       { return false }
func (NoopPrivileges) RestartElevated([]string) error   { return nil }
func (NoopPrivileges) WaitForElevationRestart([]string) {}

type NoopPermissions struct{}

func (NoopPermissions) State() settings.PermissionsState {
	return settings.PermissionsState{ScreenRecording: true, Accessibility: true, FullDiskAccess: true}
}
func (NoopPermissions) NeedsBanner() bool     { return false }
func (NoopPermissions) OpenSystemPane(string) {}
