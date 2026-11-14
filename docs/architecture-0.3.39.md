# LetsAssist 0.3.39 architecture

Version `0.3.39` retains adaptive resolution from
[0.3.38](architecture-0.3.38.md) and adds progressive single-monitor selection.

The common capture boundary defines a platform-neutral rectangular region. The Lazarus GUI enumerates
attached displays and locks the receiver's selection when listening begins. Windows Desktop Duplication
matches the selected DXGI output by desktop coordinates; the RDP-safe GDI fallback captures the same
rectangle.

Cursor publication is normalized inside the selected rectangle. Remote absolute pointer input is
converted into Windows virtual-desktop coordinates and uses `MOUSEEVENTF_VIRTUALDESK`, so displays to
the left or above the primary monitor remain addressable. The capture-excluded local cursor overlay is
offset into the same selected rectangle. Keyboard, clipboard, video framing, and session policy are
unchanged.

Automated tests cover invalid regions, negative desktop coordinates, virtual-desktop pointer mapping,
cursor normalization, primary-display capture, and the established collaboration regressions.
