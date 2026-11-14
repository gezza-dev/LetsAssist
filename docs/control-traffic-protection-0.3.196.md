# Control traffic under congestion — 0.3.196

The 0.3.195 physical mobile sessions closed after their outstanding PING went
unanswered for 15 seconds, even though some video and peer feedback continued
to arrive. This change protects essential control traffic and adds measurements
to distinguish a queued control message from a missing peer. The observed LAN
display flashes remain unexplained; display diagnostics are included for the
next physical test.

## Sending policy

The application/control QUIC stream is assigned priority 65535 on both peers,
before protocol traffic starts. Video retains its default stream priority.
MsQuic sends higher-priority streams first; see its
[stream parameters](https://github.com/microsoft/msquic/blob/main/docs/Settings.md#stream-parameters)
and [parameter definition](https://github.com/microsoft/msquic/blob/main/src/inc/msquic.h).
The SetParam result is logged, including failure without terminating a session.
Both streams still share a connection and physical path: priority cannot remove
data already sent, bypass connection congestion control, or guarantee delivery.

Diagnostic log batches are admitted only when:

- the transport is connected and not shutting down;
- no control send is outstanding;
- no more than 16 KiB of video are outstanding;
- the complete encoded diagnostic frame is at most 2048 bytes.

The transport checks and reserves admission under its existing lock. Essential
sends do not use this diagnostic admission gate. An optional diagnostic
transport interface is supplied explicitly to the session; the Windows app
and real QUIC integration tests use it. Existing transports without it retain
their original Send behavior.

The GUI offers at most one batch a second, leaving 128 bytes for the timestamp
envelope and protocol framing. It checks admission before removing lines from
the local share queue and retains one bounded refused batch for a later try.
The session also defers logs while its own PING awaits a PONG. Teardown no
longer dumps up to eight batches into the connection. The full local log is
always retained; the existing bounded sharing queue can discard old shared
copies under sustained overload. Merged logs can consequently be less complete
than native logs, especially at session end. Use both peers' native logs when
diagnosing a constrained connection.

This is a bounded mitigation, not a separate stream for each control message.
Already queued diagnostic data cannot be overtaken within the same stream, and
other bulk control messages, such as clipboard content, remain on that stream.
If measurements reveal significant remaining blocking there, that warrants a
separate protocol/stream design change.

## Measurements and heartbeat

Every five seconds during a ready session, `QUIC control` logs pending bytes and
sends, cumulative submitted/completed bytes, continuous busy duration, maximum
completed-send age, peak pending bytes, canceled/failed sends, transport
diagnostic deferrals, and whether stream priority was applied. Snapshots and
send-completion accounting use the transport lock. Busy duration is the time
since the queue last became nonempty; it is not the age of its current oldest
message. Completed bytes exclude cancellation; submitted bytes include attempts
that subsequently fail, which are counted separately. Counters reset with the
connection.

`Heartbeat tx ping`, `Heartbeat rx ping / tx pong`, and `Heartbeat rx pong`
include the nonce and direction. A received PONG logs elapsed time on the local
machine from the original PING attempt, including local queuing and processing.
It is not an isolated network RTT. The existing strict nonce matching and
15-second deadline are preserved. Other traffic does not clear an outstanding
PING, so a lost peer still causes a bounded disconnection.

## Display diagnostics

The indicator window registers for `GUID_SESSION_DISPLAY_STATUS`, recommended
for interactive applications by Microsoft's
[power setting documentation](https://learn.microsoft.com/en-us/windows/win32/power/power-setting-guids).
It records state changes (0 off, 1 on, 2 dimmed), `WM_DISPLAYCHANGE`, DPI/settings
notifications, indicator redraws and hiding. Registration failures are logged;
the registration is released before the window is destroyed. Duplicate power
states and malformed power payload lengths are ignored. Diagnostic exceptions
are contained in the window callback.

There is no new polling timer, keep-awake request, monitor-power command, or
forced redraw. Existing no-op overlay placement and redraw suppression remain.
Notifications report Windows' view of the display: an HDMI/TV-side interruption
that Windows does not observe may still leave no power event. This build adds
evidence for the reported flashes and does not claim to repair their cause.

## Verification

`SessionTests` exercises diagnostic refusal under simulated backpressure,
continued PING/PONG delivery, resumption after drain, refusal while a heartbeat
is pending, and the existing disconnect on missing PONG. Real MsQuic integration
checks priority application on both ends, rejection of oversized diagnostics,
eventual bounded diagnostic delivery, and completed/pending control accounting.

`WindowsOverlayTests` injects synthetic power notifications into the actual
window procedure, checking transitions, duplicate/malformed rejection and
unchanged visibility. Existing tests verify 100 unchanged paired overlay updates
produce no repositioning/painting/caption calls, DPI layout, and 30 lifetimes
without GDI leaks. Synthetic power messages do not power off the physical screen.

For a controlled transport test, build the network tests and run:

```text
python scripts/test-control-congestion.py --thumbprint <local test certificate thumbprint>
```

The standard-library runner binds a UDP proxy to loopback only, serializes each
direction at 1000 kbit/s and adds 150 ms propagation delay each way. It runs the
real authenticated QUIC integration executable with 48 synthetic 16 KiB video
payloads. While video is queued, both peers exchange PING/PONG and diagnostic
admission must refuse traffic. After draining, diagnostic delivery must resume.
The proxy queue and total run duration are bounded; it does not modify Windows
network settings or use external peers. The test-only environment variable
`LETSASSIST_TEST_PROXY_PORT` changes only the integration executable's endpoint.

Initial controlled run passed: both responses in 515/672 ms while 788000 video
bytes remained pending, 937 datagrams forwarded, zero proxy queue drops. This
does not reproduce mobile radio loss, a NetBird relay transition, or guarantee
those response times on the user's hotspot. Full suite and final run evidence
are retained locally under `artifacts/control-protection-tests`.
The final fresh `scripts/test.ps1` run passed without retries, including the
new session, QUIC and display checks, existing video/static-desktop checks,
real codec/GPU paths, and application, capture, input and crypto suites.

## Physical acceptance

Use 0.3.196 on both peers. First repeat LAN movement and at least 90-second
pauses in windowed and full-screen viewing. Note the approximate clock time of
any local GEEKOM/TV flash and whether the image also disappears at the viewer.
Then restart both apps and test the GEEKOM through the iPhone hotspot: initial
session availability, 30–45 seconds of dragging, a 90-second pause and resumed
motion. Collect merged and native logs from both peers.

Review heartbeat response time, control backlog and priority, diagnostic
deferrals, video startup, any disconnection, and display events at the noted
times. Bitrate adaptation, quality refinement, resolution rules and capture
pacing are unchanged from 0.3.195. Physical acceptance is still pending.
