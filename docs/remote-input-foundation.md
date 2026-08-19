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

Before this protocol can carry live events, the session layer must add explicit authenticated control
permission and revocation messages. The receiver-side injector must start disabled, release any held
buttons or keys when disabled or disconnected, and keep all Windows-specific conversion and
`SendInput` calls outside common units.
