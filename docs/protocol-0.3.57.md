# LetsAssist application protocol 0.3.57

Peers require exact protocol version `0.3.57` and ALPN `letsassist-0.3.57`.

`VIDEO_RECEIVER_FEEDBACK` and its directional capabilities retain the authenticated ten-byte layout
introduced in `0.3.56`. Interpretation is quality-safe local sender policy: stale-frame replacement alone
is not congestion, and resolution reduction requires severe network and assistant pressure together.

`REMOTE_CURSOR_STATE` (type 22) retains its authenticated direction and changes its cursor sub-protocol
to version 2. Its fixed 16-byte payload is:

| Offset | Size | Value |
| --- | --- | --- |
| 0 | 1 | cursor wire version `2` |
| 1 | 1 | visibility flag |
| 2 | 1 | common cursor shape |
| 3 | 1 | reserved zero |
| 4 | 2 | normalized X, big-endian |
| 6 | 2 | normalized Y, big-endian |
| 8 | 2 | native cursor width, big-endian |
| 10 | 2 | native cursor height, big-endian |
| 12 | 2 | native hotspot X, big-endian |
| 14 | 2 | native hotspot Y, big-endian |

Width and height must be between 1 and 512 pixels. Each hotspot coordinate must be inside the declared
cursor rectangle. Invalid payload size, version, flags, dimensions, or hotspot is rejected.

