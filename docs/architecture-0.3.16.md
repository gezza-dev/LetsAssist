# LetsAssist 0.3.16 architecture

Version `0.3.16` retains the receiver authentication throttle from
[0.3.15](architecture-0.3.15.md) and adds explicit temporary-password rotation to the Lazarus GUI.

**New password** is enabled only while the session is `Idle`. It requests an operating-system-random
password from the existing crypto facade and rejects equality with the current value. Generation is
bounded to 16 attempts. The displayed old value is cleared before the application-owned password
string is overwritten; temporary application strings are also cleared on every exit path.

The operation does not start or stop a listener, affect an active session, or reset authentication
failure delays. Once replaced, the old value cannot create the OPAQUE receiver credential used by the
next listener. Copies made internally by GUI controls or the operating system cannot be guaranteed to
be overwritten and remain an explicit best-effort memory-clearing limitation.
