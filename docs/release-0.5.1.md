# LetsAssist 0.5.1

User-validated reference release, succeeding 0.5.0.

- Automatic rendezvous: Direct connections prefer Quick Tunnel with encrypted ntfy discovery. Manual and System proxy modes use the existing Named Tunnel. Quick startup or discovery failure falls back to Named before authentication; password failures never switch routes.
- Direct receivers keep a Named listener available for assistants using a proxy. Live proxy changes recompute the route. The experimental checkbox and its saved preference have been removed.
- Discovery announcements contain an AES-256-GCM encrypted URL and expiry, without an ID in the payload. ID-derived encryption obscures the announcement but does not replace session authentication or provide strong secrecy against guessing the numeric ID. One-time password authentication remains mandatory.
- Quality monitor shows the active peer's NetBird path (Direct or Relayed), transient connection states, Unknown for unavailable information, and Not used for sessions without NetBird. Existing background sampling avoids blocking the GUI.
- Speed and Bitrate are both displayed in decimal Mbps with two decimal places. They represent the same received video payload rate; FPS remains unchanged.

User validation covered automatic rendezvous routing and the updated monitor. Local checks cover route isolation, fallback, signed transport exchanges, encryption, GUI placement/scaling, state parsing and package integrity.

Use 0.5.1 on both peers: the protocol ALPN is version-specific. Standard packages are LetsAssist-0.5.1.zip and LetsAssist-0.5.1-portable.exe. The runtime in artifacts/bin now includes cloudflared.exe (pinned 2026.9.1) alongside LetsAssist.exe and the existing DLLs. Private handoffs and local test records are excluded.
