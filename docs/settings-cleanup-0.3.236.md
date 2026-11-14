# LetsAssist 0.3.236 — listening port and legacy UI cleanup

Settings > General now includes an editable Listening port (UDP) field and
Save port. Decimal values from 1 through 65535 are accepted; the default is
45820. The setting is stored atomically in
%LOCALAPPDATA%/LetsAssist/listening-port.txt. It takes effect after restarting
LetsAssist. Invalid or oversized stored values fall back to the default;
read/write failures are handled and displayed or logged.

The running listener, private-network relay and rendezvous address announcements
all use the port loaded at startup. Editing or saving the next port does not
alter a live session or announce an unopened port. Direct address connections
without an explicit port continue to default to 45820; use host:port for a
custom remote port. ID resolution continues to use the assisted peer's announced
port.

The 34 old hidden MainForm components were removed from the resource and class.
The listening-port edit was replaced by the Settings control. The other obsolete
buttons, labels, credential displays and containers are gone. Write-only UI
updates, 14 uncalled click handlers and the unreachable local-capture bench test
were removed. Automatic listening, password rotation and assistant disconnect
remain, with operation names instead of old button-handler names. Current
monitor/profile/automatic-consent controls and the diagnostic log are retained.

The remote viewer no longer creates the old toolbar, request-keyframe button
or stop-control button. Full screen, Disconnect, input handling, cursor logic,
automatic keyframe recovery and presentation fallback remain available.

Settings pages scroll vertically; horizontal scrolling is disabled to keep
anchored controls within the page during DPI changes.

Validation: ListeningPortTests, SessionTests, EndpointTests, FormLayoutTests and
RemoteSessionFormTests pass. Port tests cover range/format validation, default,
persistence/replacement, invalid save and malformed-file fallback. GUI tests
cover the editable port field and all Settings pages at 100%, 150% and 300%.
A local resource-only probe loads MainForm and confirms its five retained
components without starting the application/network. Release build succeeds.
Codec DLLs are unchanged. Physical reconnection on a saved custom port remains
a manual release check.
