package windows

import (
	"context"
	"errors"
	"fmt"
	"strconv"
	"sync"
	"unsafe"

	"golang.org/x/sys/windows"

	"github.com/LetsAssistProject/letsassist/internal/config"
	"github.com/LetsAssistProject/letsassist/internal/platform"
)

const (
	fontSmoothingRecovery = "fontSmoothingRecovery"
	fontStandard          = 1
	fontClearType         = 2
)

var (
	secur32                    = windows.NewLazySystemDLL("secur32.dll")
	procLsaGetLogonSessionData = secur32.NewProc("LsaGetLogonSessionData")
	procLsaFreeReturnBuffer    = secur32.NewProc("LsaFreeReturnBuffer")
)

type fontSmoothingState struct {
	enabled bool
	kind    uint32
}

type fontSmoothingBackend interface {
	readState() (fontSmoothingState, error)
	setKind(uint32) error
	redraw() func(context.Context)
}

// Use the same JSON section and logon scope as the Pascal application.
type fontRecoveryRecord struct {
	Pending         string `json:"pending"`
	OriginalEnabled string `json:"originalEnabled"`
	OriginalType    string `json:"originalType"`
	LogonScope      string `json:"logonScope"`
}

type winFontSmoothing struct {
	mu      sync.Mutex
	store   *config.Store
	backend fontSmoothingBackend
	scope   string
	record  fontRecoveryRecord
	handle  windows.Handle
	closed  bool
}

func (*Provider) NewFontSmoothing(store *config.Store) (platform.FontSmoothingController, error) {
	scope, err := fontLogonScope()
	if err != nil {
		return nil, err
	}
	name, err := windows.UTF16PtrFromString(`Local\LetsAssist.FontSmoothing.` + scope)
	if err != nil {
		return nil, err
	}
	handle, err := windows.CreateMutex(nil, false, name)
	if err != nil {
		if handle != 0 {
			_ = windows.CloseHandle(handle)
		}
		return nil, fmt.Errorf("reserve font smoothing for this Windows logon: %w", err)
	}
	guard, err := loadFontSmoothing(store, winFontBackend{}, scope)
	if err != nil {
		_ = windows.CloseHandle(handle)
		return nil, err
	}
	guard.handle = handle
	return guard, nil
}

func loadFontSmoothing(store *config.Store, backend fontSmoothingBackend, scope string) (*winFontSmoothing, error) {
	guard := &winFontSmoothing{store: store, backend: backend, scope: scope}
	if found, err := store.ReadSection(fontSmoothingRecovery, &guard.record); err != nil {
		return nil, err
	} else if found {
		pending, err := strconv.ParseBool(guard.record.Pending)
		enabled, enabledErr := strconv.ParseBool(guard.record.OriginalEnabled)
		kind, kindErr := strconv.ParseUint(guard.record.OriginalType, 10, 32)
		if err != nil || enabledErr != nil || kindErr != nil ||
			(pending && (!enabled || kind != fontClearType || guard.record.LogonScope == "")) {
			return nil, errors.New("invalid font smoothing recovery record")
		}
		guard.record.Pending = strconv.FormatBool(pending)
	}
	return guard, nil
}

func (g *winFontSmoothing) save(record fontRecoveryRecord) error {
	if err := g.store.WriteSection(fontSmoothingRecovery, record, false); err != nil {
		return err
	}
	g.record = record
	return nil
}

func (g *winFontSmoothing) Apply(ctx context.Context) error {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.closed {
		return errors.New("font smoothing controller is closed")
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	if err := g.restoreLocked(); err != nil {
		return err
	}
	state, err := g.backend.readState()
	if err != nil || !state.enabled || state.kind != fontClearType {
		return err
	}
	// Persist recovery before changing any desktop setting.
	if err := g.save(fontRecoveryRecord{
		Pending: "true", OriginalEnabled: "true", OriginalType: strconv.Itoa(fontClearType), LogonScope: g.scope,
	}); err != nil {
		return err
	}
	if err := g.backend.setKind(fontStandard); err != nil {
		return errors.Join(err, g.restoreLocked())
	}
	g.backend.redraw()(ctx)
	return nil
}

func (g *winFontSmoothing) Restore() error {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.closed {
		return nil
	}
	return g.restoreLocked()
}

func (g *winFontSmoothing) restoreLocked() error {
	if g.record.Pending != "true" {
		return nil
	}
	if g.record.LogonScope == g.scope {
		state, err := g.backend.readState()
		if err != nil {
			return err
		}
		// ClearType or disabled smoothing can be a change made by the user.
		if state.enabled && state.kind == fontStandard {
			if err := g.backend.setKind(fontClearType); err != nil {
				return err
			}
			g.backend.redraw()
		}
	}
	record := g.record
	record.Pending = "false"
	return g.save(record)
}

func (g *winFontSmoothing) Close() error {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.closed {
		return nil
	}
	err := g.restoreLocked()
	g.closed = true
	if g.handle != 0 {
		err = errors.Join(err, windows.CloseHandle(g.handle))
		g.handle = 0
	}
	return err
}

type winFontBackend struct{}

func (winFontBackend) readState() (fontSmoothingState, error) {
	const getSmoothing, getKind = 0x004A, 0x200A
	var enabled, kind uint32
	if ok, _, err := procSystemParametersInfoW.Call(getSmoothing, 0, uintptr(unsafe.Pointer(&enabled)), 0); ok == 0 {
		return fontSmoothingState{}, fmt.Errorf("read Windows font smoothing: %w", err)
	}
	if ok, _, err := procSystemParametersInfoW.Call(getKind, 0, uintptr(unsafe.Pointer(&kind)), 0); ok == 0 {
		return fontSmoothingState{}, fmt.Errorf("read Windows font smoothing type: %w", err)
	}
	return fontSmoothingState{enabled: enabled != 0, kind: kind}, nil
}

func (b winFontBackend) setKind(kind uint32) error {
	const setKind, sendChange = 0x200B, 2
	// SETFONTSMOOTHINGTYPE takes the value in pvParam. Leave the user profile alone.
	if ok, _, err := procSystemParametersInfoW.Call(setKind, 0, uintptr(kind), sendChange); ok == 0 {
		return fmt.Errorf("set Windows font smoothing type: %w", err)
	}
	state, err := b.readState()
	if err == nil && state.kind != kind {
		return errors.New("Windows did not apply the font smoothing type")
	}
	return err
}

func fontLogonScope() (string, error) {
	var stats struct {
		TokenID, AuthenticationID        windows.LUID
		ExpirationTime                   int64
		TokenType, Impersonation         uint32
		DynamicCharged, DynamicAvailable uint32
		GroupCount, PrivilegeCount       uint32
		ModifiedID                       windows.LUID
	}
	var size uint32
	if err := windows.GetTokenInformation(windows.GetCurrentProcessToken(), windows.TokenStatistics,
		(*byte)(unsafe.Pointer(&stats)), uint32(unsafe.Sizeof(stats)), &size); err != nil {
		return "", fmt.Errorf("read Windows logon token: %w", err)
	}
	var data *struct {
		Size                          uint32
		LogonID                       windows.LUID
		UserName, Domain, AuthPackage windows.NTUnicodeString
		LogonType, Session            uint32
		SID                           *windows.SID
		LogonTime                     int64
	}
	status, _, _ := procLsaGetLogonSessionData.Call(
		uintptr(unsafe.Pointer(&stats.AuthenticationID)), uintptr(unsafe.Pointer(&data)))
	if status != 0 {
		return "", fmt.Errorf("read Windows logon session: %w", windows.NTStatus(status))
	}
	if data == nil {
		return "", errors.New("Windows returned no logon session")
	}
	defer procLsaFreeReturnBuffer.Call(uintptr(unsafe.Pointer(data)))
	if data.Size < uint32(unsafe.Sizeof(*data)) || data.LogonTime == 0 {
		return "", errors.New("Windows returned an incomplete logon session")
	}
	id := uint64(uint32(stats.AuthenticationID.HighPart))<<32 | uint64(stats.AuthenticationID.LowPart)
	return fmt.Sprintf("%016X-%016X-%d", id, uint64(data.LogonTime), data.Session), nil
}
