# LetsAssist 0.3.80 architecture

Version `0.3.80` keeps the 0.3.79 latest-frame video pipeline and makes the
MsQuic zero-copy send contract explicit. The Assistito transport consumes
`QUIC_STREAM_EVENT_IDEAL_SEND_BUFFER_SIZE`, tracks canceled completions
separately, and exposes the ideal send window in diagnostics. This follows the
official MsQuic stream guidance while preserving the bounded application-side
pending-send guard.

The adaptive sender also uses the published ideal send-buffer size as a
relative congestion signal: one window is elevated pressure and two windows
are severe, in addition to the existing absolute byte and queue-delay limits.

No video wire format change was introduced; the ALPN and negotiated patch are
advanced together so both peers run the same transport implementation.
