# LetsAssist 0.2.4 architecture

## Scope

Version `0.2.4` adds continuous local capture on a dedicated worker without changing the wire
protocol or ALPN, which remain `0.2.1`. No pixel data is sent over QUIC and no video message exists.

## Capture pipeline

```text
Windows capture factory
  -> Desktop Duplication (preferred) or GDI (fallback)
  -> TCaptureWorker, 1..60 FPS
  -> ICaptureFrameSink
  -> local metrics sink (current GUI probe)
  -> explicit frame zeroing
```

`LetsAssistCaptureWorker.pas` is platform-neutral and depends only on `IScreenCapture`. It owns all
backend calls on one thread, uses an RTL event for interruptible pacing, and exposes a locked
statistics snapshot. The frame sink executes synchronously on that worker and must copy anything it
needs before returning; the worker zeroes and releases the frame immediately afterward.

The Desktop Duplication acquisition timeout is 50 ms. This bounds stop latency while still allowing
the worker to distinguish a normal no-new-frame timeout from a failure. The GUI's local probe runs for
two seconds at 15 FPS and retains only counters and the latest dimensions.

## Recovery and fallback

The Windows factory switches permanently from Desktop Duplication to GDI if preferred-backend startup
or capture fails. Independently, the worker stops and restarts its selected abstraction after an
exception, with a 100 ms interruptible delay and a bounded default of three consecutive recovery
attempts. A frame-sink exception is fatal because retrying the capture backend cannot repair a failed
downstream consumer.

Automated tests cover:

- deterministic 20 FPS pacing and responsive stop with a synthetic backend;
- a transient capture exception followed by successful restart;
- the actual Windows Desktop Duplication factory running wholly on the worker thread;
- existing D3D11/DXGI C and Pascal ABI checks, real capture, GDI, and forced fallback paths.

## Current limitations

- only the primary desktop output is captured;
- no dirty/move-rectangle optimization, cursor-shape channel, rotation, or monitor selection;
- no encoder abstraction or H.264 implementation yet;
- no video protocol messages, QUIC video stream, remote rendering, or adaptive scheduling;
- no input, audio, clipboard, file, VPN, rendezvous, relay, or unattended access.

The next increment is a platform-neutral video encoder boundary followed by an isolated Windows Media
Foundation H.264 prototype. Encoding remains local until its output format, ownership, and tests are
stable; network transport is a later gate.
