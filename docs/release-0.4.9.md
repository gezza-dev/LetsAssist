# LetsAssist 0.4.9

User-validated reference release, succeeding 0.4.8.

- Display settings > Quality monitor toggles a compact overlay in the upper-right corner of the remote desktop. It is disabled by default and the preference is saved in settings.json under qualityMonitor.enabled.
- Updates once per second while enabled and visible: Speed is received encoded video payload in decimal kB/s; FPS counts displayed frames; Bitrate is measured video payload in kbit/s; Codec is negotiated for the current session. Speed excludes file transfers, diagnostic traffic and transport overhead. Bitrate is not the encoder target.
- Idle samples show zero activity. Initial samples and reset counters show placeholders until a rate can be measured. Closing a session clears its statistics while retaining the preference.
- The overlay stays within the displayed remote image, including letterboxed fullscreen views. It moves below the expanded toolbar and follows changes in video dimensions and DPI.
- The overlay uses standard Lazarus controls in RemoteSessionForm.lfm. The feature does not add network messages or change codec negotiation.

Validation covers rate calculations, decoder byte accounting including local drops, JSON persistence, idle/reset and close/reopen behavior, fullscreen transitions, multiple aspect ratios, DPI scaling, and package extraction/hash checks.

Use 0.4.9 on both peers: ALPN is version-specific. Standard packages are LetsAssist-0.4.9.zip and LetsAssist-0.4.9-portable.exe; the local runtime remains in artifacts/bin.
