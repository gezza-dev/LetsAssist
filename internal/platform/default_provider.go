package platform

import (
	"errors"
	"runtime"

	"fyne.io/fyne/v2"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/session"
)

var osProviderFactory func() (Provider, error)

// RegisterOSProvider allows darwin/linux/windows packages to register their native Provider.
func RegisterOSProvider(fn func() (Provider, error)) {
	osProviderFactory = fn
}

// New instantiates the active OS platform Provider, falling back to BaseProvider when unavailable.
func New() Provider {
	if osProviderFactory != nil {
		if p, err := osProviderFactory(); err == nil && p != nil {
			return p
		}
	}
	return &BaseProvider{}
}

// BaseProvider provides portable safe defaults when running headless or before native OS registration.
type BaseProvider struct{}

func (b *BaseProvider) Name() string { return runtime.GOOS + "-base" }

func (b *BaseProvider) SupportedEncodeProfiles() []protocol.VideoCodecProfile {
	return []protocol.VideoCodecProfile{protocol.CodecProfileH264Software}
}

func (b *BaseProvider) SupportedDecodeProfiles() []protocol.VideoCodecProfile {
	return []protocol.VideoCodecProfile{protocol.CodecProfileH264Software}
}

func (b *BaseProvider) NewCapturer() (media.ScreenCapturer, error) {
	return nil, errors.New("screen capture backend not initialized")
}

func (b *BaseProvider) NewEncoder(_ protocol.VideoCodecProfile) (media.VideoEncoder, error) {
	return nil, errors.New("video encoder backend not initialized")
}

func (b *BaseProvider) NewDecoder(_ protocol.VideoCodecProfile) (media.VideoDecoder, error) {
	return nil, errors.New("video decoder backend not initialized")
}

func (b *BaseProvider) NewInputInjector() session.InputInjector {
	return noopInjector{}
}

func (b *BaseProvider) NewClipboard(app fyne.App) session.TextClipboard {
	return NewFyneTextClipboard(app)
}

func (b *BaseProvider) Indicator() SessionIndicator       { return NoopIndicator{} }
func (b *BaseProvider) Wallpaper() WallpaperController    { return NoopWallpaper{} }
func (b *BaseProvider) DisplayModes() DisplayModeController { return NoopDisplayModes{} }
func (b *BaseProvider) Privileges() PrivilegeManager      { return NoopPrivileges{} }
func (b *BaseProvider) Permissions() PermissionsChecker   { return NoopPermissions{} }

func (b *BaseProvider) TryWrapZeroCopyPresenter(_ fyne.Window, fallback media.VideoPresenter) media.VideoPresenter {
	return fallback
}

func (b *BaseProvider) Close() error { return nil }

type noopInjector struct{}

func (noopInjector) SetEnabled(bool)                         {}
func (noopInjector) Inject(protocol.RemoteInputEvent) error  { return nil }
