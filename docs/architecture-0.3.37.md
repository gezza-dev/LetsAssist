# LetsAssist 0.3.37 architecture

Version `0.3.37` retains the authenticated manual key-frame recovery from
[0.3.36](architecture-0.3.36.md) and adds a transport-independent assistant watchdog.

The watchdog observes the thread-safe count of decoded frames on the GUI timer. Six seconds without
progress schedules the existing authenticated `VIDEO_KEYFRAME_REQUEST`. Requests are separated by at
least ten seconds and limited to three consecutive attempts. Any newly decoded frame clears the
consecutive limit and starts a fresh stall interval. The manual request remains available after the
automatic limit is reached.

The controller receives only monotonic time and frame counts. It has no dependency on Lazarus,
Windows, Media Foundation, MsQuic, screen content, or encoded payloads. Deterministic tests cover
startup tolerance, timeout, cooldown, the retry bound, and re-arming after progress.

The assistant session summary records the total automatic requests. Diagnostics contain only fixed
recovery state and counters.
