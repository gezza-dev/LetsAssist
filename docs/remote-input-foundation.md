# Remote input foundation

The first remote-input increment is platform-neutral and deliberately inactive. It defines event and
injector interfaces plus a fixed-size `LAI1` wire record, but it is not connected to the session or to
any operating-system input API.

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

The remaining gate is transport and GUI wiring. Until that is implemented, no `LAI1` record reaches
the Windows backend in the application.
