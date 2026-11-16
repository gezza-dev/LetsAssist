# Tailcat v0.7.0

This local module contains the library sources from [Tailcat v0.7.0](https://github.com/tailscale/tailcat/releases/tag/v0.7.0) and its upstream license.

The local patch adds `OnlyTCP443` to the client and server and passes it to magicsock before starting Tailcat. In CONNECT proxy mode a UDP send failure is expected. Magicsock's TCP-only mode prevents that failure from triggering a rebind that discards the healthy loopback CONNECT socket.
