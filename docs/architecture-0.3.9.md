# LetsAssist 0.3.9 architecture

Version `0.3.9` retains the verified video, remote-input, and clipboard behavior from
[0.3.8](architecture-0.3.8.md) and adds a Windows global emergency stop for remote control.

While LetsAssist is running, each process attempts to reserve **Ctrl+Alt+Shift+F12** with the Windows
`RegisterHotKey` API. The registration is tied to the Lazarus main window and is released during
shutdown. Failure to reserve the key combination does not prevent startup, but produces a visible
warning in the diagnostic log.

Activating the hotkey on either peer uses the existing transport-independent `RevokeControl` session
operation. It immediately disables assistant input capture and the receiver `SendInput` injector,
sends the existing authenticated `CONTROL_REVOKED` message, and leaves the QUIC session, video,
clipboard, and heartbeat active. It has no effect when remote control is already disabled.

This is an attended-session safety control, not a secure-desktop or UAC bypass. Windows UIPI continues
to prevent this unelevated process from injecting input into an elevated foreground application.
