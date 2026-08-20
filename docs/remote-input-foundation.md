# Remote input foundation

The first remote-input increment is platform-neutral at its protocol boundary. It defines event and
injector interfaces plus a fixed-size `LAI1` wire record carried by the authenticated control stream.

Each 32-byte record contains a monotonically increasing sequence number and exactly one of:

- absolute pointer coordinates normalized to the inclusive `0..65535` range;
- pointer button press or release;
- a bounded signed wheel delta;
- keyboard press or release identified by HID usage page and usage ID.

Unused fields and the four reserved bytes must be zero. Decoding rejects unknown versions, event
types, actions, buttons, invalid field combinations, zero or excessive wheel deltas, missing keyboard
usages, and records whose size is not exactly 32 bytes. A separate state validator rejects gaps,
duplicates, and reordering.

The authenticated session layer now provides explicit request, grant, denial, and immediate revocation.
The isolated Windows backend maps normalized pointer events and a bounded HID keyboard subset to
`SendInput`. It starts disabled and releases every tracked button and key when disabled. Automated
tests replace the native sender with a command collector, so they never move the local pointer or type.

The Lazarus GUI captures input only from the decoded preview after an explicit request/grant. Preview
coordinates preserve aspect ratio and reject unused margins. Either endpoint can revoke control; the
receiver injector is disabled and releases held input before revocation completes.

Windows virtual keys are mapped to transport-neutral HID usages before transmission. The receiver
maps those usages to scan codes for `SendInput`; Caps Lock follows virtual key `$14`, HID usage 57,
and scan code `$3A`. Both halves of this mapping are covered by non-injecting automated tests.

The current process runs at the user's normal integrity level. Windows UIPI permits `SendInput` only
toward applications at an equal or lower integrity level, so an elevated application, a UAC prompt,
or the secure desktop can temporarily ignore remote input even though LetsAssist control permission
remains granted. Windows does not reliably identify UIPI as the cause of a failed `SendInput` call.
The GUI therefore records this boundary when control is granted. Supporting elevated and secure
desktops requires a separately designed privileged broker or service and is outside this prototype.
