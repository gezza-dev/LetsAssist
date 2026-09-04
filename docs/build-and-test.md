# Build and test LetsAssist 0.3.89

## Supported development environment

- Windows 11 x64 or Windows 10 22H2 build 19045 x64
- Lazarus 4.8 in `C:\lazarus`
- Free Pascal 3.2.2
- Git for Windows
- Visual Studio Build Tools 2022 with MSVC x64 and Windows SDK
- Rust 1.85 or later with Cargo and the `x86_64-pc-windows-msvc` target
- PowerShell 5.1 or later

MsQuic `2.5.8` Schannel and OpenSSL packages are downloaded from the official NuGet feed. Their
versions and SHA-256 checksums are fixed in `dependencies/msquic.lock.json`. Dependency archives,
native binaries, compiled units, certificates, and private keys are excluded from Git.

## Complete build

From the repository root:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build.ps1
```

The command verifies and stages MsQuic, builds the Pascal unit tests and integration test, builds the
independent C ABI oracle, compiles the Lazarus application, and builds the isolated OPAQUE prototype.

Expected runtime files:

```text
artifacts\bin\LetsAssist.exe
artifacts\bin\msquic.dll
artifacts\bin\msquic-openssl.dll
artifacts\bin\letsassist_crypto.dll
artifacts\bin\LetsAssistCryptoCAbiTest.exe
```

## Complete automated test

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\test.ps1
```

This runs `build.ps1` first, so the build step above does not need to be repeated. It does so because
the individual `test-*.ps1` scripts run whatever executables are already in `artifacts\bin` and none of
them compiles: without the build, a green suite says the last build passed, not that the working copy
does. A version bump that changed `LETSASSIST_VERSION` and not `LETSASSIST_VERSION_PATCH` once survived
two such suites and reached a two-machine test, because the executable that checks the two against each
other predated the change. Running the tests without building is still possible by calling the
individual `test-*.ps1` scripts; it now has to be asked for. On this hardware the build adds about
26 seconds to a 78-second run.

The suite verifies:

- protocol framing, partial input, all `0.3.89` message types, invalid magic, and bounded UTF-8
  clipboard validation;
- session negotiation, exact PONG correlation, and missing-heartbeat timeout with a mock transport;
- endpoint normalization and complete real MsQuic collaboration over IPv4 and IPv6 loopback;
- Pascal ABI sizes, MsQuic API v2 loading, and registration lifetime;
- independent C ABI assertions against the official `msquic.h`;
- automatic platform-specific RSA certificate creation and persistent reuse, real MsQuic/Schannel and
  MsQuic/OpenSSL loopback connections, in-memory PKCS#12 credential loading, and automatic Windows
  build/backend selection, including Schannel-to-OpenSSL and OpenSSL-to-Schannel sessions;
- password-authenticated certificate channel binding and transcript mismatch rejection;
- authenticated directional capability negotiation, malformed payload rejection, downgrade rejection,
  and feature gates for unavailable peer functions;
- `HELLO`, `PROTOCOL_VERSION`, `SESSION_CAPABILITIES`, `PING`, `PONG`, and `DISCONNECT` over QUIC;
- OPAQUE authentication over QUIC, including wrong-password rejection;
- deterministic progressive authentication delays, bounded failure counts, successful-authentication
  reset, and rejection of immediate receiver relisten over the real QUIC integration;
- random nine-digit device-ID and eight-character temporary-password generation, validation, and
  persistent identity-file reload/rejection behavior, including exclusion of lowercase `l` from 2,048
  generated password samples;
- 256 distinct temporary-password rotations and best-effort sensitive-string clearing;
- fixed-vocabulary local security audit entries and bounded current/previous file rotation;
- sensitive-clipboard expiry selection, including preservation of newer user clipboard content;
- authenticated local-consent grant and denial over QUIC;
- bidirectional consent-gated clipboard text over the real QUIC control stream without content in
  diagnostics;
- explicit assistant `VIDEO_RECEIVE_READY` coordination before the receiver opens video;
- consent gating, bounded pending bytes, and a dedicated reliable QUIC video stream carrying framed
  configuration, a fragmented 256 KiB H.264 frame, and end of stream without blocking PING/PONG;
- decoder boundary and receiver pipeline handling valid, malformed, fragmented, and premature-close
  video streams without propagating exceptions through MsQuic callbacks;
- Windows Media Foundation software H.264 decoding, NV12-to-BGRA32 conversion, frame validation, and
  a local encode/framing/parse/decode end-to-end pipeline;
- Windows Media Foundation hardware H.264 encoder enumeration and activation by output type, including
  `IMFActivate` ABI, asynchronous-attribute inspection/unlock, shutdown, activation-object release,
  `IMFMediaEventGenerator` discovery, a nonblocking event-queue probe, and a zero-device-safe software
  fallback; the isolated stream-readiness gate configures 1280x720 NV12/H.264 and requires `NeedInput`
  from every enumerated hardware transform, submits a synthetic frame, renegotiates an output stream
  change, and requires nonempty H.264 output plus `DrainComplete`;
- decoder validation of every hardware probe output as a 1280x720 BGRA frame through the production
  Media Foundation decoder;
- reusable event-driven hardware H.264 multi-frame encoding on the capture worker, plus deterministic
  automatic fallback to the software encoder after a primary encoder failure;
- opaque 24-bit Windows cursor composition for every advertised cursor shape on white and black
  backgrounds, preventing monochrome mask operations from corrupting preview alpha;
- durable assisted-screen cursor-overlay painting for every advertised system cursor, including the
  monochrome I-beam, over the transparent color-key surface;
- assisted-screen I-beam contrast, requiring dark cursor pixels for light backgrounds and a light
  outline for dark backgrounds;
- bounded latest-decoded-frame replacement/take semantics and Lazarus preview startup;
- independent C and Pascal ABI checks for the D3D11/DXGI structures and COM slots used;
- Desktop Duplication staging/map capture, RDP-safe GDI capture, and deterministic fallback after
  startup failure, runtime failure, or three consecutive unavailable frames;
- capture-worker fixed/adaptive pacing, interruptible stop, transient-error recovery, and real D3D11
  thread ownership;
- the real-screen capture-to-H.264 pipeline, whose frame-rate expectation follows the backend that
  actually ran: Desktop Duplication is unavailable inside a Remote Desktop session, so the suite can
  be run over RDP and reports `Desktop Duplication unavailable in this session` instead of failing.
  Every pipeline assertion still applies in both cases, and a capture error is still fatal;
- capture-timing assertions sized above the `GetTickCount64` granularity of about 15.6 ms, which is
  what an otherwise idle machine and a Remote Desktop session provide unless some process has raised
  the system timer resolution;
- platform-neutral encoder/pipeline contracts and Windows Media Foundation C/Pascal ABI checks;
- exact 2304x1440-to-1920x1200 Balanced-profile scaling for a high-definition remote window;
- monotonic video-rate sampling for input/output FPS and payload bitrate, including invalid-sample
  rejection;
- normalized process CPU and memory calculation plus live Windows process-counter capture;
- congestion pacing transitions and hysteresis below the hard QUIC backpressure limit;
- adaptive-bitrate reduction/recovery hysteresis, repeatable video configuration framing, and real
  Media Foundation encode/decode continuation after an in-stream bitrate change;
- adaptive-resolution full/reduced/minimum tiers, hysteresis, aligned aspect-preserving scaling,
  configuration sequencing, and recovery key frames;
- content-free video session summaries on sender and receiver shutdown;
- authenticated key-frame request gating, forced unchanged-frame refresh, and encoder restart with
  preserved configuration;
- automatic decoded-frame stall recovery timeout, cooldown, bounded retries, and progress re-arming;
- local BGRA-to-NV12 H.264 encoding, Annex B SPS/PPS, key-frame metadata, drain, and worker ownership;
- real Windows screen capture through adaptive resize, Media Foundation encoding, and `LAV1` framing;
- video wire known vector, fragmented/coalesced parsing, stream state, sequence, and malformed input;
- remote-input record vectors, round trips, field limits, malformed input, and sequence rejection;
- Windows pointer/HID-to-`SendInput` mapping and held-input release through a non-injecting mock sender;
- assisted-screen cursor-overlay coordinate mapping and clean GUI lifetime;
- primary-monitor session-indicator centering and clean GUI lifetime;
- preview letterbox/pillarbox coordinate conversion and authenticated QUIC input delivery/revocation;
- Media Foundation low-latency attributes, acknowledgment-aware MsQuic buffering, raw-capture
  backpressure, and latest-decoded-frame replacement;
- local primary-monitor BGRA dimensions, stride, byte count, timestamps, and cleanup;
- Lazarus GUI startup and clean shutdown;
- isolated OPAQUE correct/wrong-password behavior, shared keys, single-use state, Rust linting and
  zeroization paths;
- the `opaque-ke` `4.0.1` upstream RFC 9807 vectors at the exact pinned source commit.

The GUI startup test creates the same persistent certificate used by the application and verifies that
a second start reuses it. The network test then exercises that certificate through MsQuic/Schannel.

The isolated OPAQUE test executable is separate from the application. `LetsAssist.exe` uses the same
crypto library through its minimal Pascal facade. The first native build downloads Cargo packages; its
RFC-vector test clones the exact upstream commit into the ignored `artifacts\deps` directory. See the
[OPAQUE prototype security notes](security-opaque-prototype.md).

## Local capture probe

Select **Test local capture** while the application is idle, listening, or acting as the receiver in a
ready session. The command runs a dedicated worker for two seconds at 15 FPS. The worker captures
uncompressed frames of the Windows primary monitor using Desktop Duplication, copies each frame to a
CPU-readable D3D11 staging texture, and logs only aggregate metrics, backend, dimensions, and byte
count. Select **Stop capture test** to stop it early. If the preferred backend cannot start or capture,
the same abstraction switches to GDI. The worker owns the backend on its thread, paces acquisition,
attempts bounded recovery, clears every pixel buffer, and releases resources. The command performs no
network operation and writes no image file.

The automated equivalent is:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-capture.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-capture.ps1
```

The isolated video tests do not send or retain encoded data:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-video.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-video.ps1
```

## Manual test on two LAN computers

1. Build LetsAssist and copy `LetsAssist.exe`, `msquic.dll`, `msquic-openssl.dll`, and
   `letsassist_crypto.dll` together to both x64 systems. Windows 10 must be 22H2 build 19045 or later;
   Windows 11 uses the same four-file package.
2. Start LetsAssist on the receiving computer. On first start it automatically creates its local TLS
   certificate and private key in the current Windows user's certificate store. No PowerShell command,
   administrator access, or certificate file is required.
3. Note **Your ID** and **Temporary password**. Communicate the temporary password through a trusted
   out-of-band channel. No certificate value or private key must be copied.
4. Close and reopen the application once: verify that the nine-digit ID remains unchanged and the
   eight-character lowercase alphanumeric password changes and never contains lowercase `l`. Note this
   password as the old value, select **New password**, and verify that the displayed value changes
   immediately. The ID is currently display-only; do not enter it on the assistant. Keep UDP port
   `45820`, select **Start listening**, and verify that **New password** is disabled. Communicate the
   new temporary password through the trusted out-of-band channel. Before a peer connects,
   **Stop listening** must close the listener and return the application to `Idle` without changing
   either displayed value.
5. On the connecting computer, enter the receiver's LAN address, port `45820`, and the old password
   noted before rotation, then select **Connect**. Verify that the assistant rejects it and the
   receiver's **Start listening** button displays a two-second retry countdown. After the countdown,
   start listening and repeat the old password; verify that the second countdown is five seconds. The
   UI must remain responsive throughout and neither peer may reach `Ready`.
6. Start listening again after the countdown. On the connecting computer, enter the receiver's LAN
   address, port `45820`, and actual temporary password, then select **Connect**. Verify that no
   certificate fingerprint field is present.
   Both logs must contain `SESSION_CAPABILITIES` before OPAQUE authentication succeeds.
7. Leave **Test mode: automatically accept authenticated connections** selected. Verify the warning
   `TEST MODE` and that both peers reach `Ready` without pressing **Accept**. Clear the option only when
   manually testing Accept/Reject behavior.
8. Verify that the assistant logs `VIDEO_RECEIVE_READY`, the receiver logs `Screen video started at
   10 FPS`, and the assistant preview displays the receiver's primary screen. Move and scroll a window
   continuously and verify that the preview remains readable, responsive, correctly oriented, and
   proportional while `PING`/`PONG` continues. Let the session run for at least 60 seconds and retain
   the periodic `Video latency` and `Video display queue` lines. Verify that delay does not grow
   continuously, stale-frame counters do not grow steadily, and QUIC pending bytes return toward zero.
9. Open Notepad on the receiver. On the assistant select **Request control**. In test mode the receiver
   grants the authenticated request automatically. Move and click inside the remote preview, then type
   a short harmless test string. Verify pointer, buttons, wheel, Shift, and Caps Lock on the receiver.
   Select **Disable control** on the receiver and verify immediately that preview input has no effect.
10. Request control again and open Task Manager on the receiver. Verify the receiver logs the Windows
   privilege-boundary warning. Input may be blocked while the elevated window has focus; close Task
   Manager locally and verify that ordinary remote input resumes without another control request.
11. Select **Stop control** on the assistant and verify the same immediate
   revocation. Input is captured only after clicking inside the displayed preview image.
12. Request control again, put LetsAssist behind another ordinary application on either peer, and
   press **Ctrl+Alt+Shift+F12** on that peer. Verify that both peers report `CONTROL_REVOKED`, remote
   input stops immediately, and video, clipboard, and `PING`/`PONG` continue without disconnecting.
13. Put a short text containing an accented character and a line break in the assistant clipboard,
   select **Send clipboard text**, and paste on the receiver to verify an exact match. Repeat from
   receiver to assistant. Verify that logs contain byte counts only and never the transferred text.
14. Repeat the connection and select **Reject** on the receiving computer. Verify that the assistant
   logs `CONSENT_DENIED`, neither peer reaches `Ready`, and both return to `Idle`. An unanswered prompt
   is rejected automatically after 60 seconds.
15. Establish and accept another connection, select **Disconnect** on the assistant, and verify that
   the peer logs `DISCONNECT` before both return to `Idle`. The receiver must not report a frame-sink
   shutdown failure.
16. Start listening once more and make one final incorrect-password attempt. Verify that the countdown
   is back to two seconds, confirming that the earlier successful authentication reset the receiver's
   failure counter.
17. Close both applications and inspect
   `%LOCALAPPDATA%\LetsAssist\security-events-v1.log` on each computer. Verify fixed event names for
   application start/stop, authentication, session readiness, and closure. The receiver must also
   contain listener, password-rotation, and incomplete-authentication events. Confirm that the file
   contains no password, IP address, computer name, clipboard text, or other session content.
18. Restart the receiver and select **Copy ID**; paste into Notepad and verify the formatted nine-digit
   ID. Select **Copy password** and paste once to verify the eight-character value. Wait 60 seconds
   without changing the clipboard and verify that paste produces no password. Copy the password
   again, then copy harmless text from Notepad before 60 seconds elapse; verify after the deadline that
   the harmless text remains. Copy the password again and select **New password**; verify that the old
   copied password is cleared immediately. Finally copy the replacement password, close LetsAssist,
   and verify that paste produces no password.
19. Establish one final session and wait for normal `PING`/`PONG` traffic. On one peer, force-terminate
   only `LetsAssist.exe` (for example from Task Manager). Verify that the surviving peer reports a
   heartbeat or transport disconnection, disables remote control and video, and returns to `Idle`
   within approximately 20 seconds. Verify that it can then listen or connect again normally.
20. If both LAN peers have IPv6 enabled, establish a session using the receiver's IPv6 address in the
   destination field, either bare or enclosed in square brackets, with port `45820` in the separate
   port field. Verify authentication, video, input, heartbeat, and disconnect. Repeat using a hostname
   if the LAN provides working name resolution. The established address family should be visible in
   the connection log without exposing credentials.
21. Verify the flexible destination syntax by connecting once with `IPv4:45820` or
   `hostname:45820` in the destination field. When using IPv6 with an inline port, enter
   `[IPv6-address]:45820`. The inline port must replace the value in the separate UDP-port field and
   the complete collaboration path must behave identically.
22. Leave the receiver desktop visually unchanged for at least ten seconds, then move and resize an
   ordinary window continuously. Verify that the preview remains current and becomes responsive as
   soon as content changes. The receiver telemetry reports duplicate and backpressure drops
   separately. With the GDI backend the duplicate count should increase while static; Desktop
   Duplication can instead report no capture at all, so a zero duplicate count is valid there.
23. Move the pointer locally on the receiver and verify that a remote cursor follows in the assistant
   preview even while the desktop image is otherwise static. Hover over editable text, a hyperlink,
   a window border, and a prohibited target to exercise common I-beam, hand, resize, and no-entry
   shapes. Then request control and move the pointer from the assistant; the same remote cursor must
   follow in the preview and the Windows pointer must also remain visible on the receiver's physical
   screen. Select **Stop control**, request control again, and repeat to verify visibility state is
   acquired and restored cleanly without disrupting the assistant's own local pointer, video,
   heartbeat, or disconnect.
24. While the receiver is ready, cover or minimize its main LetsAssist window. Verify that a small
   top-center banner remains visible on the receiver and reads `LetsAssist session active`. Request
   control and verify that it changes to `LetsAssist remote control active` without blocking clicks
   underneath. Stop control and verify the session text returns. Disconnect and verify that the
   banner disappears. It must never be visible inside the assistant video preview.
25. Leave the receiver desktop unchanged. After at least one second, verify that receiver telemetry
   reports `capture pacing 500 ms (idle)`. Move or resize an ordinary window continuously and verify
   that the next telemetry reports `capture pacing 100 ms (active)`. The preview should begin updating
   within approximately 500 ms of the first activity and must not accumulate delay. Stop activity and
   verify that telemetry returns to the 500 ms idle state. Video, remote input, cursor overlays,
   session indicator, heartbeat, and disconnect must continue to behave as in the preceding tests.
26. Keep the session open for at least three five-second telemetry periods. On the receiver, verify
   `Video rate` reports capture FPS, encoded FPS, and H.264 payload kbit/s. On the assistant, verify it
   reports decoded and displayed FPS. Compare a static interval with continuous window movement: the
   static capture/encoded rates and payload bitrate should be lower, while active motion should raise
   them without an ever-growing display queue or QUIC backlog. No screen content may appear in logs.
27. Repeat active motion for at least 30 seconds. On an uncongested LAN, receiver telemetry should
   report `network pacing clear`, approximately 9-10 capture/encoded FPS, and normally return to zero
   unacknowledged QUIC bytes. Confirm that video remains responsive and no new backpressure drops are
   reported. The elevated/severe transitions are covered deterministically by the automated tests;
   do not intentionally disrupt the LAN or firewall merely to force them. Finish by checking remote
   input, heartbeat, and clean disconnect.
28. Before listening, select each receiver **Video profile** in a separate session. For **Data saver**,
   verify the startup log reports 5 FPS, 750000 bit/s, and a 1024x576 maximum; active telemetry should
   remain near 5 FPS and the announced frame must not exceed that maximum. Repeat with **Balanced**
   (10 FPS, 2000000 bit/s, 1280x720 maximum) and **Quality** (10 FPS, 3000000 bit/s, 1280x720 maximum).
   Compare responsiveness and visible detail during continuous window movement. Actual H.264 bitrate
   may remain below each target. Confirm that profile selection is disabled during the session and
   that preview, remote input, cursor, heartbeat, and disconnect remain correct for all three runs.
29. Establish one **Balanced** session and keep the receiver desktop active for at least 30 seconds.
   On both peers, verify that every five-second telemetry group contains `Process resources: CPU`,
   `working set`, and `private`, with non-negative CPU and non-zero memory values. Confirm that the
   lines contain no screen, input, clipboard, credential, peer-name, or address data. Compare a static
   interval with continuous window movement; CPU may vary by machine, but memory must remain bounded
   rather than growing continuously. Complete the established remote-control, heartbeat, and clean
   disconnect checks.
30. Establish another **Balanced** session for at least 45 seconds and alternate static and active
   desktop periods. On an uncongested LAN, verify that receiver `Video latency` lines keep target
   `2000000 bit/s (0 changes)` and that no spurious `Video bitrate adapted` line appears. If ordinary
   network conditions do cause an adaptation, verify that the log reports only old/new numeric
   targets, congestion level, and dropped-frame count, and that the preview resumes immediately
   without disconnecting. Confirm video, control, cursor, clipboard, heartbeat, and clean disconnect.
   Forced congestion, reduction/recovery hysteresis, repeated configuration framing, and the real
   Media Foundation decoder transition are covered by automated tests; do not disrupt the LAN or
   firewall solely to force a bitrate change.
31. Disconnect normally after at least ten seconds of video. Verify that each peer log contains
   exactly one `Video session summary` and that both durations are nonzero and reasonably aligned.
   The receiver summary must include captured/encoded counts, payload, latency, queue, drops, and
   bitrate changes; the assistant summary must include decoded/displayed counts, display queue, and
   stale replacements. Confirm that no second all-zero summary appears after `Idle`, and that both
   summaries contain diagnostics only with no address, password, peer name, screen, input, or
   clipboard data.
32. During a second session with a static desktop, select **Request key frame** on the assistant.
   Confirm `VIDEO_KEYFRAME_REQUEST` on both peers, `Fresh H.264 key frame scheduled` on the receiver,
   uninterrupted preview, input, and heartbeat, then disconnect. The receiver summary must report
   at least `key-frame requests/refreshes 1/1`.
33. Start a fresh session and leave the receiver desktop static for at least 15 seconds. The regular
   two-second refresh must keep the watchdog satisfied, so neither peer should log an automatic
   recovery request. Then interrupt the active network path for approximately 7-8 seconds and restore
   it before the 15-second heartbeat timeout. Confirm that the assistant logs `Automatic video
   recovery requested`, both peers log `VIDEO_KEYFRAME_REQUEST`, the receiver schedules a fresh key
   frame, and preview/input/heartbeat recover without reconnecting. Disconnect normally; the assistant
   summary must report at least one automatic request and the receiver request/refresh counts must
   match. If the network adapter cannot be interrupted safely, retain both peer logs and report that
   this recovery branch was not manually exercised.
34. Start a Balanced session and exercise static and moving desktop content for at least 30 seconds.
   On an uncongested LAN, receiver telemetry should remain at the source-limited profile resolution
   with `0 changes`; no `Video resolution limit adapted` entry is expected. Confirm readable preview,
   correct aspect ratio, remote input coordinates, cursor, clipboard, heartbeat, manual key-frame
   request, and clean disconnect. The sender summary must include `resolution changes 0`. Forced tier
   transitions, hysteresis, and configuration ordering are covered by automated tests; do not disrupt
   the LAN solely to force a resolution reduction.
35. On the receiver, select the primary monitor before **Start listening** and establish a Balanced
   session. Confirm the assistant preview, pointer position, clicks, wheel, keyboard, cursor overlay,
   clipboard, heartbeat, and clean disconnect. If the receiver has a second attached display, repeat
   with that monitor, preferably including one positioned left of or above the primary display.
   Confirm that only the selected display is shown and that moving and clicking across all four
   preview edges targets the corresponding display edges. The monitor selector must remain disabled
   while listening and during the session. Retain both peer logs; they must identify the selected
   dimensions and coordinates without containing shared content.
36. On both peers, set Windows display scaling to the normal configured value; at least one peer should
   use 125% or 150% if that is safely available. Start `0.3.40` and confirm that the GUI text and
   controls are neither blurred nor clipped. Establish a Balanced session and verify full-edge mouse
   targeting, clicks, cursor alignment, correct preview aspect ratio, keyboard, clipboard, heartbeat,
   and clean disconnect. If changing scale would disrupt an active Remote Desktop setup, do not change
   it solely for this test: record the existing scale and exercise the complete regression there.
37. Start `0.3.41` on both peers and inspect the first diagnostic lines. Each process must report
   `Media Foundation hardware H.264 capability` followed by a nonzero encoder count, `none detected`,
   or an explicit discovery error; it must then state that the software path/fallback is selected. Establish
   a Balanced session, confirm preview, input, cursor, heartbeat, manual key-frame refresh, and clean
   disconnect. The receiver must still log the Media Foundation **software** H.264 encoder. Retain
   both logs. This test validates capability discovery and regression safety; hardware encoding is
   deliberately not activated in this increment.
38. Start `0.3.42`, establish a Balanced session, and enable remote control. Move the pointer between
   an empty desktop area, ordinary window chrome, links, resize borders, and the text areas of Notepad,
   Explorer, and the LetsAssist log. Confirm that the arrow, hand, resize cursors, and especially the
   I-beam remain visible in the assistant preview without any gray or solid bounding rectangle. Stop
   control and move the physical receiver mouse over the same text area; the I-beam must remain clean.
   Confirm preview, input, heartbeat, clipboard, manual key-frame refresh, and clean disconnect, then
   retain both logs and one screenshot showing the I-beam over a light text area.
39. Start `0.3.43`, establish a Balanced session, and enable remote control. From the assistant,
   move the pointer between an empty desktop area, a browser link, and editable text in Notepad. On
   the assisted monitor, confirm that the arrow, hand, and especially the vertical I-beam all remain
   visible while moving and while stationary. Confirm that the assistant preview still shows the
   same shapes without a gray rectangle. Stop control and verify that the assisted-screen overlay
   disappears immediately, then confirm keyboard, clipboard, heartbeat, manual key-frame refresh,
   and clean disconnect. Retain both logs and a photo or screenshot of the assisted monitor with the
   I-beam visible.
40. Start `0.3.44` and repeat the I-beam test in both a light text editor such as Notepad and a dark
   text surface. On the assisted monitor, confirm that the cursor has a dark center on the light
   surface and a thin light outline on the dark surface, remains visible while stationary, and does
   not create a rectangle in the assistant preview. Confirm arrow, hand, input, clipboard, heartbeat,
   manual key-frame refresh, control revocation, and clean disconnect. Retain both logs and one image
   showing the assisted-screen I-beam over Notepad.
41. Start `0.3.52` with the physical x64 PC as the assisted sender and the Windows ARM VM as the
   assistant. Establish a Balanced session, request control, move windows and type for at least two
   minutes, request one manual key frame, revoke control, and disconnect. The sender log must report
   `ICodecAPI low-latency applied`; it may report real-time or B-frame properties as either applied or
   unsupported. If two consecutive hardware encode calls exceed 750 ms, it must clearly report the
   automatic software fallback. Retain both logs. When hardware remains active, the sender summary
   should no longer contain repeated encode latencies around two seconds and the preview should remain
   interactively responsive.
42. Start `0.3.53` on the Windows 10 and Windows 11 peers and establish a Balanced session in each
   direction. The assistant must automatically open the dedicated remote-assistance window after the
   first decoded frame. Resize it through wide, tall, maximized, and restored layouts and verify that
   edge clicks and pointer movement remain aligned with the assisted monitor. Request control and
   confirm that only one pointer is visible over the remote image, while the ordinary local pointer
   remains visible over black margins and the toolbar. Press F13/F11 to enter and leave full screen; while
   full screen, Escape must return to the windowed layout without affecting the assisted application.
   Close the remote window, verify that keyboard input is no longer forwarded, and double-click the
   diagnostic preview to reopen it. Finally stop control, request one key frame, disconnect, and retain
   both logs. Repeat the control, cursor, full-screen, close, and reopen checks in the opposite peer
   direction.
43. Start `0.3.54` on the Windows 10 and Windows 11 peers with **Test mode** enabled on both. Use a
   2304x1440 assisted desktop and establish a Balanced session. The assistant log must report the
   automatic control request and grant; the dedicated window must open with **Stop control**, and
   mouse and keyboard input must work immediately without closing it. The sender must announce a
   1920x1200 maximum, 5000000 bit/s Balanced profile and the first video configuration should be
   1920x1200 unless genuine congestion has already caused an adaptation. Compare text and icons in
   windowed, maximized, and F13/F11 full-screen layouts: resizing may scale the picture but must not fall
   back permanently to the former 1152x720 source. Select **Stop control**, verify that the same button
   becomes **Request control**, and request control again inside the dedicated window. Retain both logs
   and note hardware-encoder latency, achieved FPS, and any bitrate or resolution adaptation. Repeat
   the essential connect/control/display/disconnect path in the opposite peer direction.
44. Start `0.3.89` on the same physical Windows 10 and Windows 11 peers with **Quality** selected on
   the receiver. Confirm that a 2304x1440 source remains at native aligned resolution while the network
   and receiver are clear. Introduce sustained receiver load or transport congestion and confirm that
   the sender logs `VIDEO_RECEIVER_FEEDBACK` and reduces bitrate before resolution. Move the pointer on
   both peers while the remote window is active: exactly one cursor must be visible over the remote
   image, its size must match the assisted peer's standard cursor, and toolbar and letterbox areas must
   retain the local cursor. After clicking inside the remote image, move continuously across it: the
   native cursor must move at the same speed as it does outside the window, exactly one cursor must
   remain visible, and the assistant log must contain
   `Native local cursor presentation active inside the remote image`. Verify that 16:9, 16:10, and another
   available monitor shape are fitted
   without stretching in windowed, maximized, and F13/F11 modes. Repeat in both directions and move a large
   Notepad or Explorer window continuously for at least 20 seconds. The sender should log an adaptive
   24 FPS peak and 10 FPS idle polling. Confirm that sustained motion can rise materially above the
   former 8-9 FPS ceiling, that a static desktop transmits no duplicate frames, and that genuine
   sender, network, or receiver pressure caps capture near 15 or 10 FPS instead of building latency.
   The remote window must remain responsive, must not visibly clear or flash every two seconds, and
   must keep showing recent rather than increasingly stale motion. Verify cursor shapes, text input,
   F13/F11, resize, Stop/Request control, one manual key-frame request, and disconnect. Retain both logs;
   the sender log must identify `D3D11 BGRA-to-NV12 DXGI input` in the active encoder name (or an
   explicit CPU conversion fallback reason). Its summary should show a materially higher useful frame
   rate or an explicit automatic software fallback, bounded QUIC pending bytes, and no periodic
   unchanged-frame refreshes.
45. While the assisted desktop is completely static, toggle the assistant window between windowed and
   F13/F11 full-screen mode at least ten times. The last remote image must be recomposed immediately without
   a multi-second black interval. The assistant log must report
   `Assistant presentation resized from cached GPU frame` with bounded resize times. Also repeat the
   initial connection several times; if a hardware encoder produces no startup packet, the assisted
   log must report that software fallback was requested without disconnecting, followed by the normal
   first-packet message or an explicit fallback failure after the five-second grace period.
46. For `0.3.68`, repeat at least 20 seconds of continuous window motion and confirm that the assistant
   logs `Windows Media Foundation H.264 DXVA/D3D11 decoder` followed by
   `Assistant presentation: direct D3D11 decoded surface`. Compare each five-second decoded/displayed
   FPS sample with `0.3.67`; displayed FPS should track decoded FPS materially more closely and stale
   replacements should fall. If either D3D11 stage is unavailable, retain the explicit fallback reason
   from the assistant log. Recheck several window/F13 transitions because the presenter now retains the
   decoded GPU surface rather than an uploaded BGRA texture.
47. For `0.3.89`, confirm that hardware decoding engages. The assistant log must report
   `Assistant video decoder: Windows Media Foundation H.264 DXVA/D3D11 decoder`. If it instead reports
   `CPU decoder (D3D11 fallback: ...)`, retain the stated reason: the software path still has to decode
   and display frames normally, without zero decoded frames or repeated six-second recovery requests,
   but the receiver-starvation pacing described in step 50 becomes the relevant safeguard. In
   `Assistant decode worker`, the decode EWMA should be a few milliseconds rather than tens, and
   overflow drops, skipped packets, and key-frame requests should all stay at zero.
48. For `0.3.89`, use the normal physical-console to physical-console configuration and move an
   Explorer window continuously for at least 30 seconds. The assistant log must report
   `Assistant presenter worker` with increasing queued and presented counters. Compare actual
   presented FPS with decoded FPS; the gap and the periodic perceived slowdowns should be materially
   lower than in `0.3.76`. Presenter queue age must remain bounded and mailbox replacements may rise
   briefly under load without an increasing delay. `Video decoder mirror` replacements may be high,
   but must not reduce sender quality by themselves. Repeat at least ten window/F13 transitions and
   verify that input, cursor movement, and toolbar interaction remain responsive while the worker is
   presenting. Every recreated target must log `Assistant presenter rebound` and must not produce a
   persistent GDI fallback or a new bitrate reduction in that transition sample. Retain both peer
   logs, including the video-processor and DXGI `Present` maxima.
49. For `0.3.89`, repeat continuous window motion for at least 60 seconds. In the assisted log retain
   every one-second `Video flow` line. Short pending-byte spikes must not immediately change the
   congestion level or jump pacing between fixed rates; current pacing should approach its target one
   millisecond at a time. Compare submitted/completed KiB and estimated queue delay around every
   visible slowdown. Bitrate changes must be separated by at least 20 seconds, and recovery must not
   occur until six consecutive healthy five-second samples have been observed. Repeat ten F13/window
   transitions and confirm that the quality and cursor behavior validated in `0.3.78` are unchanged.
50. For `0.3.89`, move a window continuously for 60 to 90 seconds and check the assisted summary. Capture
   pacing must stay at 42 or 46 ms for nearly every sample; `key-frame requests` and `bitrate changes`
   should report `encoder rebuilds 0`, because both are now applied in place through `ICodecAPI`. Stale
   encoder replacements should stay in single or low double digits. Compare frames encoded on the
   assisted side with frames decoded on the assistant side: the two should be within a few frames of
   each other. Application PING/PONG round trips must stay in the tens of milliseconds; a round trip
   growing into hundreds of milliseconds means the receive path is blocking again. If the assistant
   falls back to software decoding, confirm instead that `receiver-starved pacing TRUE` appears in the
   assisted log and that capture backs off to 75 ms rather than losing frames continuously.

51. For `0.3.89`, verify the two teardown and stall fixes, which need the assistant in a **Remote
   Desktop** session because that is the configuration that produced both symptoms.

   First the teardown race. Run a normal session and disconnect from the assistant. The assisted log
   must contain no `ERROR` line at all; in particular neither `Frame sink failed` nor
   `Frame sink shutdown failed` may mention `QUIC video stream is not open`. Those two lines closed
   every 0.3.8x session before this version. A genuine send failure is still fatal, so an `ERROR`
   here means a real fault rather than the old noise.

   Then the presentation floor. With the assistant in RDP, recreate the video window (toggle F13/F11, or
   detach and reattach the remote view) and keep dragging a window for at least 20 seconds
   afterwards. In the assistant log compare `latency waits timed out` with the `displayed` rate: the
   counter is expected to grow while the swap chain stalls, and the picture is expected to keep
   moving throughout. During the stall `displayed` should now hold around 10 FPS rather than the
   4-7 FPS of 0.3.87, and must return to roughly the decoded rate once retirement resumes.
   `presented` must never stop advancing between two samples; if it does, the bounded wait is not
   the whole story and the `Assistant presentation is stalled` warning will say so.

52. For `0.3.89`, reproduce the receiver starvation deliberately. With the
   assistant connected, drag a window on the assisted desktop against the **top
   edge of the screen and hold the left button down**, so the Windows snap
   preview stays armed: the full-screen overlay is what doubles the encoded
   payload. Hold it for 15 to 20 seconds.

   In the assisted log the sender must now react. `receiver-starved pacing`
   must read `True` for at least one sample, or `capture pacing` must rise
   above its normal 42-46 ms, or `bitrate dynamic` must become non-zero. In
   0.3.88 all three stayed inert through fourteen seconds of a dead decoder,
   and that is the regression this step exists to catch.

   In the assistant log, `key-frame requests` must stay well below the 15-in-9
   seconds of 0.3.88 for a comparable episode. Frames may still be dropped —
   the snap overlay is genuinely expensive — but the picture must recover
   without waiting for the six-second automatic recovery.

   Record the working set before and after. It rose 86 MB and did not return in
   0.3.88; whether that repeats is an open question, not a known defect.

   **The overlay on its own is not enough.** The 0.3.89 run did exactly the
   above and stayed healthy throughout — same class of payload spike, zero
   overflow drops, zero key-frame requests. The variable it did not reproduce
   was the video window being recreated: 0.3.88 rebound the presenter four
   times and the collapse began eight seconds after the first, 0.3.89 never
   rebound it at all. So to reach the starvation this step is meant to
   provoke, **recreate the assistant's video window while the load is on** —
   toggle F13/F11, or detach and reattach the remote view, two or three times
   during the drag — and watch `target rebinds` climb in the assistant log.

   Run it both ways if you can, once with rebinds and once without, since the
   two have never yet been varied independently.

53. For `0.3.109`, capture the scaling measurement. Connect, then in the
   assistant log collect the `Assistant scaling:` line **in the windowed state
   and again in full screen** — the same drag in both, at least two five-second
   samples each. The line reads:

   ```
   Assistant scaling: 2304x1440 -> 944x561 (0.1 x output pixels),
     video processor 0 ms = 0.0 ms per output megapixel,
     adapter Intel(R) UHD Graphics
   ```

   The number that decides the next fix is **ms per output megapixel**. If it
   holds roughly steady between windowed and full screen, the blit is simply
   being asked for more pixels and the answer is to bound the output size. If
   it jumps by a large factor, the path stopped being hardware accelerated
   above some threshold and the answer is a different scaling route
   altogether — those are different fixes, so do not skip the windowed
   samples.

   Note the adapter name too. `Intel(R) UHD Graphics` in a Remote Desktop
   session means a real GPU is present, which makes lost acceleration more
   interesting than absent hardware.

   From `0.3.109` the output is capped at the source resolution, so a
   full-screen line should now read `2304x1440 -> 2304x1389` rather than
   `-> 4040x2436`, and the blit time should fall from the 250 ms measured in
   0.3.91 to the windowed order of magnitude. The windowed line must be
   unchanged: if a windowed drag has become worse, the cap is firing where it
   should not.

54. For `0.3.109`, check that the frame-latency object is doing the pacing and
   nothing else is.

   **Console first.** `latency waits timed out` must stay at `0` for the whole
   session. On a healthy display the object always signals, so any timeout at
   all means presentation is being forced through a bound that should never be
   reached.

   **Then Remote Desktop, full screen.** Drag continuously for 30 seconds or
   more. The picture should now run at whatever the session can genuinely
   sustain rather than at a throttled rate: compare `displayed` against
   `decoded` and expect them much closer than the 1414 of 3073 that 0.3.97
   produced. `latency waits timed out` should stay low — one every few seconds
   at most, since it is now a one-second liveness bound rather than a policy.

   The counters to watch for regression are the decoder's: `overflow drops`
   and `key-frame requests` must not return to the 52 and 15 of 0.3.92. If
   they do, waiting on the object is not keeping the blit off the shared
   device after all, and the next thing to try is giving the presenter its own
   D3D11 device so a slow display cannot stall decoding at all.

If Windows Firewall blocks the listener, an administrator may add a rule scoped to the executable and
private networks. The application does not change firewall policy automatically:

```powershell
New-NetFirewallRule `
  -DisplayName 'LetsAssist 0.3.89 QUIC development' `
  -Direction Inbound `
  -Action Allow `
  -Protocol UDP `
  -LocalPort 45820 `
  -Profile Private `
  -Program 'C:\full\path\to\LetsAssist.exe'
```

Remove that development rule when it is no longer needed:

```powershell
Remove-NetFirewallRule -DisplayName 'LetsAssist 0.3.89 QUIC development'
```

## Current limitations

- Windows x64 only; IPv4, IPv6, and hostname resolution are supported by the LAN transport.
- One active connection per process.
- The certificate and non-exportable private key are generated automatically and scoped to the current
  Windows user. Its SHA-256 fingerprint is bound to OPAQUE authentication instead of being entered by
  the user. Globally claimed identity and rendezvous binding are not implemented yet.
- The nine-digit device ID is locally generated and persistent, but not yet globally claimed or
  routable. A rare collision must be resolved by the future rendezvous. The eight-character 35-symbol
  password has about 41 bits of search space. Internet exposure requires strict attempt throttling and
  abuse controls. Test mode also accepts authenticated connections automatically, so this baseline is
  not suitable for a public release or an Internet-exposed listener.
- Screen video captures one receiver-selected monitor and uses hardware-preferred H.264 with preserved
  aspect ratio. Hardware encoders must accept explicit low-latency configuration and remain subject to
  automatic failure and latency fallback to the software encoder. The
  receiver can select fixed Quality, Balanced, or Data-saver resolution/FPS/bitrate targets before
  listening; activity and congestion can reduce the active capture rate down to 2 FPS. Sustained
  congestion also reduces the selected target bitrate and resolution with bounded recovery; simultaneous
  multi-monitor composition and switching during a session remain future work. The local capture probe never sends
  pixels.
- Remote input currently uses the reliable ordered control stream, targets the selected monitor, and
  supports a bounded HID keyboard subset. UAC/secure desktop, layouts, simultaneous multi-monitor input, horizontal
  wheel remain future work. **Ctrl+Alt+Shift+F12** is a process-global emergency control stop while
  LetsAssist is running. Because the test executable is not elevated,
  Windows UIPI can block its input while an elevated application such as Task Manager has focus; the
  permission remains active and ordinary input resumes after leaving the elevated window.
- Clipboard transfer is explicit, text-only UTF-8, limited to 16 KiB, and uses the reliable ordered
  control stream. There is no automatic synchronization, image/custom format support, or history.
- The local security audit retains at most one 256 KiB previous file. It records fixed event names and
  local timestamps only; there is no viewer, export workflow, signing, or tamper protection yet.
- Copied passwords are cleared from the active clipboard after 60 seconds only if unchanged. Windows
  clipboard history, cloud synchronization, and copies retained by other applications remain outside
  LetsAssist's control; users should share passwords through a trusted channel.
- No audio, file, VPN, relay, or rendezvous traffic.
- No installer, code signing, release automation, or automatic firewall changes.
