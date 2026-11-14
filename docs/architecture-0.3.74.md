# LetsAssist 0.3.74 architecture

Version `0.3.74` raises the capture pacing caps under encoder and receiver
pressure to approximately 20 FPS at elevated pressure and 15 FPS at severe
pressure. The latest-frame worker continues to discard stale work rather than
blocking capture, while bitrate adaptation remains transport-driven.

The extended hardware encoder startup grace window from 0.3.73 remains active.
