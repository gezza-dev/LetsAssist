# Tailcat Internet transport

Settings → Network selects the Internet transport for new outgoing connections.
Tailcat is the default. It uses the existing Nostr discovery with ntfy as fallback,
then exchanges the Tailcat address after OPAQUE password authentication. MsQuic
carries the session. Tailcat can upgrade to direct peer-to-peer UDP when possible
and otherwise use DERP. LAN discovery and the configured listening port still apply.

Select NetBird to use an existing PAT or Setup Key or to connect over the Internet
to an older peer without Tailcat. The receiving peer can accept either transport
without selecting a preference. Tailcat uses DERP over a configured HTTP, HTTPS
or SOCKS5 proxy. On macOS 12.3 through 12.x, the app uses NetBird because the
Tailcat helper requires macOS 13.

## Two-network verification

1. Run the updated LetsAssist on both machines and use different Internet connections.
2. Set Proxy to Direct and choose Tailcat on the technician's Network page.
3. Connect by ID and temporary password, then verify desktop updates, input,
   disconnect and immediate reconnect. Repeat with the roles reversed.
4. Tailcat selects direct UDP when available and can relay through DERP.
   Check the receiver log for the path observed at QUIC startup.
5. Select NetBird with a valid credential on the technician and repeat. The
   assisted peer can keep its preference on Tailcat.

The helper uses a 1200-byte datagram round trip before opening MsQuic. The
IPv4 loopback configuration limits UDP payloads to 1232 bytes to fit the tunnel.
The software probes for the relay at startup and uses the conservative video
profile if the connection is relayed or its path is undetermined then. Normal
direct sessions keep the existing video profile.

Native build and distribution scripts bundle the helper next to the executable.
For Windows Lazarus development builds, run `scripts/build-tailcat.ps1` to
populate the default artifacts directory. The pinned helper uses Go 1.27.1.

## Verify HTTP, HTTPS and SOCKS5 proxy routing

1. Select Tailcat on the technician and configure a working HTTP, HTTPS or SOCKS5 proxy
   on the peer under test. Connect normally and verify that the session monitor
   on that peer shows `Tailcat (DERP via proxy)`.
2. Deny CONNECT to the DERP hosts on that proxy, leaving normal direct Internet
   access available for the peer and allowing the rendezvous hosts.
3. Try the same connection again. The attempt must fail, and the proxy log
   must record the refused CONNECT. A packet capture on the test peer should
   show no direct relay connection or peer UDP fallback during the attempt.
4. Restore access and repeat with the proxy on the other peer.
