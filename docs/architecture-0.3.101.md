# LetsAssist 0.3.101 architecture

Version `0.3.101` gives the presenter its own D3D11 device, removing the
coupling that let a slow display stall the H.264 decoder. This is the
structural fix behind every full-screen Remote Desktop symptom since 0.3.87.

## Why the coupling was the problem

The 0.3.100 session, with the semaphore fix in place, isolated it cleanly:
presents ran at the full 21 FPS, latency timeouts froze at 15 — and yet
`VideoProcessorBlt` still blocked for up to 281 ms whenever the RDP display
fell behind, decode calls stretched to 469 ms on the same device, the decode
queue overflowed 394 times and 111 key frames were requested. Each IDR at
full resolution is heavily compressed, which is the blockiness the project
owner saw; the decoder skipping to the next IDR is the slowness.

Presenter and decoder shared one immediate context. Everything else was
downstream.

## The bridge

The presenter now always creates its own hardware device. A decoded frame
crosses over through an NV12 texture created on the decoder's device with
`D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX`, opened on the presenter's device via
`OpenSharedResource`:

1. decoder side: `AcquireSync(0)` → `CopySubresourceRegion` of the decoded
   array slice → `ReleaseSync(0)`. A queued GPU command; it never waits for
   the display.
2. presenter side: `AcquireSync(0)` → blit and present on its own device →
   `ReleaseSync(0)`.

Both handshakes run on the presenter worker thread in program order, so the
keyed mutex provides cross-device GPU ordering without any risk of deadlock.
The blit may now block as long as the display needs; it holds nothing the
decoder uses. A side benefit: the decoder gets its surface back right after
the copy instead of when the next frame replaces this one, and the cached
last frame (window rebinds) is now a private copy that the decoder can no
longer overwrite.

Bind flags on the shared texture are 0, which the
`CreateVideoProcessorInputView` documentation explicitly allows, with
`D3D11_USAGE_DEFAULT`.

Every failure in bridge construction is a clean fallback to the legacy
shared-device path — the exact behaviour of every version up to 0.3.100 — and
the failure is remembered for the session. The `Assistant scaling:` log line
now ends with `presentation device separate` or
`presentation device shared with decoder`, so one glance settles which path a
session used.

## New bindings

All vtable positions verified against Windows SDK 10.0.26100.0 headers, since
the Learn pages list methods alphabetically: `ID3D11Device.OpenSharedResource`
(zero-based slot 28), `ID3D11DeviceContext.CopySubresourceRegion` (slot 46,
immediately before `CopyResource`), `IDXGIResource.GetSharedHandle` and
`IDXGIKeyedMutex.AcquireSync`/`ReleaseSync` (slots 8-9 after the eight
`IDXGIDeviceSubObject` entries), and
`D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX = $100`.

## Verification

The direct decoded-surface test already creates its NV12 texture on a
different device than the presenter — exactly a DXVA frame's situation — so it
now exercises the entire path on real hardware: shared creation, both
keyed-mutex handshakes, the copy, and thirty presents. It asserts
`SharedBridgeActive`, and forcing bridge construction to fail makes it fail
with "fell back to the decoder's device". On the Intel UHD development machine
the bridge engages: 30 cross-device presents in 172 ms.

What no automated test can produce is the display stall itself. The field
measurement is the same as ever, now with a hard prediction: in full-screen
Remote Desktop the decoder counters must stay clean — `overflow drops` and
`key-frame requests` near zero, decode calls never stretched by the blit —
even while the picture is limited by what RDP can transport.

## Wire format

Unchanged.
