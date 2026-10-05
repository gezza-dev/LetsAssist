# LetsAssist

The current build is **0.6.0**, based on the validated 0.5.5 baseline, including shared file transfer,
administrator restart, the compact elevation banner and updated password dialog.
It also includes the flat remote toolbar, optional desktop wallpaper hiding,
live video quality selection, Light/Dark/Follow system themes, redesigned Settings
and two status LEDs: rendezvous availability on the left and local LetsAssist peer
availability on the right, each green or red.
The home controls are positioned higher, and Settings scrollbars match the page
background while retaining the system thumb colors, without a duplicate native bar.
Display settings > Session monitor optionally shows displayed FPS, measured video
bitrate in Mbps, codec, NetBird path, rendezvous service and both peers' proxy status.
The monitor is translucent and draggable within the remote desktop, with a saved
visibility preference.
General sections follow the screen sharing, theme and connection order.
Screen sharing includes optional temporary grayscale font smoothing on the
assisted Windows desktop, enabled by default, with restoration when sharing ends.
Network authentication uses two radio buttons.
The dedicated Proxy page supports manual HTTP, HTTPS and SOCKS5, and Windows
system proxy settings including PAC/WPAD. Proxy changes apply on Save without
restarting the app, once sessions and pending transfers have finished.
System proxy credentials are separate from Manual credentials and bound to the
detected proxy; passwords use Windows DPAPI protection.
Manual HTTP, HTTPS and SOCKS5 configurations are remembered independently.
In Direct mode, numeric IDs are first resolved on the local IPv4 subnet using signed UDP discovery, allowing local connections without Internet access. Session monitor identifies these connections as LAN. Public rendezvous uses Nostr by default and ntfy as a backup, without Cloudflare
tunnels or a project rendezvous server. Both peers need 0.6.0 and the new 12-digit
ID; the one-time password still authenticates the session.
The [0.6.0 candidate notes](docs/release-0.6.0.md) describe the Universal update,
including native macOS capture and Metal rendering. See
the [video policy](docs/macos-video-policy.md) and
[validation requirements](docs/macos-universal-validation.md).
The [0.5.5 release notes](docs/release-0.5.5.md) describe the previous baseline.
The maintained Lazarus project is `src/gui/LetsAssist.lpi`. Layouts use standard
LCL `.lfm` resources, with no custom IDE package required.

Open **File transfer** from the remote desktop toolbar. One window runs on the
assisted computer, so both users see the same selection, queue and progress.
It supports bidirectional multi-file copying, automatic destination refresh,
file-size columns and numbered copies when names collide. See the
[file-transfer release notes](docs/file-transfer-0.4.5.md).

The Windows runtime is `artifacts/bin/LetsAssist.exe`, with DLLs beside it and in
`ffmpeg/`. Distribution files are `artifacts/LetsAssist-0.6.0.zip` (including sources
and licenses) and `artifacts/LetsAssist-0.6.0-portable.exe` (self-extracting runtime).
Use **0.6.0 on both peers**: ALPN is version-specific. Build with
`scripts/package-release.ps1 -ReuseValidatedCodec` when validated codec artifacts
are available locally. Native macOS ARM64 and x86_64 builds are available on
`macos-apple-universal`; Windows regression and physical macOS validation remain
required before promotion. AMD/NVIDIA hardware validation and native Linux builds
remain pending.

Earlier release notes: [GUI](docs/gui-0.4.0.md),
[logging/settings](docs/log-settings-0.4.2.md),
[administrator restart](docs/admin-restart-0.4.3.md),
[banner layout](docs/banner-layout-0.4.4.md).
The descriptions below document the project's development history.

LetsAssist is a modular remote-assistance project written primarily in Object Pascal with Lazarus and
Free Pascal.

The current private development baseline supports Windows 10 22H2 build 19045 x64 and Windows 11 x64.
Most of what follows describes the `0.3.89` baseline and its direct LAN communication; from `0.3.144`
a session can also be made between two machines that share no network, over a private NetBird overlay
introduced by a Cloudflare rendezvous, which is described further down. The same `LetsAssist.exe` can
listen for or initiate a connection. It selects the pinned MsQuic/OpenSSL backend on Windows 10 and
MsQuic/Schannel on Windows 11, while retaining automatic local certificates, password-authenticated
TLS channel binding, and the transport-independent LetsAssist application protocol. A persistent
nine-digit local device ID is displayed separately from an eight-character temporary password
generated from lowercase letters and digits without the ambiguous lowercase `l`; only the password
authenticates the peers with OPAQUE. During development, the visible test-mode option automatically
accepts a successfully authenticated request and requests remote control as soon as the assistant
reaches `Ready`; clearing it restores the explicit consent and control-request steps.

The receiver applies a process-local progressive delay after an authentication handshake ends before
OPAQUE verification completes. Consecutive incomplete attempts delay listener restart by 2, 5, 15,
30, and at most 60 seconds. A completed authentication resets the counter. The GUI displays the
remaining delay without blocking its event loop.

Once a session is ready, each endpoint permits only one outstanding heartbeat. A matching `PONG`
clears it; if no response arrives within 15 seconds, LetsAssist disables remote control and closes the
unresponsive connection instead of leaving a stale session active.

The MsQuic listener and connector are dual-stack. The destination field accepts IPv4, IPv6 (bare or
bracketed), and hostnames. IPv4 and hostname destinations can append `:port`; IPv6 destinations use
`[address]:port` when overriding the separate UDP-port field. Address resolution and path selection
remain inside MsQuic rather than the application protocol.

While the session is idle, the receiver can select **New password** to replace the temporary password
without restarting LetsAssist. The replacement is guaranteed to differ from the displayed value; the
old value is invalid immediately and application-owned secret strings are cleared on a best-effort
basis. Rotation does not reset an active authentication delay.

The main window has two pages and one of them is up at a time. The home page carries what a session
needs and nothing else: this machine's number and password on the left under **Receive**, a field for
the other machine's number or address on the right under **Connect to**, and a status line along the
bottom that says what the application is doing. The **Settings** button in the header turns into
**Back** and opens the second page, which has three of its own: a general page, a network page for the
NetBird credentials, and diagnostics. The general page carries the choices a person makes - which
screen to share, how much of the connection to spend on the picture, and, while this is being built,
whether to answer for the assisted user - and is where Settings opens. Diagnostics holds the log and
nothing else. The remaining controls that were once on the main window are hidden rather than removed,
because code still reads and drives them. Settings are a page and not a window of their own, because a
window has to be placed, raised and closed, and while it was up there were two LetsAssist windows on
screen for somebody who had opened one.

The window is painted in a dark scheme from one unit, `LetsAssistTheme`. Windows draws a themed
button, a check box's own caption and a drop-down list itself and ignores the colour it is given: the
caption is a label beside the box now and the drop-down is owner-drawn, but the buttons keep the shade
the system paints them.

Every string the interface shows is a `resourcestring` in one unit, extracted to a `.po` through
`rstconv`. The interface is English only until resource files for other languages exist.

The receiver area has explicit **Copy ID** and **Copy password** actions. A copied temporary password
is cleared from the active Windows clipboard after 60 seconds only if both its Unicode text and Windows
sequence number are unchanged. Newer clipboard content is never removed. Rotation and normal
application shutdown apply the same guarded clear immediately.

A bounded local security audit records only fixed event names for application lifetime, password
rotation, listener start, authentication outcome, session readiness, and session closure. It never
accepts arbitrary session details. The current and previous files are limited to 256 KiB each under
`%LOCALAPPDATA%\LetsAssist` and contain no passwords, peer addresses, names, or shared content.

The application contains a selectable-monitor capture worker. Before listening, the receiver chooses
one attached monitor; capture, cursor coordinates, the local remote-pointer overlay, and absolute
remote mouse input remain aligned to that display, including monitors with negative desktop
coordinates. It prefers the
Windows Desktop Duplication API through a minimal Pascal D3D11/DXGI binding and falls back to GDI if
initialization fails or frames remain unavailable. One failure is not fallen back from: if the chosen
rectangle is no longer the bounds of any attached screen, capture refuses rather than letting GDI read
a vanished screen out of the desktop and return black. The session ends with one logged reason saying
which screen went and what was decided; falling back to a different screen instead was considered and
refused, because somebody who chose to share one screen must not find another one shared because a
cable came loose. Remote Desktop sessions use GDI directly to avoid
DXGI/RDP display-driver interactions. **Test local capture** runs an isolated two-second probe at a paced
15 FPS, reports local metrics, and explicitly zeroes every BGRA frame.

The Windows executable embeds a Per-Monitor V2 DPI-awareness manifest. Lazarus therefore receives
physical monitor geometry consistently with DXGI, GDI, cursor APIs, and `SendInput`, while the LCL
continues to scale the GUI for the monitor on which its window is displayed.

The automated local video prototype feeds synthetic BGRA frames through the platform-neutral encoder
boundary into the Windows Media Foundation software H.264 encoder. It verifies NV12 conversion,
timestamped frame packets, a key frame, and Annex B SPS/PPS data.

A transport-independent video wire format now frames configuration, H.264 frames, key-frame flags,
timestamps, monotonic sequence numbers, and end of stream. Its incremental parser is tested against
fragmented, coalesced, malformed, oversized, and out-of-order input. A separate reliable QUIC stream
can now carry video bytes only after authentication and explicit receiver consent. Its automated
loopback test transfers framed configuration, a fragmented 256 KiB H.264 frame, and end of stream
while control PING/PONG remains responsive. A transport-neutral receive pipeline validates and maps
those messages to an isolated decoder interface. The Windows implementation prefers Media Foundation
DXVA/D3D11 decoding and keeps its NV12 output on the GPU through the bounded latest-frame slot. The
assistant's video processor consumes that decoded texture directly and presents it through a DXGI
swap chain; CPU BGRA materialization remains the compatibility fallback. Decoded output is rendered
by the Lazarus GUI in a proportional remote-screen preview. After authenticated local consent, the assistant announces video
readiness and the receiver automatically captures, encodes, frames, and sends its selected screen.
Before listening, the receiver can select Quality (2560x1440 maximum, 10 FPS, 8 Mbit/s target), Balanced
(1920x1200 maximum, 10 FPS, 5 Mbit/s target), or Data saver (1280x720 maximum, 5 FPS, 2 Mbit/s target).
Quality is the default for LAN assistance. After one second without a desktop change, capture falls to 2 FPS and returns
to the selected active rate on the first changed capture. Pixels and encoded payloads are never logged
or saved.

Implemented protocol messages:

- `HELLO`
- `PROTOCOL_VERSION`
- `PING`
- `PONG`
- `DISCONNECT`
- `AUTH_NONCE`
- `OPAQUE_CREDENTIAL_REQUEST`
- `OPAQUE_CREDENTIAL_RESPONSE`
- `OPAQUE_CREDENTIAL_FINALIZATION`
- `AUTHENTICATION_SUCCESS`
- `CONSENT_REQUEST`
- `CONSENT_GRANTED`
- `CONSENT_DENIED`
- `VIDEO_RECEIVE_READY`
- `CONTROL_REQUEST`
- `CONTROL_GRANTED`
- `CONTROL_DENIED`
- `CONTROL_REVOKED`
- `REMOTE_INPUT_EVENT`
- `CLIPBOARD_TEXT`
- `SESSION_CAPABILITIES`
- `REMOTE_CURSOR_STATE`
- `VIDEO_KEYFRAME_REQUEST`
- `VIDEO_RECEIVER_FEEDBACK`
- `LOG_LINES`

Static desktop frames are filtered before encoding and QUIC backpressure. A byte-exact comparison
avoids spending bandwidth on unchanged GDI captures. Version `0.3.55` removed the former periodic
two-second retransmission of an identical full frame; authenticated explicit and watchdog key-frame
requests remain the recovery mechanism. Desktop Duplication can already report an unchanged desktop
as no frame, so its duplicate counter may remain zero. Capture pacing independently changes between 100 ms
while active and 500 ms while idle, and the receiver telemetry reports the current state.
Five-second monotonic samples also report capture and encoded frame rates plus the actual H.264
payload bitrate. The assistant reports decoded and displayed frame rates from the same bounded sample
model and returns authenticated video feedback to the receiver. The sender combines that presentation
feedback with QUIC congestion and adapts bitrate first. A few replaced display frames no longer count
as congestion by themselves; resolution can fall only when severe network and assistant backlog are
present together. This keeps static or lightly changing Quality sessions at the source dimensions.
When an emergency downscale is necessary, a bilinear filter replaces the former nearest-neighbour
resampler and retains the source aspect ratio. Reconfiguration happens between frames on the existing
video stream and recovery remains one tier at a time.
The assistant can also request a fresh H.264 key frame over the authenticated control stream. The
receiver forces the next capture through the unchanged-frame filter, restarts the encoder with the
current profile and bitrate, and sends the new configuration before the recovery frame.
If the assistant receives no newly decoded frame for six seconds, a transport-independent watchdog
uses the same authenticated request automatically. Automatic attempts are at least ten seconds apart
and stop after three consecutive requests; any decoded progress re-arms recovery, while the manual
button remains available.
During an active video session, both peers also report process CPU utilization normalized across
logical processors, working-set memory, and private memory every five seconds. The portable sampling
calculation remains separate from the isolated Windows process-counter reader.

Capture pacing also reacts to sustained QUIC, encoder, CPU, and assistant-display pressure before the
bounded backpressure limit is reached. Quality can reach 24 FPS during continuous desktop motion,
Balanced 20 FPS, and Data saver 12 FPS. After one second without a changed desktop image, polling
falls to 10, 8, or 5 FPS respectively without transmitting unchanged frames. Moderate and severe
pressure cap active capture near 15 and 10 FPS, while separate recovery thresholds prevent rapid
oscillation. A single in-flight H.264 frame is no longer treated as transport congestion.

The receiver publishes normalized Windows cursor position, visibility, common system shape, native
pixel dimensions, and hotspot over the authenticated control stream. The assistant composites that
state over its latest decoded frame,
so cursor motion remains independent from H.264 frame rate and unchanged-desktop filtering. Custom
application cursors currently fall back to the standard arrow while retaining the assisted peer's
size and hotspot. The assistant's DPI setting therefore cannot enlarge the remote cursor. While remote control is granted, the
receiver renders the same cursor through a non-activating, input-transparent local Windows overlay.
The overlay is excluded from screen capture and removed immediately when control ends.

The receiver also displays a small capture-excluded, input-transparent banner at the top of the
primary monitor for the complete ready-session lifetime. Its text distinguishes an active assistance
session from active remote control, and it remains visible even when the main window is covered.

The build retains the hardware H.264 behavior introduced in `0.3.51`. It enumerates installed
Media Foundation hardware H.264 encoders at startup, activates
each returned `IMFActivate`, verifies its asynchronous attribute, applies the required asynchronous
unlock, verifies `IMFMediaEventGenerator`, performs a nonblocking event-queue probe, and shuts the
transform down immediately. Its isolated test also configures every hardware transform for 1280x720 NV12/H.264,
starts streaming, submits one synthetic NV12 frame, handles an initial output stream change, requires
nonempty H.264 output, and waits for `DrainComplete` before clean shutdown.
Every hardware encoder's synthetic H.264 output is then passed through the existing Media Foundation
decoder and must produce a valid 1280x720 BGRA frame.

The production Windows sender now prefers the first Media Foundation hardware H.264 encoder through
a bounded event-driven adapter. A dedicated latest-frame worker isolates driver stalls from desktop
capture and retains at most one not-yet-submitted frame, replacing stale work with the newest desktop
state. Before media types are selected, the adapter requires
`ICodecAPI` low-latency mode, requests real-time operation when supported, and disables B-frames when
supported. If hardware initialization or encoding raises an encoder failure, the same frame is retried
with the established software encoder. Three slow calls in a moving five-call window move subsequent
frames to software, so alternating fast and multi-second calls can no longer reset the detector
indefinitely. The active encoder, applied content-free capabilities, and any automatic fallback
transition are logged without device-identifying data.

Desktop Duplication now copies each acquired desktop image into an owned D3D11 texture and passes that
surface through capture and the latest-frame queue without an immediate GPU-to-CPU readback. A stale
pending surface can therefore be released without allocating or copying its approximately 13 MiB
2304x1440 BGRA representation. The newest native-size surface is converted from BGRA to NV12 by the
D3D11 video processor and wrapped with `MFCreateDXGISurfaceBuffer`; the hardware MFT receives that DXGI
surface through the same D3D11 device manager. Desktop Duplication therefore avoids staging readback
and the former CPU color-conversion loop. GDI, adaptive resized tiers, unsupported drivers, and the
software encoder retain their established CPU pixel path as an automatic fallback.

The assistant no longer composites each remote-cursor update into a full desktop-sized bitmap. A
capture-excluded, input-transparent Windows overlay moves independently over the proportional video
rectangle and scales the receiver cursor metrics by the same display factor. Cursor motion therefore
does not copy or repaint the 2304x1440 decoded frame. Loading a decoded frame also writes directly into
the retained base bitmap, removing another complete intermediate bitmap copy before presentation.
While the assistant is actively controlling from the dedicated remote window, LetsAssist shows the
native Windows cursor at its actual local position and hides the separately positioned overlay. The
cursor therefore follows the physical mouse through the operating-system path rather than through the
GUI timer, `SetWindowPos`, video, or a network round trip. Returned remote cursor state still selects
the local system shape. Ending input capture restores the remote overlay and its authoritative position.

The assisted-screen cursor overlay owns a custom paintable Windows surface. Windows can therefore
repaint the I-beam and other monochrome cursors without the default static-window procedure erasing
the thin glyph; the overlay remains non-activating, input-transparent, and excluded from capture.
The local I-beam is normalized to a black core with a one-pixel white outline so it remains visible
over both light text editors and dark application surfaces instead of inheriting an XOR-derived color.

The assistant opens the first decoded frame in a separate resizable remote-assistance window while
retaining the original preview for diagnostics. The same authenticated input handlers map mouse,
wheel, and keyboard events from either surface. F13/F11 toggles full screen and Escape exits full screen
without sending an unmatched key event. While control is active, the assistant's local cursor is
suppressed through both the LCL and native Windows cursor path only over the actual remote image, not
over letterbox or pillarbox margins, so the separately transported remote cursor is never visually
duplicated. Closing or deactivating the window releases
local input capture without disconnecting the session; a double-click on the diagnostic preview
reopens it.

Decoded frames now fan out directly from the decoder callback to the bounded
D3D11 presenter mailbox; the GUI timer only samples a separate diagnostic
mirror. Continuous motion is therefore not paced by Lazarus event-loop jitter.
If an F13/F11 transition recreates the video child window, the worker binds its
cached latest frame to the new HWND instead of permanently falling back to
GDI. Diagnostic-mirror replacements are kept out of congestion feedback, and
the first feedback sample after a target rebind is deferred.

The proportional presentation surface explicitly enables Lazarus antialiasing. On Windows this selects
HALFTONE bitmap stretching instead of the default COLORONCOLOR path, reducing jagged and blocky text and
window edges when the 2304x1440 assisted desktop is fitted to a different assistant-window size.

In test mode, the assistant now requests remote control immediately after authenticated session
readiness and the receiver automatically grants it. Outside test mode, the dedicated window exposes
the complete `Request control`, pending, and `Stop control` lifecycle, so it never has to be closed to
change control state. The higher-definition profile limits prevent a 2304x1440 assisted desktop from
being permanently reduced to 1152x720 before a large or full-screen display; congestion controllers
can still reduce bitrate, resolution, and capture pace when required.

Two machines that do not share a network are brought together by a control plane and a data plane that
know nothing about each other. The control plane is a Cloudflare Worker with one Durable Object per
nine-digit identity at `rendezvous.letsassist.net`: it assigns identities, introduces peers, and
carries short envelopes between them. It never sees a session. The data plane is a NetBird overlay
network, and QUIC runs over it unchanged.

Nothing is given away before the temporary password has been proved. An assistant that dials nine
digits is answered with a challenge rather than an address: an OPAQUE exchange runs over the
rendezvous relay first, and only a peer that completes it is told where the assisted machine can be
reached. The key that exchange leaves behind seals everything else that crosses the relay with
XChaCha20-Poly1305, bound to the identity it is meant for and to the direction it travels, so an
envelope replayed at the wrong end or to the wrong machine does not open.

The technician's machine stores either a NetBird setup key or a personal access token, chosen from a
list in the settings and wrapped with DPAPI under the logged-on user with its own entropy. The two
are stored separately and only the selected one is used. A setup key is sent to the assisted machine,
sealed, for the session it is needed in. A personal access token is never sent anywhere: it stays on
the technician's machine and mints a setup key for each session through NetBird's REST API - one use,
ephemeral, expiring in fifteen minutes, and belonging to a group that exists for assisted machines.
That key is withdrawn from the account when the session ends, and NetBird removes the ephemeral peer
it registered once the peer goes away, so a session leaves nothing behind.

The token method also writes the rule the session runs under: two groups, `letsassist-technicians`
and `letsassist-assisted`, and one policy allowing the technician's machine to reach the assisted one
and not the reverse. The direction matters, because it is the technician that opens the connection;
NetBird's userspace filter keeps connection state, so the video returns on the flow the technician
opened without a rule of its own. Groups and policy are created if missing and left alone if a rule of
that name runs between other groups. The account-wide rule NetBird installs in every new account,
which allows every device to reach every other, is reported once a session and never changed: while it
is enabled it is what decides who may reach whom, and turning it off changes every peer in the
account, which is the account owner's decision.

NetBird runs in userspace, which needs no TUN device and no administrator rights, and is also the only
mode in which its embedded client offers a socket at all. MsQuic in 2.5.8 cannot be handed a socket it
did not open, so the overlay is put in front of it rather than underneath: a socket on the loopback
interface, which MsQuic talks to as if it were the peer, joined inside the Go bridge to a socket on
the overlay, which is the peer. Both hops live in Go, so a datagram never crosses the language
boundary on its way through, and datagrams too large for WireGuard are dropped and counted there
rather than out on the overlay. Each direction has one end that is known and one that is learned from
the first datagram, which is what lets one relay serve both roles.

The local address is offered as before and held rather than dialled while the overlay comes up. The
technician falls back to it when this machine cannot join, when the other offers no overlay address, or
after thirty seconds. Each end also stops holding a private network open for a session that never
arrives: a minute after it has done its part with nothing following, the network is taken down and the
keys are withdrawn by the same path an ordinary ending takes.

The bridge is a separate `LetsAssistNetBird.dll` of about 32 MB around NetBird's `client/embed`,
loaded by name at run time rather than linked. An installation without it starts, says so, and works
on the local network; `scripts\build-netbird.ps1` builds it and is deliberately not part of
`scripts\build.ps1`, because the Go toolchain and a gcc-compatible compiler are needed for the overlay
alone.

Rendezvous envelopes, which travel over the control plane rather than over QUIC:

- `admit-offer`
- `admit-request`
- `admit-response`
- `admit-proof`
- `admit-ok`
- `admit-no`
- `network` (the sealed setup key and management server)
- `address` (the local address)
- `overlay` (the address on the private network)

Not implemented in `0.3.164`: H.265/HEVC negotiation, audio, file transfer, unattended access,
Tailscale, or public releases.

A session leaves one file rather than two. The assisted machine sends its own log to the technician
over `LOG_LINES`, one batch a second, bounded at eight kilobytes and carried on the authenticated
control stream rather than in a datagram, because a lost diagnostic line is worse than a late one.
The share is a bounded ring kept from launch, so the part of a session that happened before the
session existed is sent as the first batches; nothing leaves the machine until a session is ready and
consent has been given. At the end the technician writes `LetsAssist-merged-<when>.log` into
`%LOCALAPPDATA%\LetsAssist\Logs`, each line tagged `[ASSISTANT]` or `[ASSISTED]` and ordered by a clock
offset measured from the batches themselves rather than assumed. The header of that file says what was
done to it. `DEBUG` is not shared, and nothing shared carries a password, an address, clipboard content
or pixels.

That directory holds merged files and nothing else. The two working files each machine writes while it
runs — its own log and the lines the other machine sent — live one level up in
`%LOCALAPPDATA%\LetsAssist`, and are deleted once a merged file holds what they held; a merge that does
not happen, or fails, leaves both of them where they are, because the evidence is worth more than the
tidiness. The session log is therefore always the record since the last merged file, and survives a
crash, which is what it was added for.

A merged file carries every local line since the previous one, not only those from the stretch the
other machine covers. The earlier arrangement took the local side from the peer's first timestamp
onward, which made sense while the local file accumulated every session the installation had ever run;
now that the file is deleted once merged, trimming it and then deleting it would leave the part of a
run before the other machine said anything — the overlay coming up, a password proved, a dial nobody
answered — recorded nowhere. It costs almost nothing to carry: an idle hour of this application is a
handful of lines.

Merged files older than thirty days are removed at launch — only files LetsAssist named itself and can
date from that name, so anything else in the directory is left alone.

The initial [remote-input path](docs/remote-input-foundation.md) is permission-gated and limited to the
remote preview, normalized selected-monitor pointer events, wheel/buttons, and a HID keyboard mapping.

A keystroke travels as one of two things, and which one it is depends on what it means. Text travels
as the character the technician's own layout composed, and the assisted machine writes that character
whatever its own layout would have made of that key: type `ò` on an Italian keyboard and `ò` appears
on an American one. Commands travel as a position, because a command has to land on the same command -
`Ctrl+Z` is the undo key, not the letter Z.

Ctrl or Alt alone marks a command. Both together do not: that is how Windows reports AltGr, and the
third level of a European layout - the at sign, the hash, the square brackets - is reached with it.
Everything that does something rather than writes something travels as a position too: the editing
and navigation keys, the function keys, the modifiers and the locks.

The routing decides by classifying the key, not by predicting what it will produce. Asking Windows
what a keystroke would produce means `ToUnicodeEx`, which consumes pending dead-key state as a side
effect - a subtle fault introduced into exactly the area being repaired. Classifying is enough, and
it makes dead keys work for free: nothing is sent while an accent waits for the letter it belongs to,
because the character event does not fire until there is a character.

The remaining imperfection is worth stating. Commands stay positional, so between two layouts that
put the letters in different places - QWERTY against AZERTY - `Ctrl+Z` lands on a different letter.
Italian and American are both QWERTY and agree. There is no way to send `Ctrl+Z` that is right for
text and right for commands at once.

Where the key is, Windows is asked; it is not guessed from a table. That distinction is the whole of
why an earlier attempt produced the wrong characters: the OEM virtual keys, which carry the
punctuation and every accented letter of a European layout, are assigned per layout rather than per
position, so `VK_OEM_1` is the key beside L on an American keyboard and the key beside P on an Italian
one. A table written from the American assignment displaced nine keys. The sending half now converts
the virtual key to a scan code through the active layout and then to a HID usage, and the receiving
half converts back - one table, with its inverse computed from it rather than written a second time.

Two positional facts still have to be named, because Windows will not name them. The navigation
cluster shares its scan codes with the numeric keypad and is separated only by the extended prefix,
which `MapVirtualKeyEx` does not return for it - unnamed, `End` arrives as a keypad `1`. And which
side of a modifier was pressed is resolved when the key goes down and remembered until it comes up,
because by the time a release is handled that key already reads as not pressed; the right-hand Alt
matters in particular, since Windows reports AltGr as left Control plus right Alt and without it the
third level of a European layout cannot be reached. Pause is deliberately unsupported: Windows sends
it as a two-part scan sequence that a single scan code cannot express, and asking about it answers
with left Control - a key that types the wrong thing is worse than one that does nothing.

The current baseline retains the verified video, input, clipboard, global emergency hotkey, persistent
installation identity, and per-run password paths. On Windows 11, first start creates a five-year RSA
TLS certificate with a non-exportable private key in the current user's certificate store. Windows 10
uses a separate exportable CNG key because MsQuic/OpenSSL requires PKCS#12 credentials; its password
and PKCS#12 representation exist only in process memory and are cleared immediately after MsQuic loads
them. No certificate or private-key file is written beside the executable. Later runs reuse the
platform-specific certificate. Both peers include the receiver certificate's SHA-256 fingerprint in
the OPAQUE transcript, so the assistant no longer needs a manually copied fingerprint. A certificate
substitution therefore causes password authentication to fail before consent or session capabilities
are enabled. No certificate command or administrator access is needed.
The nine-digit device ID is now assigned by the rendezvous and is the address a peer is dialled by. It
is still never used as an authentication secret: it says which machine is wanted and proves nothing
about who is asking, which is why the temporary password is demanded before an address or a network
credential is given out.
Each peer now advertises directional screen and remote-input capabilities plus clipboard support.
The capability exchange is included in the OPAQUE transcript, preventing unauthenticated downgrade.

During video shutdown, both peers write one content-free session summary with duration, frame counts,
payload size, peak latency/queue values, drops, and bitrate reconfiguration count. The receiver and
assistant start independent monotonic session clocks, and repeated cleanup calls cannot emit a second
empty summary. These values remain local diagnostics and are not sent to the peer.

See [build and test instructions](docs/build-and-test.md), the
[0.3.184 architecture](docs/architecture-0.3.184.md), the
[0.3.164 wire protocol](docs/protocol-0.3.164.md), and the
[OPAQUE security notes](docs/security-opaque-prototype.md).

The wire protocol snapshot stays at `0.3.164` because nothing on the wire has changed since. The one
addition of the intervening range — a keystroke that travels as the character it produced rather than
the position it came from — rides four bytes that were already reserved and checked as zero, so the
message is the size it always was; it is described in
[remote input foundation](docs/remote-input-foundation.md) rather than in a snapshot of its own.

The official language of this project is American English. Documentation, identifiers, comments, and
every string the interface shows are written in it, and nothing else is mixed in. Resource files
carrying other languages are planned; until they exist the interface is English only, which is also
what keeps the strings findable when the time comes to translate them.

No final project license has been selected yet. The repository must remain private until at least
version `1.0` unless the project owner decides otherwise.

Nostr relay preferences are available under **Settings > Nostr Relays**. The
fixed project list is `nos.lol`, `relay.primal.net`, `nostr.mom`,
`nostr.oxtr.dev`, and `relay.ditto.pub`. An optional list of up to five custom
WebSocket relay URLs replaces that list completely; only custom URLs are saved
in `settings.json` (`nostrRelays`). Both computers need a relay in common.
Search runs concurrently and a signed agreement selects the first relay carrying
the target peer's response. Admission is bound to that relay; ntfy remains the
public backup. Save relay changes with no active connection attempt or session.
