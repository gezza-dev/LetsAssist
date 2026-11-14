# LetsAssist 0.2.3 architecture

## Scope

Version `0.2.3` replaces the preferred local capture path with Windows Desktop Duplication. The wire
protocol and ALPN remain `0.2.1`; no pixel data is sent over QUIC and no video message exists yet.

## Capture flow

```text
IScreenCapture
      |
Windows capture selector
      | preferred                         | fallback
Desktop Duplication                       GDI BitBlt
      |
D3D11 device -> primary IDXGIOutput1 -> DuplicateOutput
      |
AcquireNextFrame -> GPU texture -> CPU-readable staging texture
      |
Map -> row-pitch-aware BGRA copy -> owned TCaptureFrame -> explicit zeroing
```

The GUI depends on `IScreenCapture` and a Windows factory, not on either concrete backend. Common frame
metadata remains in `src/capture` without Windows units. D3D11, DXGI, COM interfaces, and GDI remain in
`src/platform/windows`.

## Minimal D3D11/DXGI binding

`D3D11DxgiMinimal.pas` declares only the structures, constants, interfaces, and vtable positions used
by this capture path. The independent C oracle compiles against the installed Windows SDK and checks:

- structure sizes for texture descriptions, mapped resources, duplication frame information, and
  output descriptions;
- COM slots for `DuplicateOutput`, `AcquireNextFrame`, `ReleaseFrame`, `CreateTexture2D`, `Map`, and
  `CopyResource`.

Pascal tests independently assert the matching structure sizes, then exercise the actual calls. No
additional redistributable DLL is required: D3D11 and DXGI are Windows system components.

## Fallback and ownership

Desktop Duplication is selected first. Failure during initialization or frame capture stops that
backend and activates the existing GDI implementation. Tests force both failure points to verify the
fallback deterministically. Each backend owns and releases its handles or COM interfaces, and every
frame buffer is cleared before release.

## Current limitations

- one local frame at a time from the primary monitor;
- no dirty/move-rectangle optimization or cursor-shape channel;
- no rotation, monitor selection, device-loss recovery loop, or continuous capture worker;
- no H.264 encoding, QUIC video messages, remote rendering, or adaptive scheduling;
- no input, audio, clipboard, file, VPN, rendezvous, relay, or unattended access.

The next capture increment will move repeated acquisition to a dedicated worker, expose frame pacing
and device-loss recovery, and preserve the consent gate before any future network video channel starts.
