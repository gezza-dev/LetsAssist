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
Nobody found them by reading the table. The probe was written to be thrown away and has been kept
instead, as `RunKeyPositionsAgreeWithWindows`.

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

They also walk the whole road a keystroke takes - virtual key, HID usage on the wire, scan code on the
other side - and compare where it arrives with where Windows independently says it should be, asking
`MapVirtualKeyExW` through the test's own import rather than through the code being tested. Ours must
be Windows' answer, prefix included, for every key on the active layout; a key we decline to send must
be one the receiving half has no usage for, so a key quietly lost fails too. The three deviations
above are named, and a fourth is a failure - which is what stops the list growing by accident. On the
Italian layout this compares 106 positions, on the American one 105. It is the probe that found the
nine, kept rather than thrown away.

## Text, where a position is the wrong answer

Getting the position right does not make two machines on different layouts agree about characters, and
it cannot: the layout that decides is always the assisted machine's. With an American assisted machine
and an Italian technician, the technician pressed the key beside L and `;` appeared. Right position,
somebody else's alphabet.

So a keystroke now travels as one of two things. Text travels as the character the technician's own
layout composed, in a `TEXT` event carrying a Unicode code point, and the assisted machine writes it
with `KEYEVENTF_UNICODE`, which consults no layout at all. Commands travel as a position, as before,
because a command must land on the same command.

The code point rides the four bytes of the input message that were reserved and checked as zero, so
the message is the size it always was. They stay reserved - and stay checked - for every other kind:
a field unused by a kind has to be empty for that kind, or the same bytes would carry two meanings.
What is refused is as important as what is carried, because a character arrives from a keyboard this
machine does not own: past the end of Unicode, the surrogate halves that mean nothing alone, and the
control range, since a keystroke that produced a control code was a shortcut.

The routing rule classifies the key rather than predicting its output. `ToUnicodeEx` would answer the
prediction directly and consumes pending dead-key state as a side effect, which is a subtle fault in
exactly the area being repaired. Classifying is enough, and dead keys then work without being
handled: the character event does not fire until an accent has found its letter, so nothing is sent
in between. Ctrl or Alt alone marks a command; both together are AltGr and compose text.

A character is atomic - neither pressed nor released - so it leaves nothing in the held-key list and
revoking control has nothing to let go of. A character beyond the basic plane is injected as two
surrogate halves, both presses first and then both releases: Windows assembles the pair from
consecutive inputs, and splitting it with an intervening release makes such a character arrive as two
question marks. That order is what the injection test guards.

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
