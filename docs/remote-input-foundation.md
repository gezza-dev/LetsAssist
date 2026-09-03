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
The isolated Windows backend maps normalized pointer events and HID keyboard usages to `SendInput`.
It starts disabled and releases every tracked button and key when disabled. Automated tests replace
the native sender with a command collector, so they never move the local pointer or type.

The keyboard map was a bounded subset for a long time, and the bound was too small to write with: the
letters, the digits and a short list of control keys, with everything else dropped silently. On a
European keyboard that silence covered the punctuation, the symbols, the numeric keypad and - because
they sit on the OEM keys - the accented letters.

Widening it by hand was the wrong correction and produced a second, worse fault: the characters that
arrived were not the ones typed. The OEM virtual keys are not positional. Windows assigns them per
layout, so `VK_OEM_1` is the key beside L on an American keyboard and the key beside P on an Italian
one; a table written from the American assignment sent the wrong position for nine keys, and the
punctuation row arrived displaced. Measured rather than reasoned about: a probe compared every key
this half was willing to send against `MapVirtualKeyEx` on the Italian layout and found the nine.

The sending half now asks Windows where the key is - virtual key to scan code through the active
layout - and converts that position to a HID usage. The receiving half converts back, and its inverse
is computed by searching the forward table rather than written out again, so the two cannot drift.

Three things still have to be named by hand, and each is about a position rather than a layout.
`MapVirtualKeyEx` does not return the extended prefix for the navigation cluster, which shares its
scan codes with the numeric keypad - unnamed, `End` arrives as a keypad `1`. Print Screen is reported
at the SysRq position, which cannot be injected back. And Pause answers with left Control, so it is
refused outright.

The tests check the pairs that must stay apart by name - each navigation key against the keypad key it
shares a scan code with, and each right-hand modifier against its left-hand twin - and walk the whole
virtual-key range to prove that anything the sending half will send, the receiving half understands.
There is deliberately no check that a usage has one claimant: several virtual keys name one physical
key and are right to, the keypad `5` being `VK_NUMPAD5` with Num Lock on and `VK_CLEAR` without it.
