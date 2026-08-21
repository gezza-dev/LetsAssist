# LetsAssist 0.3.22 architecture

Version `0.3.22` retains the dual-stack MsQuic transport from
[0.3.21](architecture-0.3.21.md) and extends the platform-neutral destination parser.

The assistant can continue to enter a host and UDP port separately. It can now also enter
`IPv4:port`, `hostname:port`, or `[IPv6]:port` in the destination field. An inline port takes
precedence and is copied into the separate port field so the effective endpoint remains visible.
Bare IPv6 continues to use the separate port because an unbracketed IPv6 suffix is ambiguous.

The parser validates brackets, whitespace, and the UDP range before the session starts. It returns a
normalized host plus a numeric port; neither the session controller nor the application protocol
parses network-address syntax. Address resolution remains the responsibility of MsQuic and Windows.

