# LetsAssist 0.4.7

This is the user-validated reference release, succeeding 0.4.6.

- Select Quality, Balanced or Data saver during a session from Display settings > Video quality in the remote toolbar. Selection is confirmed by the assisted peer and starts at Quality for each session.
- Choose Light, Dark or Follow system with radio buttons in Settings > General. The choice is saved in settings.json; Dark remains the default. Theme captions retain readable contrast on Windows.
- Settings now has a circular three-dot button, more spacious navigation and titled sections. The elevation banner text is centered.
- The status LED combines rendezvous availability with discovery of another reachable LetsAssist peer on the local IPv4 subnet: green for both, blue for rendezvous only, orange for a local peer only, red for neither.

Local discovery uses UDP port 45829. Firewall rules or wireless client isolation may prevent discovery; the indicator does not grant session access or prove Internet availability. Allow about 12 seconds for a departed peer to expire.

Layouts remain editable through standard Lazarus LCL components and .lfm resources. Existing remote control, file transfer and codec paths are retained. Proxy support is not introduced by this release.

Use version 0.4.7 on both peers because the transport ALPN is version-specific.
Standard distribution names are LetsAssist-0.4.7.zip and LetsAssist-0.4.7-portable.exe; the development runtime remains in artifacts/bin.
