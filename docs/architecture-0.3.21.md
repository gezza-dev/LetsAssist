# LetsAssist 0.3.21 architecture

Version `0.3.21` retains the ready-session heartbeat watchdog from
[0.3.20](architecture-0.3.20.md) and removes the Windows transport's IPv4-only binding.

The MsQuic listener and outbound `ConnectionStart` now use the unspecified address family, allowing
MsQuic and the Windows network stack to select IPv4 or IPv6. No address-family decision enters the
session controller or application protocol, so the same authentication, control, video, and clipboard
paths run unchanged over either family.

`LetsAssistEndpoint` is a platform-neutral GUI-boundary normalizer. It accepts IPv4 addresses,
hostnames, bare IPv6 addresses, and bracketed IPv6 addresses including scope identifiers. Brackets are
removed before the host is passed to MsQuic because the UDP port remains a separate GUI field. Empty,
whitespace-containing, and mismatched-bracket inputs are rejected locally.

Automated real-MsQuic tests establish the complete authenticated collaboration path over both
`127.0.0.1` and `::1`. Cross-machine IPv6 still depends on Windows firewall policy, router and LAN
configuration, correct link-local scope identifiers where needed, and name resolution supplied by the
operating system.
