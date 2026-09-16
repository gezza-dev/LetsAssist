LETSASSIST 0.5.0 - HTTP / HTTPS / SOCKS5 PROXY

Configure routing in Settings > Proxy and click Save. No app restart is required.
Direct connection is the default. Use system proxy supports a static Windows
HTTP proxy, an explicit PAC URL, or automatic discovery (WPAD).
System mode displays the proxy selected for the rendezvous in read-only fields.
Optional System credentials are separate from Manual credentials and bound
to that proxy's protocol, hostname and port. Other PAC proxies and DIRECT
receive none of these credentials. Reopen the page to refresh detection.
See TEST-SYSTEM-PROXY-AUTH.txt for the authenticated System/PAC/WPAD test.
Manual proxy supports Https, Http, and Socks5. Select the protocol actually
provided by the proxy server, then enter its address and port.
Username and Password are in the same section, below Port. Leave both blank
for no authentication, or fill both to enable it. Partial credentials cannot
be saved. Existing HTTP settings are preserved as Http.
See TEST-PROXY-LIVE.txt for live changes and TEST-PROXY-TYPES.txt for protocols.
See TEST-PROXY-AUTH.txt, TEST-PAC.txt and TEST-WPAD.txt for the respective tests.

WinHTTP HTTP/WebSocket and the embedded NetBird management/signal/relay use
this configuration. A proxy forces the NetBird WebSocket relay path.
Failures do not silently bypass a configured proxy. WPAD error12180 (no
configuration discovered) permits the saved static Windows proxy or DIRECT;
a discovered PAC which fails to download/parse does not permit such fallback.
Destination TLS certificate verification remains active.

Manual Http/Https use Basic authentication; Socks5 uses username/password
authentication (RFC 1929), or no authentication. Passwords are saved with
Windows DPAPI protection in settings.json. Https encrypts the PC-to-proxy
connection and validates the proxy certificate by default.
The HTTPS-only "Verify proxy TLS certificate" checkbox can be cleared for
an untrusted/self-signed proxy certificate. This disables certificate chain
and hostname verification only on the proxy hop, not on destination TLS.
Click Save to apply the preference. Http CONNECT can carry HTTPS
destinations but does not itself encrypt the PC-to-proxy connection.
SOCKS5 here is TCP CONNECT, with destination hostnames resolved by the proxy;
it does not expose SOCKS UDP ASSOCIATE. NetBird uses its WebSocket relay.
NTLM/Negotiate, client certificates for proxy TLS, proxy lists/failover and
static bypass rules are not implemented. PAC/WPAD keeps its existing scope:
one HTTP proxy or explicit DIRECT. Save is available only when sessions and pending operations have finished.

Start-LetsAssist-Proxy.cmd is an older laboratory launcher for NAS3128 and
only applies when no proxy preference has been saved. Start the executable
normally when configuring the proxy in Settings. The mobile assisted peer
should remain Direct if it cannot reach the NAS on the assistant LAN.

This is not a system firewall. The separate strict firewall test is optional
and its existing rules target3128/8080, not the new authenticated lab3129.
No Windows proxy, DNS, firewall, router or NAS changes are made by this build.

BUILD
scripts/build-netbird.ps1 stages pinned NetBirdv0.77.1 and applies the tracked
overlay without editing the Go module cache. Build the app next, then run
scripts/package-release.ps1 -ReuseValidatedCodec.
