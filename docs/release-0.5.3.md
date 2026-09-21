# LetsAssist 0.5.3

Direct mode now searches the local IPv4 network before public rendezvous when a
12-digit ID is entered. A bounded 1.8-second lookup sends at most four UDP queries
to each active Ethernet/Wi-Fi subnet broadcast address, on the existing discovery
port 45829. Only the requested ID answers, by unicast. The response includes its
public signing key, listening port, TLS certificate SHA-256 and a signature over
these fields, the ID and a fresh lookup nonce. The IP comes from the datagram source.

The client verifies the key-derived ID, signature, nonce and lookup deadline, then
connects directly using the existing QUIC/OPAQUE session. Before asking for the
one-time password, it checks the actual TLS certificate against the signed value.
There is no admission/password exchange in UDP. Consent and session authentication
remain required. Invalid replies, old nonces, off-subnet and same-host sources are
ignored; response and signature-check budgets are bounded. Busy/closing peers do
not advertise an available listener. IDs and signed endpoint metadata are visible
on the local network; this is discovery, not authorization.

With no local answer, the technician proceeds to Nostr and ntfy. Once a local
endpoint is chosen, authentication failure does not silently try another route.
An active proxy/PAC policy skips LAN ID discovery on both roles, preserving the
existing public/proxy route. The status LED still uses the existing peer-presence
discovery. Session monitor shows **Rendezvous: LAN** and **NetBird: Not used** for
an ID-resolved local session. Numeric IP connections remain available.

No Internet, Nostr, ntfy or NetBird is required to complete the local connection.
Background public listeners can still attempt their ordinary reconnections.
This first implementation supports the same local IPv4 subnet; it does not cross
VLANs, client isolation or routed networks, and does not add IPv6 discovery.

The authentication fix gives an idle QUIC connection two minutes for manual
password entry (TLS handshake timeout remains 10 seconds; authenticated application
heartbeats are unchanged). If the attempt closes, its password dialog closes too;
the client does not submit a stale password to a newly restarted listener.
For regression verification, wait at least 40 seconds before entering the password.

## Physical verification

1. Run version 0.5.3 on BOTH peers. Select and save Direct connection on both.
2. Keep both connected to the same LAN, but remove the LAN's Internet access
   (do not disable the interfaces that provide the LAN connection).
3. Enter the assisted computer's displayed 12-digit ID, not its IP. Supply the
   usual one-time password and approve the session if automatic approval is off.
4. Check Session monitor: Rendezvous LAN, NetBird Not used, Proxy NO/NO. Exercise
   video/control/file transfer, disconnect and reconnect without restarting.
5. Check wrong password and Cancel: no access, normal return to listening.
6. Restore Internet and put the assisted peer on mobile: the same ID should use
   Nostr/ntfy after the bounded local lookup. A proxy test should skip LAN lookup.

Allow LetsAssist through the Windows firewall on the intended local network.
Router client isolation and strict proxy-test firewall rules can prevent discovery.
Do not disable the firewall globally. Logs include LAN ID discovery started,
verified endpoint, TLS certificate verified, or timeout/public fallback.

No new permanent identity or settings file is used.

## Validated release

Version 0.5.3 is the validated reference release. Update both peers together:
the QUIC ALPN includes the application version. Nostr, ntfy, proxy support,
video codecs and file transfer retain the capabilities of version 0.5.2.

Four physical LAN-by-ID sessions passed authentication and ended with an explicit
user disconnect. Discovery took 124–240 ms. The final test waited 60.701 seconds
before password submission and authenticated successfully, confirming the fix for
the previous 30-second idle timeout. Automatic consent was enabled in these tests;
the logs alone do not establish that Internet access was disabled.

Automated verification covers signed discovery, tampered/expired replies, certificate
binding, cancellation, authentication state reset and password-dialog expiry. A real
QUIC OpenSSL-server/Schannel-client integration test authenticated after a 35-second
wait and completed three reconnects; an incorrect password was rejected.
## Session monitor and shutdown update (same version)

The Display settings menu now calls the overlay **Session monitor**. Proxy Assisted
and Proxy Technician occupy separate rows, reducing its width; opacity is 195/255
(previously 210/255). Saved visibility, dragging and remote-desktop bounds remain.
The Lazarus form resource contains the updated labels, menu and initial layout.

Closing cancels all public channel workers together. Public rendezvous HTTP startup
phases use 5-second timeouts and a separate response-header deadline instead of
15-second phase timeouts. Native synchronous requests finish within their remaining
timeouts; they are not forcibly closed by another thread. This improves offline
shutdown without promising an instantaneous exit or a fixed total deadline: DNS,
multiple destination addresses and system PAC resolution may add time. Existing
WebSocket sessions, OPAQUE password-entry time and diagnostic draining are unchanged.
A silent local HTTP server test completed cancelled HTTP and WebSocket-upgrade
requests in about 8 seconds; a delayed successful upgrade still passed.

## Nostr relay configuration (same version)

Settings > Nostr Relays now displays the five fixed project relays in a
read-only memo: nos.lol, relay.primal.net, nostr.mom, nostr.oxtr.dev and
relay.ditto.pub. The second memo accepts up to five custom URLs, one per line.
An empty custom list uses the defaults; a nonempty list replaces them entirely.
Only custom URLs are persisted in settings.json. Validation rejects duplicate
URLs, embedded credentials, invalid ports and unsupported schemes. Bare hosts
are normalized to wss://; explicit ws:// is available for self-hosted deployments.

All configured relays are searched concurrently. The technician chooses the
first relay carrying a signed response from the requested peer; a signed
select/selected exchange confirms the same relay on both ends before admission.
The OPAQUE binding includes the chosen relay URL. Later admission and endpoint
messages use that relay only, while the assisted listener stays subscribed to
all configured relays for subsequent attempts. No relay switch occurs inside
an authenticated exchange. The public ntfy fallback is unchanged, including when
custom lists have no relay in common. Updating both computers is recommended to
test the new Nostr selection handshake.

Save is rejected while a connection attempt, session or cleanup is active.
When idle, saving restarts public rendezvous with a snapshot of the new list;
proxy and NetBird settings are not reconfigured.

Validation: native public Nostr admission and encrypted endpoint exchange;
local fixtures with different relay list order, dropped selection messages,
duplicates and reconnection; URL/JSON/default isolation tests; GUI save gating,
light/dark layouts at 100%, 150% and 300% DPI and existing session/file tests.
Manual checks: update both peers, test ID lookup over mobile or with proxy to
avoid LAN discovery, reconnect, then test matching custom lists and clear them
to restore defaults. Application logs include `Nostr selected relay: ...`.

The later native memo scrollbar revision is described in release-0.5.4.md.
