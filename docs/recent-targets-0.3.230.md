# Recent remote targets — 0.3.230

The home remote-ID/address field is an editable native dropdown. It retains the
home field font inheritance and centers the control at its preferred height;
the other ID/password fields are unchanged. Initial focus and manual typing,
pasting, and the default Connect button remain available. Selecting a previous
target only fills the field. Automatic completion is disabled to avoid changing
manually typed targets.

After validation and the active-session/self-ID checks, starting a connection
attempt adds the target to the front of the history. Network/authentication
failure does not remove that attempted target. The list keeps ten entries;
case-insensitive duplicates move to the front, outer whitespace is trimmed and
nine-digit IDs with spaces are normalized. Addresses retain their ports/IPv6
syntax. Empty and control-character entries are excluded.

History is stored per user in %LOCALAPPDATA%/LetsAssist/recent-targets.txt,
independently of the executable/cache version. Startup leaves the input empty
with its hint; it does not initiate a connection or preselect an old peer.
Only IDs/addresses are saved, never passwords. A temporary file and atomic
replacement preserve the previous file if a write fails. History I/O errors
are logged and do not prevent connection attempts. Reads are bounded to 64 KB.

Targeted checks cover MRU order/limit/deduplication, IPv6 and formatted IDs,
persistence/replacement and malformed entries. The form layout tests exercise
editable dropdown geometry and row height at 100%, 150%, 300% and back to 100%,
including matching the existing home-field font and retaining typed text.
Media Foundation and all codec binaries remain unchanged from 0.3.229.

## 0.3.231: full-size editable combo

The native editable combo now fills all four edges of its enclosing field.
On Windows the selection item height is adjusted using the measured native
window height, including after font changes and native resize notifications.
The dropdown retains normal text-sized rows. The existing entry font and
per-user recent-target history are preserved.

FormLayoutTests checks the actual native window edges on a shown form at
100%, 150%, 300%, and back to 100%, along with font scaling and typed text.

## 0.3.232: vertically centered editable text

The embedded Windows edit uses the actual font's text metrics for its height
and is centered within the unchanged full-height combo. Font inheritance,
dropdown arrow dimensions and history behavior are preserved. The layout suite
checks both the embedded edit and its native text formatting rectangle at
100%, 150%, 300% and back to 100%.

## 0.3.233: consistent border thickness

Windows visual styles paint the space exposed above and below the centered
edit white. The combo now paints that padding with its field color, preserving
the native left border's thickness on the top and bottom. The edit, arrow and
outer dimensions remain unchanged.

FormLayoutTests now enables the common-controls visual styles used by the app.
A pixel check reproduces the white bands before the fix and passes afterward
at 100%, 150%, 300% and back to 100%, including focus and dropdown open/close.

## 0.3.234: horizontally centered input

The embedded edit now uses ES_CENTER, applied after native handle creation and
layout updates. Text is centered within the editable area beside the dropdown
button. The existing vertical centering, padding and outer size are preserved.
The form suite passes; a local native character-position probe confirms the
horizontal placement of a nine-digit ID at 100%, 150%, 300% and back to 100%.

## 0.3.235: password dialog button alignment

Connect is anchored to the right edge of the one-time password field. Cancel
follows Connect with the existing 12-unit gap. Both buttons retain their
130-by-34 design size and vertical position. The form suite passes; a local
layout probe confirms alignment and unchanged scaled dimensions/gap at 100%,
150% and 300%.
