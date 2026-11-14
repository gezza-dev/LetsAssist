# LetsAssist 0.3.40 architecture

Version `0.3.40` retains selected-monitor collaboration from
[0.3.39](architecture-0.3.39.md) and makes the Windows process Per-Monitor V2 DPI aware.

The Lazarus project now generates and links an application manifest containing both the legacy
`True/PM` declaration and the Windows 10 `PerMonitorV2, PerMonitor` declaration. LCL scaling remains
enabled. Consequently, monitor rectangles exposed to the GUI use the same physical coordinate space
as DXGI Desktop Duplication, GDI capture, Windows cursor positions, overlays, and virtual-desktop
`SendInput` mapping instead of being DPI-virtualized.

No platform-neutral interface or application payload changes. The application test reads the built PE
and rejects an executable without the required Per-Monitor V2 manifest, then performs the established
GUI startup, persistent-certificate reuse, and normal-shutdown checks.
