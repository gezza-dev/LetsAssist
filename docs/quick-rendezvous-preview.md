# Automatic rendezvous — 0.5.1

Routing is automatic; the previous Quick Tunnel checkbox has been removed from
MainForm.lfm. Its legacy settings.json rendezvous section is removed at startup.
There is no new manual selection and no application restart needed after a saved
proxy change; the existing live proxy apply/cleanup lifecycle chooses the route.

- Direct mode without a proxy: prefer Quick Tunnel + encrypted ntfy discovery.
- Manual or System proxy mode: use the project's existing Named Tunnel rendezvous.
- Quick creation, ntfy publication/lookup, or initial Quick connection failure:
  automatically use the Named Tunnel. A Direct assistant also switches after
  eight seconds without a Quick peer response, before authentication begins.
- After an admission exchange selects a route, an authentication error cannot
  trigger a retry on a different route. Authentication/password handling is unchanged.

A Direct receiver also maintains a Named listener. This is required for a proxy
assistant to reach a Direct receiver and for a failed ntfy announcement to be
recoverable. Video/files do not use either rendezvous. Only one listener carries
an admission exchange. Queued responses are stamped with an exchange generation
so responses to an old request cannot be delivered to a different peer/route.
If a Named fallback request races the Quick disconnect, it is retained until the
old exchange ends. The regular central identity ownership/claim recovery remains
active, including for the Named standby.

A failed Quick listener is retired while Named remains available; it can be
recreated after session cleanup or an application/proxy restart. Healthy Quick
listeners are retained across ordinary disconnects. Logs identify the route and
fallback reason. A failed Named connection with a proxy never triggers Quick or
an unproxied connection. System proxy mode uses Named even if a PAC chooses DIRECT.

## Physical test

Use the same release on both peers and close previous copies first.
No rendezvous checkbox or ntfy configuration is needed. Preserve normal ID,
one-time password and NetBird credentials.

1. Both Direct: connect, move a window, disconnect and reconnect. Wait for receiver
   startup before the first attempt if you specifically want to observe Quick.
2. Proxy on assistant, Direct on assisted: verify connection through Named.
3. Direct on assistant, proxy on assisted: verify automatic assistant fallback to
   Named. Repeat with proxy on both peers if desired.
4. Controlled fallback: with the assisted app closed, use the ZIP runtime and
   temporarily rename its cloudflared.exe to cloudflared.disabled. Start in Direct
   and connect normally: Named must work. Close the app, restore the filename and
   restart. The portable launcher repairs extraction, so use the ZIP for this test.
5. Save a change between Direct and the already validated proxy configuration
   while idle; reconnect without restarting LetsAssist. Try an incorrect password:
   it must remain an authentication failure, not select a second channel.

No extra proxy port or NAS/firewall change is needed: cloudflared is not run in
proxy mode. Existing standard and encrypted-preview packages are preserved.
The version remains 0.5.1. The release includes pinned cloudflared 2026.9.1, also
inside the portable executable.

## What is sent

The assisted peer creates an HTTP/WebSocket relay bound only to 127.0.0.1.
cloudflared exposes that endpoint through a temporary trycloudflare.com URL.
An ntfy.sh announcement contains only format version 2, a random salt, a random
nonce and authenticated ciphertext (including the GCM tag), encoded as Base64.
The encrypted content contains URL and expiry only: the ID is absent even from
the encrypted payload. No one-time password is included or used as an encryption
key. The key is derived locally from the known nine-digit ID with PBKDF2-HMAC-
SHA256 (100,000 iterations, 16-byte random salt, 32-byte key). AES-256-GCM uses
a new 12-byte random nonce for every publication and binds the version context
and ID as associated data. Altered messages or a wrong ID fail authentication.
Its topic is `la-` followed by the first 32 hexadecimal characters of
SHA256(`letsassist-quick-rendezvous-v1|` + the nine-digit ID).

The announcement expires for LetsAssist after five minutes and is refreshed
every two minutes while the receiver is listening. ntfy itself may retain
messages longer. Do not leave this experimental mode enabled indefinitely:
public-service quotas apply, and HTTP errors (including 429) are reported.

The topic and ID are locators, **not strong secrets or proof of peer identity**.
Encryption prevents immediate plaintext reading of the URL by ntfy/topic readers;
it does not defeat deliberate offline guessing of the numeric ID. Public topics
still permit forged announcements by anyone who knows or guesses the ID. The
normal session authentication still applies. This is not strong private discovery.
Discovery decrypts at most eight recent message records per lookup to bound CPU
use from malicious public-topic content; unsupported/plaintext formats are ignored.
Only HTTPS URLs with a single valid trycloudflare.com hostname are accepted.
Signed introductions bind role, ID, timestamp and nonce; the local receiver key
is pinned at startup. Replay, oversized messages and browser Origin requests
are rejected. This is not a production replacement for the standard rendezvous.

The rendezvous socket/tunnel can remain alive during a session, matching the
existing presence lifecycle; video and file traffic do not pass through it.
Reconnect and application shutdown dispose of the local relay and child process.

## Limits

Quick Tunnels remain a Cloudflare test service without an uptime SLA. The
Named standby is therefore intentional. Existing proxy authentication and TLS
certificate checks apply to the Named path unchanged. No custom cloudflared
build or extension of the proxy to TCP7844 is required by this routing policy.
An existing cloudflared configuration may prevent Quick startup; Named fallback
still remains available. No automatic authentication bypass or unattended access
is added.

## Reproduce

Run scripts/build-netbird.ps1, scripts/build-app.ps1, then
scripts/package-release.ps1 -ReuseValidatedCodec -IncludeQuickTunnel. The preparation script verifies
the cloudflared binary SHA256 against the pinned official release digest.

Local tests: native/netbird/quickrv (Go race detector),
tests/QuickRendezvousInteropTests.lpr (real Pascal/WinHTTP and Ed25519 to the Go
relay using a local child-process fixture and encrypted announcement round trip),
and FormLayoutTests (setting
persistence and 100/150/300% layout). These tests do not contact ntfy or create
public tunnels. RendezvousRouterTests additionally cover fallback, mixed peers, stale-message isolation, identity-preference migration, no auth-error fallback and cleanup. The user validated automatic routing and the Quality monitor on two computers before promotion to 0.5.1.

References: https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/do-more-with-tunnels/trycloudflare/
and https://docs.ntfy.sh/subscribe/api/ .
