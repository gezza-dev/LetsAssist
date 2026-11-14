# LetsAssist 0.3.8 architecture

Version `0.3.8` retains the verified video and remote-input behavior from
[0.3.7](architecture-0.3.7.md) and adds explicit bidirectional clipboard text transfer.

The protocol and session layers define the feature without depending on Lazarus, the Windows API, or
MsQuic. Either authenticated peer may send text only while its session is `Ready`, so clipboard
transfer is unavailable before authentication and local consent. It does not require remote-control
permission.

The Lazarus GUI reads the local clipboard only when the user selects **Send clipboard text**. Received
text crosses to the GUI thread through the existing synchronized event queue and replaces the local
text clipboard. There is no background clipboard monitoring, automatic synchronization, retry,
history, or support for images and custom clipboard formats.

Payloads are valid UTF-8 text limited to 16 KiB. Empty text is allowed so a user can explicitly clear
the peer text clipboard; embedded NUL, malformed UTF-8, surrogate code points, overlong encodings, and
values above Unicode U+10FFFF are rejected. Clipboard content is never included in diagnostics; logs
contain byte counts only. Temporary in-memory GUI copies are overwritten on best effort before being
released.
