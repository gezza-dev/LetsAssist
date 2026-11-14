# LetsAssist 0.2.2 architecture

## Scope

Version `0.2.2` adds the first local Windows screen-capture boundary without changing the application
wire protocol. Network peers still negotiate protocol and ALPN `0.2.1`; no video message exists yet.

## Capture boundary

```text
Lazarus LCL GUI
      |
IScreenCapture
      |
WindowsGdiScreenCapture
      |
GDI BitBlt -> top-down BGRA32 frame -> immediate discard
```

`LetsAssistCaptureIntf.pas` contains only platform-neutral frame metadata and the `IScreenCapture`
contract. Windows handles, device contexts, bitmaps, and GDI calls remain isolated in
`src/platform/windows/WindowsGdiScreenCapture.pas`.

Each captured frame carries width, height, stride, pixel format, monotonic timestamp, and an owned byte
buffer. The current probe captures only the primary monitor, logs metadata only, and clears the byte
buffer immediately after the test. It does not save, compress, display, or transmit pixels.

## Backend status

GDI is intentionally a short-lived validation backend for the uncompressed data flow and Pascal API.
It is not the production capture choice. Continuous capture will use Desktop Duplication API or
Windows Graphics Capture before H.264 integration, with explicit handling for monitor selection, DPI,
changed regions, cursor separation, device loss, and locked or switched desktops.

The existing session consent remains mandatory before any future remote screen channel can start. The
local test button is an explicit action performed by the user on their own computer and grants no
remote capability.

## Still out of scope

- video messages and transport scheduling;
- remote rendering;
- H.264 encoding or decoding;
- continuous frame capture;
- mouse, keyboard, audio, clipboard, and file transfer;
- NetBird, Tailscale, Cloudflare rendezvous, relay, and unattended access.
