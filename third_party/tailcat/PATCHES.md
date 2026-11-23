# Tailcat v0.8.0

This local module contains the library sources from [Tailcat v0.8.0](https://github.com/tailscale/tailcat/releases/tag/v0.8.0) and its upstream license.

Local modifications:

1. `OnlyTCP443` is added to `Server` and `Client` and passed to magicsock before starting Tailcat. In CONNECT proxy mode a UDP send failure is expected; magicsock's TCP-only mode prevents that failure from triggering a rebind that discards the healthy loopback CONNECT socket.
2. `Client.Status()` is added (mirroring `Server.Status()`) so the Assistant viewer can inspect whether the live WireGuard path is Direct P2P or DERP-relayed.
3. `useproxy.go` (`import _ "tailscale.com/feature/useproxy"`) is omitted so LetsAssist's `internal/transport/tailcat/proxy.go` retains exclusive registration of Tailscale's single-assignment proxy hooks (`HookProxyFromEnvironment` and `HookProxyGetAuthHeader`), routing proxied sessions through `pkg/proxy` without letting ambient OS proxy settings bypass LetsAssist's proxy configuration. Upstream `derpwebsocket.go` is kept so DERP automatically falls back to WebSockets behind TLS-intercepting proxies.
