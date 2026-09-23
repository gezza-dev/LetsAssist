# LetsAssist 0.5.5

Based on validated release 0.5.4.

Settings > General > Screen sharing now includes **Use grayscale font smoothing
during screen sharing**, enabled by default and saved in settings.json. On the
assisted Windows computer, authenticated screen sharing temporarily switches
ClearType to standard font smoothing. Existing grayscale rendering or disabled
font smoothing is left unchanged. The original setting is restored when sharing
ends, including disconnection and video startup failures, before diagnostic log
draining finishes. The preference is chosen before starting a session.

The change does not update the Windows user profile. A recovery record is saved
before changing the desktop; failed restoration is retried, including at the next
LetsAssist launch after a crash. Recovery is scoped to the Windows logon and
preserves detectable manual changes. A second LetsAssist instance cannot take
ownership of the same logon's smoothing setting. This does not provide immediate
restoration after forced termination while LetsAssist is no longer running.

Some applications use their own text rendering or cache the previous setting and
may require reopening. This change does not add 4:4:4 video or remove color already
present in a captured frame. The Windows-to-Mac visual test passed: the reported text color fringes were
resolved, and session logs confirmed activation and restoration on disconnect.
The application and protocol version are 0.5.5. Both peers must use 0.5.5
because the QUIC ALPN includes the version number. Update and rebuild the macOS
peer with the matching version before connecting. The font smoothing setting
controls the assisted Windows desktop; it does not change macOS or Linux settings.

This release also includes the separate Chroma Lab under tools/chroma-lab for
comparing captured BGRA images with H.264 4:2:0 and 4:4:4 software encodings on
Windows and macOS. This diagnostic does not change the production video format.

Packages: LetsAssist-0.5.5.zip and LetsAssist-0.5.5-portable.exe.
