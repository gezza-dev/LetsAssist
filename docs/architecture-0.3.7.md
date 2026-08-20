# LetsAssist 0.3.7 architecture

Version `0.3.7` retains the verified video and disconnect behavior from
[0.3.6](architecture-0.3.6.md) and completes the missing Caps Lock input path.

The Windows assistant maps virtual key `$14` to USB HID keyboard usage 57 before creating the
transport-independent remote-input event. The receiver maps HID usage 57 to Windows scan code `$3A`
and emits its press and release through the existing permission-gated `SendInput` backend. The shared
wire record and session permission model do not change.

Virtual-key and scan-code conversion are isolated in the Windows backend and tested without injecting
real local input. A two-peer test must confirm that one Caps Lock press changes the receiver toggle
state and that subsequent letters have the expected case.
