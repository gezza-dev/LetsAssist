# Manual peer test status

This file records outcomes only. It must not contain support codes, certificate fingerprints, host
addresses, keys, tokens, or other sensitive test data.

| Date | Baseline | Result | Coverage |
|---|---|---|---|
| 2026-08-19 | 0.1 | Passed | Direct Windows LAN connection, PING/PONG, receiver and assistant disconnect |
| 2026-08-19 | 0.2 | Passed | Correct OPAQUE support code and negative wrong-code rejection |
| 2026-08-19 | 0.2.1 | Passed | Consent accepted, consent rejected, and automatic 60-second consent timeout |
| 2026-08-19 | 0.3.2 | Passed | Automatic screen capture, H.264 transport, decode, and assistant preview |
| 2026-08-20 | 0.3.3 | Failed | Control granted, but the assistant preview emitted no mouse or keyboard input |
| 2026-08-20 | 0.3.3 | Passed | Mouse, keyboard, control grant, preview activation, revocation, and disconnect |
| 2026-08-20 | 0.3.4 | Passed | Responsive low-latency video, input control, revocation, and clean disconnect |
| 2026-08-20 | 0.3.5 | Passed | Responsive 10 FPS video, ordinary input control, revocation, and heartbeat |
| 2026-08-20 | 0.3.6 | Passed | Lossless 20 Hz preview sampling, UIPI behavior, and clean peer disconnect |
| 2026-08-20 | 0.3.7 | Passed | Caps Lock press, toggle state, letter case, video, and remote control |
| 2026-08-20 | 0.3.8 | Passed | Bidirectional Unicode clipboard text and content-free diagnostics |
| 2026-08-20 | 0.3.9 | Passed | Global emergency hotkey from both peers, control revocation while backgrounded, and uninterrupted session |
| 2026-08-20 | 0.3.10 | Passed | Persistent nine-digit device ID, rotating eight-character temporary password, authentication, video, input, clipboard, emergency stop, and disconnect |
| 2026-08-20 | 0.3.11 | Passed | Automatic certificate creation and reuse, stable fingerprint, QUIC/TLS connection, complete collaboration regression, and fingerprint-mismatch rejection |
| 2026-08-20 | 0.3.12 | Passed | Password-authenticated TLS channel binding, fingerprint-free GUI workflow, complete collaboration regression, and wrong-password rejection |
| 2026-08-20 | 0.3.13 | Passed | Authenticated directional capability negotiation, video, remote input, clipboard, heartbeat, disconnect, and wrong-password rejection |
| 2026-08-20 | 0.3.14 | Passed | Unambiguous 35-symbol temporary-password generation, local rejection of lowercase l, and complete collaboration regression |
| 2026-08-20 | 0.3.15 | Passed | Progressive receiver authentication delay, bounded attempt count, successful-authentication reset, and complete collaboration regression |
| 2026-08-20 | 0.3.16 | Passed | Explicit idle-only password rotation, immediate invalidation of the previous password, preserved authentication throttle, and complete collaboration regression |
| 2026-08-20 | 0.3.17 | Passed | Bounded fixed-vocabulary local security audit, expected receiver/assistant lifecycle events, and absence of passwords, addresses, peer names, and shared content |
| 2026-08-21 | 0.3.18 | Failed | LCL cache clear did not remove the copied password from the active Windows clipboard after timeout, rotation, or shutdown |
| 2026-08-21 | 0.3.19 | Passed | Native guarded active-clipboard clearing after timeout, password rotation, and normal shutdown, with preservation of newer clipboard content |
| 2026-08-21 | 0.3.20 | Passed | Abrupt peer termination detection, heartbeat or transport timeout cleanup, control and video shutdown, return to Idle, and successful reconnection |
| 2026-08-21 | 0.3.21 | Passed | Direct cross-machine IPv6 LAN connection and complete dual-stack collaboration regression |
| 2026-08-21 | 0.3.23 | Passed | Inline destination port, static-frame filtering, immediate motion recovery, and complete collaboration regression |
| 2026-08-21 | 0.3.26 | Passed | Receiver cursor overlay, assistant preview cursor, input transparency, control revocation, and complete collaboration regression |
| 2026-08-21 | 0.3.27 | Passed | Always-visible receiver session/control banner, input transparency, capture exclusion, and disconnect cleanup |
| 2026-08-21 | 0.3.28 | Passed | Adaptive 10/2 FPS capture pacing, active/idle telemetry, prompt motion recovery, and complete collaboration regression |
| 2026-08-21 | 0.3.29 | Passed | Measured capture/encode/decode/display rates, active/idle H.264 payload bitrate, bounded queues, heartbeat, control, and disconnect |
| 2026-08-21 | 0.3.30 | Passed | Congestion pacing remained clear on LAN, 9.2 FPS encode, 1.894 Mbit/s payload, negligible QUIC backlog, aligned display, and clean disconnect |
| 2026-08-21 | 0.3.31 | Passed | Data saver, Balanced, and Quality profiles applied their configured limits; video, control, heartbeat, bounded display queues, and disconnect remained correct |
| 2026-08-21 | 0.3.32 | Passed | Process CPU and memory telemetry on both peers, stable memory use, responsive Balanced video, bounded queues, control, heartbeat, and clean disconnect |
| 2026-08-24 | 0.3.33 | Passed | Automatic bitrate adaptation remained stable on LAN, video/control/cursor/clipboard/heartbeat remained responsive, and both peers disconnected cleanly |
| 2026-08-24 | 0.3.34 | Passed with diagnostic issue | Functional session summaries were present, but the assistant duration was zero and cleanup emitted a second empty summary |
| 2026-08-24 | 0.3.35 | Passed | Exactly one summary per peer, aligned nonzero durations, 98/98 decoded/displayed frames, no stale replacement, and clean disconnect |
| 2026-08-25 | 0.3.36 | Passed | Authenticated manual key-frame request, forced static-desktop refresh, uninterrupted collaboration, and matched request/refresh statistics |
| 2026-08-25 | 0.3.37 | Passed | Two automatic recoveries after receiver network interruptions, 2/2 request/refresh counts, resumed video/control/heartbeat, and clean disconnect |
| 2026-08-25 | 0.3.38 | Passed | Stable Balanced 704x720 adaptation, 113/113 decoded/displayed frames, bounded queues, control, heartbeat, and clean disconnect |
| 2026-08-25 | 0.3.39 | Passed (primary monitor) | Selected primary-monitor video, input, cursor, collaboration regressions, and clean disconnect; no second monitor was available |
| 2026-08-25 | 0.3.40 | Passed | Per-Monitor V2 operation at 300% receiver scaling, aligned video/input/cursor, adaptive bitrate recovery, heartbeat, and clean disconnect |
| 2026-08-25 | 0.3.41 | Passed with visual defect | Hardware H.264 discovery/fallback, software encode, 366/366 frames, collaboration regression, and clean disconnect; I-beam preview rectangle assigned to 0.3.42 |
| 2026-08-25 | 0.3.42 | Passed with local-overlay defect | Opaque preview cursor composition removed the I-beam gray rectangle; assistant preview showed arrow, hand, and I-beam, but the assisted-screen overlay did not retain the I-beam |
| 2026-08-25 | 0.3.43 | Failed | Durable repaint retained the assisted-screen I-beam, but its XOR-derived white color made it invisible over Notepad's white background; arrow and hand remained visible |
| 2026-08-25 | 0.3.44 | Passed | High-contrast I-beam remained visible on both peers with light and dark themes; arrow, hand, and all other exercised cursor shapes remained correct |
| 2026-08-27 | 0.3.53 | Failed | Dedicated window and video opened, but test mode did not request control automatically and the 2304x1440 source was reduced to 1152x720 at 2 Mbit/s, visibly degrading a large remote view |
| 2026-09-02 | 0.3.144 | Passed with diagnostic issue | Both peers joined the NetBird overlay in userspace mode and met by overlay address through the loopback relay; the version announced on the wire had drifted from the ALPN |
| 2026-09-02 | 0.3.146 | Passed | Ephemeral session key minted from the personal access token between the password and the session, restrictive groups and one-way policy created, key withdrawn at the end |
| 2026-09-02 | 0.3.148 | Passed | Private network taken down at session end and the ephemeral peer removed from the account, with NetBird's account-wide Default rule still enabled |
| 2026-09-02 | 0.3.148 | Passed | The same session with the Default rule disabled, carried by the one-way `letsassist` policy alone |
| 2026-09-02 | 0.3.152 | Passed | Direct-or-relayed reporting: `path=direct candidates=host/host` on one network, with the relay connected and unused |
| 2026-09-02 | 0.3.153 | Passed | Assisted machine on a cellular connection: direct through carrier address translation, `host/srflx` and `srflx/prflx`, with bitrate falling 8 Mbit/s to 2 Mbit/s while the frame rate rose |
| 2026-09-02 | 0.3.155 | Passed | The assisted machine's log transmitted over the session and written on the technician's machine, backfill included |
| 2026-09-02 | 0.3.156 | Passed with diagnostic issue | Merged file produced in measured clock order, but taken before the teardown and so missing this machine's own last four lines |
| 2026-09-02 | 0.3.158 | Passed with two diagnostic issues | Dark scheme and merged file correct; the file showed one of this machine's own lines out of order and a second and a half of the assisted machine's last words still missing |
| 2026-09-02 | 0.3.160 | Failed | No merged file and no reason for it: reading this machine's own log collided with its own logger and the sharing violation was swallowed by an empty except block |
| 2026-09-02 | 0.3.161 | Inconclusive | Session ended mid-teardown while this repository was being built and tested on the same machine, contending for the same listening port; no merged file and no reason. Environmental, not a defect |
| 2026-09-02 | 0.3.162 | Passed | Complete log-sharing and merge chain on an untouched machine: merged file written, zero out-of-order lines, entry marker present, shutdown safety net correct |
| 2026-09-03 | 0.3.163 | Passed with two diagnostic issues | Path reported only once settled and the closing line carrying real counters; but forty-two redundant `path changed` lines, and a 1406 ms interface stall exposed at the first reading |
| 2026-09-03 | 0.3.164 | Passed | Interface stall 125 ms and display queue 47 ms, no redundant path lines, merged file 128+85 lines with zero out-of-order lines, session keys withdrawn, no exception on either peer |
| 2026-09-03 | 0.3.166 | Failed | Second monitor selectable but the selection did nothing: the combo was disabled while listening, so the choice was never read. Suspected inverted monitor order was not confirmed by the logs |
| 2026-09-03 | 0.3.167 | Failed | Selecting monitor 2 still showed monitor 1: the choice was read at listen time only, so it applied one session late |
| 2026-09-03 | 0.3.168 | Passed with one defect | Second-monitor switching and coordinate mapping both correct; keyboard still limited to `a`-`z` |
| 2026-09-03 | 0.3.170 | Failed | First run on the secondary monitor correct. Unplugging the television mid-session showed the vanished screen briefly and then a black picture: capture fell back to GDI, which read the missing rectangle out of the desktop |
| 2026-09-03 | 0.3.171 | Passed | Unplugging the screen during a session and before a new one now ends the session instead of sending an empty picture |
| 2026-09-03 | 0.3.172 | Failed | Characters typed on the assistant did not match what appeared on the assisted machine: the hand-written key map was positional on an American keyboard only |
| 2026-09-03 | 0.3.173 | Passed | Every key reached the assisted machine at the right position, with each machine's own layout deciding what it produced |
| 2026-09-03 | 0.3.174 | Failed | Nothing could be typed at all, not even `a`-`z`: zeroing the key in the handler swallowed it and the character event never fired |
| 2026-09-03 | 0.3.175 | Passed | Assisted US, assistant IT; each peer writes with its own layout. Ctrl+C, Ctrl+V, Return, Backspace, Tab, `@`, `#` and AltGr all correct |
| 2026-09-04 | 0.3.176 | Passed with one defect | Screen unplugged mid-session produced exactly one `[ERROR]` line and the frame count, down from four identical lines; list rebuilt and listening again two seconds later. The build announced 0.3.175 on the wire: only the version text had been raised, not the three numbers the protocol carries |
| 2026-09-04 | 0.3.178 | Passed | Logs relocated to `%LOCALAPPDATA%\LetsAssist`; `Logs\` held only the merged file, both working files were removed after the merge, and the merged file carried 25 assistant lines from before the session began |
| 2026-09-04 | 0.3.179 | Passed | Continuous window dragging, windowed and full screen. Decode-queue overflows 4 to 0, admissible depth 24 and 15 when the decoder slowed, pending queue age nought in every sample, display queue maximum 47 ms to 32 |
| 2026-09-04 | 0.3.180 | Passed with observations | One hitch on the first windowed drag, later attempts better. The new congestion instrumentation wrote nothing, which was its most useful result: the receiver reported no pressure at all and the bitrate reductions came from the sender's own encoder |
| 2026-09-04 | 0.3.181 | Passed with observations | Hitches during dragging in both modes. The frame-size measurement was produced but did not reach the assistant and had to be copied by hand: 32 key frames, largest 274243 bytes, average 98930 against a 98304-byte budget |
| 2026-09-04 | 0.3.182 | Passed | GOP size 600 accepted by both encoders. Key frames 32 to 8, dropped frames 24 to 13 without bursts, bitrate changes 7 to 3 settling at 5.3 Mbit/s, payload 75 MB in 150 s against 46 MB in 191 |
| 2026-09-04 | 0.3.183 | Passed with one defect | Two runs with the roles swapped: no hitch at all when this machine encoded, which separates the encoder stalls from the software. The measurements still did not travel — the assistant hangs up and the assisted machine has 65 ms before the stream dies |
| 2026-09-04 | 0.3.184 | Passed | Eleven measurement samples arrived in the merged log without anything copied by hand. They showed one key frame of 538426 bytes filling the send queue on its own and each of five costing a bitrate reduction |

The first `0.3.0` peer video attempt reached `Ready`, but the assistant displayed no frame and the
receiver's RDP display resolution changed during the attempt. Baseline `0.3.1` adds RDP-safe GDI
selection, unavailable-frame fallback and diagnostics, automatic consent for test mode, and the
nine-digit support ID. Its peer retry captured and submitted frames but displayed none remotely.
Baseline `0.3.2` adds actual H.264 packet/QUIC byte telemetry, an encoder-output watchdog, a conservative
1280x720 aligned profile, and a passing real-screen capture-to-H.264 local gate. The subsequent
two-peer LAN test displayed the receiver screen correctly in the assistant preview without using the
local capture probe.

Baseline `0.3.3` adds permission-gated mouse/keyboard control through the remote preview. Automated
protocol, session, Windows mapping, coordinate, and real MsQuic integration tests pass. The first
manual attempt exposed an inverted first-click GUI gate that prevented input capture from ever being
activated. After correcting the gate, the two-peer retest confirmed working mouse and keyboard input,
control revocation, continued heartbeat traffic, and disconnect. The same logs exposed a harmless
non-graceful video-drain error after disconnect; the capture worker now skips sink draining after the
session has already closed.

Baseline `0.3.4` enables Media Foundation low-latency mode, acknowledgment-aware QUIC sends, bounded
pre-encode capture dropping, and periodic latency telemetry. The two-peer LAN comparison confirmed a
clear improvement in perceived responsiveness. Sender encoding was normally 15-32 ms with a 47 ms
maximum; the receiver display queue was normally 0-94 ms with a 125 ms maximum. No stale captures
were dropped, no decoded frames were replaced, and decoded/displayed counts remained equal at every
reported sample. Input control, revocation, heartbeat traffic, and disconnect also completed cleanly,
without the earlier non-graceful video-drain warning.

Baseline `0.3.5` raises the video target to 10 FPS while retaining 2 Mbit/s and 1280x720. The two-peer
test remained responsive: encoding was normally 16-32 ms with one 125 ms maximum, unacknowledged QUIC
data stayed below the 128 KiB backpressure limit and returned to zero, and no captures were dropped.
The display queue stayed bounded at 110 ms, although the 10 Hz GUI timer replaced 174 of 1664 decoded
frames. Ordinary remote input and revocation passed. Input to focused Task Manager was temporarily
blocked by the expected Windows UIPI privilege boundary and resumed when that elevated window closed;
the protocol never revoked control. Peer disconnect also exposed a race that could still attempt to
drain the encoder after the video stream had closed.

Baseline `0.3.6` samples the latest decoded frame at 20 Hz and ignores late encoder output once the
session leaves `Ready`. The two-peer test captured 1674 frames in about 168 seconds. Display latency
remained bounded at 79 ms, all 1654 frames reported at the final telemetry sample were displayed, and
no stale decoded frame was replaced. Peer disconnect stopped the capture worker cleanly after 1674
frames without a frame-sink error. Task Manager testing confirmed that UIPI blocks remote input only
while the elevated window has focus; focusing an ordinary window immediately restores input without
another control request. Caps Lock remained unrecognized and was the next isolated input correction.

Baseline `0.3.7` completes the Windows virtual-key to HID to scan-code path for Caps Lock. The
two-peer test confirmed that Caps Lock toggles the receiver state and affects subsequent letter case
while the established video and remote-control paths continue to work.

Baseline `0.3.8` adds explicit bidirectional UTF-8 clipboard text after authentication and consent.
The two-peer test confirmed exact transfer in both directions, including Unicode and multiline text,
without exposing clipboard content in diagnostics.

Baseline `0.3.9` adds the process-global **Ctrl+Alt+Shift+F12** emergency control stop. The two-peer
test confirmed revocation from either endpoint even while LetsAssist was behind another ordinary
application. Remote input stopped immediately while video, clipboard availability, heartbeat, and the
QUIC session remained active.

Baseline `0.3.10` separates stable public identity from temporary authentication. The two-peer test
confirmed that the formatted device ID survives application restarts, the eight-character lowercase
alphanumeric password rotates at each process start, and the complete authenticated assistance path
continues to work.

Baseline `0.3.11` removes manual certificate provisioning. The two-peer test confirmed automatic
certificate creation, reuse of the same certificate and fingerprint after restart, successful QUIC/TLS
collaboration, and rejection of a deliberately incorrect pinned fingerprint.

Baseline `0.3.12` removes manual fingerprint entry and binds the receiver TLS certificate to the OPAQUE
transcript. The two-peer test confirmed the simplified IP, port, and temporary-password workflow, the
complete collaboration path, and rejection of a deliberately incorrect password.

Baseline `0.3.13` authenticates directional screen, remote-input, and clipboard capabilities in the
OPAQUE transcript. The two-peer test confirmed the expected receiver and assistant capability sets,
the complete gated collaboration path, and wrong-password rejection.

Baseline `0.3.14` removes lowercase `l` from temporary-password generation and validation. The
two-peer test confirmed changing per-run passwords without that ambiguous character, local rejection
of an invalid password containing `l`, and the complete collaboration path.

Baseline `0.3.15` adds process-local receiver throttling for authentication handshakes that do not
complete. The two-peer test confirmed the 2- and 5-second progressive countdowns, responsive GUI,
successful collaboration, and reset to the initial delay after valid authentication.

Baseline `0.3.16` adds explicit temporary-password rotation while idle. The two-peer test confirmed
that the previous password was rejected immediately, the replacement password authenticated the
complete collaboration path, and rotation did not bypass the progressive receiver delay.

Baseline `0.3.17` adds a bounded local security audit with fixed event names. The two-peer test
confirmed the expected role-specific authentication and session lifecycle events and verified that no
password, address, peer name, clipboard text, or other session content was retained.

Baseline `0.3.18` added guarded access-data copy actions, but its manual test failed all three password
clear paths because Lazarus `TClipboard.Clear` cleared only the LCL object cache and not the active
Windows clipboard. Baseline `0.3.19` replaces that operation with an isolated WinAPI adapter and adds
clipboard-sequence ownership checks. The focused manual retest confirmed timeout, rotation, shutdown,
and newer-content preservation behavior.

Baseline `0.3.20` adds an exact-nonce, single-outstanding heartbeat watchdog. The abrupt peer
termination test confirmed bounded cleanup of video and remote control, return to `Idle`, and a
successful subsequent connection.

Baseline `0.3.21` removes the IPv4-only MsQuic address-family restriction and accepts bare or
bracketed IPv6 destinations. The two-peer LAN test confirmed a successful direct IPv6 connection and
the established authenticated collaboration path.

Baseline `0.3.23` retains the flexible destination parser introduced in `0.3.22` and filters exact
duplicate desktop captures before encoding. The two-peer test confirmed inline-port connection,
stable static preview, immediate updates when content resumed changing, and the established
collaboration path. The remote pointer was not yet visible because cursor metadata was not part of
the video or control path.

Baseline `0.3.24` added an authenticated cursor-state channel and assistant-side compositing. Its
manual test confirmed the pointer in the preview but showed that synthetically injected movement did
not make the Windows cursor visible on the assisted monitor. Baseline `0.3.25` attempted to correct
the Windows display counter, but the manual test proved that changing the LetsAssist GUI thread's
counter did not affect the cursor owned by the foreground application's input queue. Baseline
`0.3.26` replaced that attempt with a capture-excluded, input-transparent local overlay. The focused
two-peer test confirmed that the pointer is visible on both the assisted monitor and assistant
preview, does not block remote input, and disappears when control ends.

Baseline `0.3.27` added a capture-excluded, input-transparent top-center receiver banner. The focused
two-peer test confirmed the session and remote-control text transitions, visibility while the main
window was covered, unobstructed input beneath the banner, absence from the assistant preview, and
cleanup on disconnect.

Baseline `0.3.28` adds activity-based capture pacing. The two-peer test confirmed the transition from
100 ms active capture to 500 ms idle capture, prompt return to the active rate when desktop content
changed, no accumulated preview delay, and the established video, input, cursor, indicator,
heartbeat, and disconnect paths.

Baseline `0.3.29` adds monotonic five-second video-rate samples. The reviewed two-peer logs confirmed
up to 9.4 capture/encode FPS, closely matched decode/display rates, active payload bitrate up to about
1.9 Mbit/s, idle payload rates commonly in the single-digit or low tens of kbit/s, a 79 ms maximum
display queue, a 27,861-byte maximum QUIC backlog, no backpressure drops, and clean disconnect.

Baseline `0.3.30` adds congestion-aware capture pacing. The reviewed two-peer logs confirmed all 23
samples remained correctly clear on the uncongested LAN, capture and encoding reached 9.2 FPS, active
H.264 payload reached 1.894 Mbit/s, QUIC backlog peaked at only 487 bytes, no backpressure or decoded
frame replacement occurred, all 509 decoded frames were displayed, and disconnect was clean.

Baseline `0.3.31` adds selectable Data saver, Balanced, and Quality video profiles. The reviewed
three-session logs confirmed the expected 5/10/10 FPS and 0.75/2/3 Mbit/s targets, maximum encoded
dimensions of 560x576, 704x720, and 704x720 for the tested source aspect ratio, payload peaks of 687,
1690, and 2170 kbit/s, display queues bounded to 63, 79, and 93 ms, no stale decoded-frame replacement,
working remote control and heartbeat, and three clean disconnects. One brief Balanced congestion
transition recovered to clear at the next sample without backpressure.

Baseline `0.3.32` completes the initial performance measurement set with local process CPU and memory
telemetry. The reviewed Balanced-profile peer logs showed receiver CPU averaging about 10.1% and
assistant CPU about 1.5%, with stable memory and no progressive growth. The receiver reached 9.0
encoded FPS and 1.820 Mbit/s H.264 payload, while the assistant decoded and displayed all 413 frames
with a 79 ms maximum display queue and no stale replacement. QUIC backlog remained bounded, one brief
elevated pacing sample recovered to clear, remote control and heartbeat remained correct, and both
peers returned cleanly to Idle.

Baseline `0.3.33` adds bounded automatic bitrate adaptation. Its manual test confirmed stable LAN
operation with no unnecessary bitrate changes and preserved video, control, cursor, clipboard,
heartbeat, and disconnect behavior. Baseline `0.3.34` added local video-session summaries. The peer
session was functionally successful and the receiver summary was correct, but log review found that
the assistant clock was never started and that a repeated cleanup call emitted a second empty
summary. Baseline `0.3.35` starts the assistant clock with its receive pipeline and emits a summary
only while a video session clock is active.

The reviewed `0.3.35` peer logs confirmed exactly one content-free summary on each peer, aligned
durations of 31.141 and 31.140 seconds, 98 encoded frames received and displayed without stale
replacement, no backpressure drops or unnecessary bitrate changes, and a clean disconnect.

Baseline `0.3.36` adds an authenticated assistant-to-receiver key-frame request. Its manual peer test
confirmed that a static desktop can be refreshed explicitly without interrupting preview, input, or
heartbeat, and that the receiver reports matching request and completed-refresh counts.

The reviewed `0.3.37` logs confirmed two separate receiver-network interruptions. The assistant issued
two bounded automatic requests, both reached the receiver after connectivity returned, and the sender
completed two fresh key frames. Video, remote control, and heartbeat resumed without reconnecting.
The 76.156/76.171-second summaries were aligned, request/refresh counts were 2/2, no backpressure frame
was dropped, and the final disconnect was clean.

The reviewed `0.3.38` logs confirmed stable Balanced operation at 704x720 with no unnecessary bitrate
or resolution change. All 113 decoded frames were displayed without stale replacement. One brief
elevated queue sample recovered to clear without backpressure, the 71.610/71.594-second summaries were
aligned, remote control and heartbeat remained correct, and disconnect was clean. Clipboard transfer
and the manual key-frame button were not repeated in this focused resolution-adaptation test.

Baseline `0.3.39` added receiver-side monitor selection and aligned capture, cursor, overlay, and remote
input coordinates. Its manual test found no anomaly on the selected primary monitor. Neither peer had
a second attached monitor, so negative-coordinate mapping remains covered only by deterministic tests
and actual secondary-monitor capture/control remains an explicit unexercised hardware branch.

The reviewed `0.3.40` logs contained two error-free sessions with Per-Monitor V2 loaded and the selected
2528x2584 receiver monitor at 300% Windows scaling. Video, input, cursor alignment, and visual GUI
inspection passed. The 98.734/98.735-second session completed one manual key-frame refresh; the
214.718/214.703-second session encoded, decoded, and displayed all 561 frames without stale replacement
or backpressure drop. A temporary severe congestion sample reduced bitrate from 2 to 1.5 Mbit/s and
then recovered it in bounded steps to 2 Mbit/s. The assistant's scale was unavailable because it was
running through Remote Desktop. Clipboard transfer was not evidenced in the supplied logs.

The reviewed `0.3.41` logs confirmed hardware H.264 capability discovery on both peers: none on the
receiver and two transforms on the assistant, with the verified software encoder selected. The
179.938/179.937-second session encoded, decoded, and displayed all 366 frames without stale replacement
or backpressure drop. Bitrate recovered in bounded steps after one severe sample, the manual key-frame
request completed 1/1, clipboard and heartbeat succeeded, and disconnect was clean. A focused visual
test found a gray cursor-sized rectangle only for the I-beam over text areas. Repeating the test after
remote control was stopped reproduced it, excluding the receiver overlay and isolating the defect to
masked cursor rendering in the assistant preview.

The focused `0.3.42` visual retest confirmed that opaque preview composition removed the gray I-beam
rectangle. Cursor shape transport remained correct because the assistant preview displayed the I-beam,
arrow, and hand. The assisted monitor displayed the arrow and hand but not the I-beam while controlled
from the assistant, isolating the remaining defect to the receiver's local layered-window repaint path.
Baseline `0.3.43` assigns that overlay a custom durable paint procedure and adds color-key surface
coverage for every advertised Windows cursor shape.

The `0.3.43` peer retest showed that the I-beam was now retained by the assisted-screen overlay but
appeared white because the monochrome XOR mask was evaluated against the nearly black transparency
color key. It therefore blended into Notepad's white background while arrow and hand cursors remained
visible. Baseline `0.3.44` converts only the local I-beam glyph to a black core with a one-pixel white
outline and tests for both colors, preserving visibility over light and dark content.

The manual `0.3.44` peer test passed. The I-beam was visible on both the assistant preview and the
assisted monitor over light and dark themes, and every other exercised cursor shape remained visible
and correctly replicated on both peers. This closes the preview alpha, durable repaint, and local
I-beam contrast corrections introduced across `0.3.42` through `0.3.44`.

The `0.3.53` manual test confirmed that the dedicated window opened and displayed video, but exposed
two usability defects. The assistant reached `Ready` and displayed the first frame well before it sent
a control request, forcing the user back to the diagnostic window. The receiver selected a 2304x1440
monitor but Balanced encoded 1152x720 at a 2 Mbit/s target, which a large remote window could only
upscale. Display queues and QUIC backlog remained bounded, so the observed pixelation was source-detail
loss rather than network congestion. Baseline `0.3.54` makes test-mode control automatic, exposes the
request/pending/stop lifecycle inside the dedicated window, and raises the selectable profile ceilings
while preserving adaptive congestion controls.

The manual `0.3.54` retest confirmed that automatic control is active when the dedicated window opens.
Video remained unusably slow in both peer directions, however, with a particularly visible periodic
refresh. Log analysis placed the bottleneck on the sender: useful output remained around 1.6 FPS while
many hardware Media Foundation encode calls took roughly two seconds. Decoded frames were displayed
without a sustained receive queue, and QUIC backlog was not the primary limit.

Baseline `0.3.55` isolates the encoder behind a latest-frame worker, replaces stale pending frames,
detects slow hardware calls over a moving window, disables the two-second unchanged-frame refresh, and
reduces redundant assistant-side bitmap allocation and copying. Automated tests cover nonblocking
submission, bounded stale-frame replacement, complete drain, moving-window fallback, and preservation
of explicit recovery refresh. A physical Windows 10/11 peer test remains required.

## A gap, and what closes it

Nothing was recorded here between `0.3.55` and `0.3.144`. Roughly ninety versions were built in that
stretch, between 27 August and 2 September 2026, and physical peer tests were run against many of
them - the rendezvous, the nine-digit identity assigned by it, the dedicated session window, proving
the password before an address is given out. Their outcomes were reported in conversation and are
recoverable only from the commits that followed them. They are not reconstructed here: a row invented
after the fact is worse than an admitted gap, because it cannot be told apart from one that was
observed.

The rows from `0.3.144` onward were written from the session logs themselves and, from `0.3.152`, from
the merged file the session produces.

## The private network

`0.3.144` was the first session in which two machines met over the overlay rather than over the local
network. Both joined in userspace mode - which needs no TUN device and no administrator rights, and is
the only mode in which NetBird's embedded client offers a socket at all - and MsQuic reached the other
peer through the loopback relay in front of it. The fallback to the local address was exercised in the
same stretch and remains what happens when a machine cannot join, when the other offers no overlay
address, or after thirty seconds.

Log review of that session found what the session itself could not: the version announced on the wire
said `0.3.143` while the ALPN said `0.3.144`. The ALPN is what has to match and it did, so nothing
failed - but the field a person reads when diagnosing a mismatched pair was wrong. `0.3.145` made the
two forms check each other in `ProtocolTests`.

`0.3.146` moved the minting of a session key between proving the password and opening the session, so
that a personal access token never leaves the technician's machine and a setup key exists only for the
session that needs it. `0.3.148` took the network down at the end of a session and confirmed that
NetBird removes the ephemeral peer once it goes away.

That same version corrected a policy written the wrong way round: it allowed the assisted machine to
reach the technician, and the session is opened in the other direction. It had never failed, because
the account-wide `Default` rule NetBird installs in every new account was allowing everything. The
retest with `Default` disabled is the row that proves the one-way policy carries a session on its own -
NetBird's userspace filter keeps connection state, so the returning video needs no rule of its own.

## Direct or relayed, and the first session that needed the overlay

`0.3.152` added the line that says which way the two machines met, and `0.3.153` corrected it to print
a relay address only when the relay is carrying something rather than standing by.

The `0.3.153` session was the first with the assisted machine on a cellular connection. It went
direct through carrier address translation - `host/srflx` seen from the technician, `srflx/prflx` seen
from the assisted machine - and it was also the first session in which falling back to the local
network would have saved nothing: the address the assisted machine would have offered was `172.20.10.3`,
the subnet a telephone hands out, reachable from nowhere else. The congestion controller reduced the
target from 8 Mbit/s to 2 Mbit/s in five steps while the decoded frame rate rose from 4.3 to 14.6 FPS,
which is the trade the design asks for, made for the first time against a link that genuinely could
not keep up.

`path=relayed` has still never been observed on a settled path. The fallback to NetBird's relay is
written and has never run.

## One file for a session

`0.3.154` to `0.3.162` built the transmission of the assisted machine's log to the technician and the
merging of the two into one file. Four of those versions were corrected by reading the file the
feature produces, which is the pattern worth recording:

- `0.3.156` measured the clock offset rather than assuming one. Sorted by the timestamps as written,
  the `0.3.155` session had a credential arriving 1.25 seconds before it was sent, which is worse than
  no file at all because it is believable.
- `0.3.157` moved the merge after the teardown. The `0.3.156` file ended on `Connection closed` and
  omitted this machine's own summary, path, relay counters and key withdrawal.
- `0.3.159` fixed two faults the `0.3.158` file made visible: the file logger read the clock before
  taking its lock, so two threads could reach the file in an order the dates contradicted; and the
  closing flush was queued through the window and ran after the teardown.
- `0.3.161` fixed the silence of `0.3.160`. `TStringList.LoadFromFile` opens with `fmShareDenyWrite`
  and this application's own logger holds that file open for writing many times a second; the read
  raised, and an empty `except` block swallowed it. Reproduced with a probe before it was changed.

The `0.3.161` session produced no merged file either, and that one was not the code: its log stops
mid-teardown, and the tail of it was running while this repository was being built and tested on the
same machine, which starts and stops its own copy of the application and contends for the same
listening port. `0.3.162` was run on an untouched machine and was faultless.

## What the path line was reading

`0.3.163` and `0.3.164` corrected the two moments at which the overlay path was read.

The reading at session ready caught the state before ICE had finished, because NetBird carries a peer
over its relay while it attempts the hole punch: the only `path=relayed` this project had ever recorded
came from that, on a session whose own closing line said direct. The reading at teardown caught the
state after the assisted machine's ephemeral peer had left the account, and reported a session that had
carried nothing at all.

The `0.3.163` session proved both corrections and exposed two further faults. Forty-two identical
`path changed` lines, because the comparison included the byte counters. And a 1406 ms stall of the
user interface, against 297 ms in `0.3.160`: the reading is a call into the embedded client, it was
being made on the drawing thread, and its first call after a join is far slower than the rest. It had
been the largest interface stall in every session since `0.3.152` with nobody looking at where it came
from.

`0.3.164` moved the reading to a background sampler and compared only what describes the path. The
interface stall fell to 125 ms and the maximum display queue from 1234 ms to 47 ms - the display
latency had been the drawing thread being stopped, not the video - and no redundant path line was
written. Both peers ran Windows 11 build 26200 with Schannel and Windows 10 22H2 build 19045 with
OpenSSL, so both certificate branches were exercised.

Not yet exercised: the fall back to the last settled reading at the end of a session, because both
sessions still had a good one; a genuinely relayed path; and two peers both behind carrier address
translation.

`0.3.166` to `0.3.171` were about the second monitor, and three of the five failed. The first failure
was not what it looked like: the tester reported that the monitor order seemed inverted, and the logs
showed nothing of the sort — the selection combo was simply disabled while the machine was listening,
so the choice was never read. `0.3.167` read it only at listen time, so a choice made during a session
applied to the next one. `0.3.168` fixed both. `0.3.170` then found the case nobody had tried:
unplugging the television mid-session left the picture black rather than reporting anything, because
capture fell back to GDI and GDI will read a rectangle that is on no screen. `0.3.171` refuses instead.

`0.3.172` to `0.3.175` were the keyboard, and the sequence is worth keeping. `0.3.172` failed because
widening the key map by hand — the obvious correction — assumed the OEM virtual keys were positional
when Windows assigns them per layout. `0.3.173` passed by asking Windows instead. `0.3.174` then failed
completely, with nothing typeable at all: consuming the key in the handler stopped the character event
from ever firing. `0.3.175` passed with an American assisted machine and an Italian assistant, each
writing with its own layout.

`0.3.176` passed the fault it was built for and carried one of its own. The screen unplugged
mid-session produced a single `[ERROR]` line where there had been four. But the build announced
`0.3.175` on the wire: the version text had been raised and the three numbers the protocol carries had
not. `ProtocolTests` exists to catch exactly that and did not, because the test scripts ran whatever
executables were in the artifacts directory and nothing had rebuilt that one. Two green suites and a
two-machine test went past a mismatch that a full rebuild found in seconds; `test.ps1` builds first now.

`0.3.179` to `0.3.184` were one investigation into why the picture stutters while a window is dragged,
and its shape is worth recording because three of its conclusions were wrong before they were right.
The decode-queue ceiling was found by measurement and corrected; the congestion instrumentation added
next produced no lines at all for a whole session, which was the answer — the receiver had never
reported pressure, and what the telemetry calls "external" is the maximum of the receiver and the
sender's own encoder, read as the receiver for three sessions. The frame-size measurement then gave the
number the argument had lacked: a key frame that does not fit the queue deciding whether the next
captured frame may be encoded. Controlling the key-frame cadence at `0.3.182` produced the clearest
improvement of the sequence, and `0.3.184` showed what it left behind — fewer key frames, each large
enough to cost a bitrate step on its own.

`0.3.183` was run twice with the roles swapped, and that is the test that separated the software from
the hardware: no hitch at all when this machine encoded. The assisted peer is a fanless MacBook running
Windows under Bootcamp, and its hardware encoder stalls 359 to 547 ms on single frames in four
independent sessions.

Not yet exercised, and named rather than left implicit: the encoder stall has not been isolated on that
machine, only correlated with it; the 200 to 250 ms interface gap when the video window is recreated
has not been accounted for; and adaptive resolution has still never fired in any session, because it is
gated behind two congestion levels that have been clear in every one of them.
