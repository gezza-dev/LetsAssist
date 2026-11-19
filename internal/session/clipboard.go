package session

import (
	"fmt"
	"runtime"
	"sync"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/protocol"
)

const (
	PasswordClipboardLifetime = 60 * time.Second
	PasswordClipboardRetry    = 5 * time.Second
	ClipboardPollInterval     = 200 * time.Millisecond
)

// ClipboardSync is a text clipboard with monotonic change revision tracking.
type ClipboardSync interface {
	Sequence() uint64
	ReadText() (text string, seq uint64, ok bool)
	WriteText(text string) uint64
}

// TextClipboard also supports conditional clearing of a locally copied password.
type TextClipboard interface {
	ClipboardSync
	ClearIfUnchanged(expected string, expectedSeq uint64) bool
}

// SessionClipboard implements LetsAssistSessionClipboard.pas:
//   - Never exports pre-session clipboard contents left before authentication;
//   - Never echoes an incoming remote clipboard write back to the sender;
//   - Enforces a 60-second lease on copied temporary passwords / connection details,
//     blocking them from ever being sent over the wire and clearing them automatically
//     from the local OS clipboard after 60 seconds if unchanged!
type SessionClipboard struct {
	mu             sync.Mutex
	native         TextClipboard
	syncOverride   ClipboardSync
	sendFn         func(text string) error
	active         bool
	seenSeq        uint64
	nextPoll       time.Time
	secret         []byte
	secretSeq      uint64
	secretDeadline time.Time
	secretRetry    time.Time
}

func NewSessionClipboard(native TextClipboard, sendFn func(text string) error) *SessionClipboard {
	return &SessionClipboard{
		native: native,
		sendFn: sendFn,
	}
}

func (c *SessionClipboard) forgetSecretLocked() {
	clear(c.secret)
	c.secret = nil
	c.secretSeq = 0
	c.secretDeadline = time.Time{}
	c.secretRetry = time.Time{}
}

func (c *SessionClipboard) setActiveLocked(active bool) {
	if active == c.active {
		return
	}
	c.active = false
	c.nextPoll = time.Time{}
	if clipboard := c.syncClipboardLocked(); active && clipboard != nil {
		c.seenSeq = clipboard.Sequence()
		c.active = true
	}
}

func (c *SessionClipboard) syncClipboardLocked() ClipboardSync {
	if c.syncOverride != nil {
		return c.syncOverride
	}
	return c.native
}

// SetSyncClipboard switches the clipboard used by the session. A nil override
// restores the local clipboard, which always owns the password lease.
func (c *SessionClipboard) SetSyncClipboard(clipboard ClipboardSync) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.setActiveLocked(false)
	c.syncOverride = clipboard
}

// SetActive arms or disarms clipboard synchronization (capturing the current baseline sequence on arm).
func (c *SessionClipboard) SetActive(active bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.setActiveLocked(active)
}

// CopyPassword copies only the temporary password with a 60-second auto-clear lease.
func (c *SessionClipboard) CopyPassword(password string, now time.Time) {
	if password == "" || c.native == nil {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	c.recordLeasedWriteLocked(password, now)
}

// CopyConnectionDetails copies formatted ID + one-time password with a 60-second auto-clear lease.
func (c *SessionClipboard) CopyConnectionDetails(id, password string, now time.Time) {
	if id == "" || password == "" || c.native == nil {
		return
	}
	lineEnd := "\n"
	if runtime.GOOS == "windows" {
		lineEnd = "\r\n"
	}
	text := fmt.Sprintf("ID: %s%sOne-time password: %s", id, lineEnd, password)
	c.mu.Lock()
	defer c.mu.Unlock()
	c.recordLeasedWriteLocked(text, now)
}

func (c *SessionClipboard) recordLeasedWriteLocked(text string, now time.Time) {
	rev := c.native.WriteText(text)
	if rev == 0 {
		return
	}
	if c.syncOverride == nil {
		c.seenSeq = rev
	}
	c.forgetSecretLocked()
	c.secret = []byte(text)
	c.secretSeq = rev
	c.secretDeadline = now.Add(PasswordClipboardLifetime)
}

// ClearCopiedPassword clears the leased secret from the OS clipboard if unchanged.
func (c *SessionClipboard) ClearCopiedPassword(onlyIfExpired bool, now time.Time) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.clearCopiedPasswordLocked(onlyIfExpired, now)
}

func (c *SessionClipboard) clearCopiedPasswordLocked(onlyIfExpired bool, now time.Time) {
	if c.secretDeadline.IsZero() || c.native == nil {
		return
	}
	if onlyIfExpired && (now.Before(c.secretDeadline) || now.Before(c.secretRetry)) {
		return
	}
	if c.native.ClearIfUnchanged(string(c.secret), c.secretSeq) {
		if c.syncOverride == nil {
			c.seenSeq = c.native.Sequence()
		}
	} else if rev := c.native.Sequence(); rev == 0 || rev == c.secretSeq {
		// A locked clipboard can still contain our copy. Try again during housekeeping.
		c.secretDeadline = now
		c.secretRetry = now.Add(PasswordClipboardRetry)
		return
	}
	c.forgetSecretLocked()
}

// Poll checks lease expiry and exports new local text clipboard changes when ready is true.
func (c *SessionClipboard) Poll(ready bool, now time.Time) {
	c.mu.Lock()
	c.clearCopiedPasswordLocked(true, now)
	c.setActiveLocked(ready)
	clipboard := c.syncClipboardLocked()
	if !c.active || clipboard == nil || (!c.nextPoll.IsZero() && now.Before(c.nextPoll)) {
		c.mu.Unlock()
		return
	}
	c.nextPoll = now.Add(ClipboardPollInterval)
	rev := clipboard.Sequence()
	if c.syncOverride != nil && c.seenSeq == 0 {
		// A Wayland grant may become ready after the peer authenticates.
		c.seenSeq = rev
	}
	if rev == 0 || rev == c.seenSeq {
		c.mu.Unlock()
		return
	}
	text, readRev, ok := clipboard.ReadText()
	if readRev != 0 {
		c.seenSeq = readRev
	}
	if !ok || text == "" {
		c.mu.Unlock()
		return
	}
	// Never export leased temporary password text!
	if !c.secretDeadline.IsZero() && text == string(c.secret) {
		c.mu.Unlock()
		return
	}
	sendFn := c.sendFn
	c.mu.Unlock()

	if err := protocol.ValidateUTF8Text(text, protocol.MaxClipboardTextSize); err != nil {
		return
	}
	if sendFn != nil {
		_ = sendFn(text)
	}
}

// ApplyRemote writes validated remote clipboard text to the OS clipboard without echoing it back.
func (c *SessionClipboard) ApplyRemote(ready bool, text string) error {
	if !ready {
		return nil
	}
	if err := protocol.ValidateUTF8Text(text, protocol.MaxClipboardTextSize); err != nil {
		return err
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	c.setActiveLocked(true)
	clipboard := c.syncClipboardLocked()
	if clipboard == nil {
		return nil
	}
	if revision := clipboard.WriteText(text); revision != 0 {
		c.seenSeq = revision
	}
	return nil
}

// Close scrubs any leased secret immediately (clearing the OS clipboard if still holding it).
func (c *SessionClipboard) Close() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.clearCopiedPasswordLocked(false, time.Now())
	c.forgetSecretLocked()
}
