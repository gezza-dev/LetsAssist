# Assisted cursor images

The `cursor-images` capability (`0x10000000`) extends `REMOTE_CURSOR_STATE`.
Both peers must advertise it. Otherwise the sender retains the 16-byte version
2 payload and the viewer uses its existing local cursor fallback.

Version 3 retains the first 16 bytes of version 2, with byte 0 set to 3. It adds:

| Offset | Size | Value |
| --- | --- | --- |
| 16 | 8 | Image identity, unsigned big-endian |
| 24 | 2 | Image width |
| 26 | 2 | Image height |
| 28 | 2 | Image hotspot X |
| 30 | 2 | Image hotspot Y |
| 32 | variable | Top-down BGRA pixels, straight alpha |

Image dimensions are bounded to 96 by 96. The original cursor dimensions and
hotspot remain in the base header, allowing the viewer to scale the cursor to
the displayed desktop. Larger source images are reduced proportionally. Identity
uses FNV-1a 64 over the pixels, seeded with the image metrics; it is a cache key,
not an authentication mechanism.

The sender includes pixels when the image identity changes, then sends only the
32-byte header for movement. The reliable, ordered control stream carries both.
The receiver accepts a reference only to its current image with matching metrics.
Both caches reset with session authentication. Identity zero means no artwork;
all image metrics and pixels must then be absent. New full images are validated
for size, hotspot, pixel length and identity before reaching the GUI.

Windows captures native cursor pixels using `DrawIconEx`, including custom
Explorer column-divider cursors. macOS samples the current system cursor and
rasterizes its image through Core Graphics. The shared Lazarus viewer creates
a native cursor from the received artwork, preserving the assisted OS appearance.
The Session monitor retains its own local move cursor above remote video.

The assisted sharing border is a separate, click-through native overlay on the
selected display: red while sharing and green while remote control is suspended.
Windows excludes it using display affinity. ScreenCaptureKit excludes the own-process
border together with the explicitly selected session indicator, never the entire
application. Both overlays hide when the session ends.

On macOS, rebuild `libletsassist_capture.dylib` as well as the application to
enable native cursor sampling and the sharing border. Older native helpers keep
the existing badge and semantic cursor fallback, without a missing-symbol failure.
