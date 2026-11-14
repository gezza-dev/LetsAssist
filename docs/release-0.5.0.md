# LetsAssist 0.5.0

User-validated reference release, succeeding 0.4.10.

- Dedicated Settings > Proxy page with Direct, System and Manual modes.
- Manual HTTP CONNECT, HTTPS (TLS to the proxy), and SOCKS5 TCP CONNECT support across WinHTTP and the embedded NetBird network paths.
- HTTP/HTTPS Basic and SOCKS5 username/password authentication. Passwords are protected with Windows DPAPI; saved manual settings survive switching to Direct.
- HTTPS proxy certificate verification is enabled by default. The optional self-signed certificate setting affects only the proxy hop; destination TLS verification remains enabled.
- Windows static HTTP proxy, PAC and WPAD support. System mode displays the rendezvous proxy in read-only fields. Its optional credentials are saved separately and used only for the associated proxy protocol, hostname and port. PAC still resolves each destination independently.
- Save applies changes without restarting the application: old connections are retired and rendezvous reconnects. Active sessions and pending operations must finish before changing the proxy.
- Proxy relay recovery and connection status sequencing improvements following laboratory disconnect/reconnect tests.

User validation covered the proxy laboratories and live configuration changes; the final check confirmed detection of manually configured Windows proxy settings. Automated tests cover credential isolation, authentication rejection, TLS verification, PAC routing, configuration persistence, GUI scaling, connection cleanup and package integrity.

Windows integrated authentication (NTLM/Kerberos), proxy failover lists and static bypass rules remain outside this release. System/PAC/WPAD currently selects HTTP proxies; manual mode provides HTTPS and SOCKS5. No global Windows proxy or firewall changes are made by the application.

Use 0.5.0 on both peers: ALPN is version-specific. Standard packages are LetsAssist-0.5.0.zip and LetsAssist-0.5.0-portable.exe. The runtime remains in artifacts/bin.
