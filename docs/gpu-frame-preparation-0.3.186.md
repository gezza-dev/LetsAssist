# GPU frame preparation — 0.3.186

The 0.3.185 physical tests used a GEEKOM Mini Air12 with an Intel N100 and a
Sony Bravia 4K display. Reducing the Windows desktop resolution to 1080p more
than doubled encoded throughput and roughly halved sampled sender latency.
Inspection showed that both tests still transferred captured GPU textures to
CPU memory for resizing. Even 1920x1080 became 1920x1072 because preparation
rounded visible dimensions down to multiples of 16.

## Resulting behavior

- Visible frame dimensions now need only be even, matching the existing video
  encoder interface. A 1920x1080 capture within the profile limits passes
  through unchanged. Profile limits and resolution-adaptation thresholds are
  unchanged; actual image dimensions no longer inherit the 16-pixel rounding.
- When scaling is needed, the Windows application supplies a D3D11 frame scaler
  to the adaptive pipeline. It produces an owned BGRA GPU texture, consumed by
  the existing BGRA-to-NV12 hardware encoder input path. A 4K capture can thus
  become 2560x1440 without CPU readback or CPU bilinear scaling.
- The platform-neutral preparation unit keeps the previous CPU algorithm as
  fallback. The Windows scaler checks format support and remembers a refusal
  for that device/geometry, avoiding repeated processor creation failures.
  A new device or geometry allows another attempt. Failure reasons and usage
  counts appear in diagnostics.
- One scaler caches one processor configuration, not a history of images.
  Every output owns an immutable texture so replacing/reconfiguring the scaler
  cannot overwrite an image retained by the change filter or encoder. The
  existing independently bounded latest-frame queues remain in use.
- D3D11 conversion sets explicit full-source and full-destination rectangles.
  Its shared converter supports either BGRA scaling output or the existing
  NV12 output used by hardware encoding.

The 1080p encode/decode test initially exposed a decoder assumption: replacing
its offered NV12 storage size with visible dimensions made DXVA reject 1080p.
The decoder now keeps the native output storage dimensions/stride and retains
the configured visible dimensions for presentation. CPU NV12 conversion locates
the chroma plane using storage height, including padding. This also applies
when a decoded GPU surface is materialized for compatibility presentation.

## Measurements and diagnostics

`Video preparation:` lines report source/output dimensions, total frames,
passthrough/GPU resize/CPU resize/readback/fallback counts, average stage call
times, and maximum total preparation time. They appear in periodic sender
telemetry and the sender's shutdown diagnostics. A fallback includes its reason.

On the development machine, an isolated `-O2` test (the application's Release
optimization level) measured eight synthetic 4K-to-1440p preparations per path:

| Path | Mean preparation call | Mean readback | Mean CPU resize |
| --- | ---: | ---: | ---: |
| Previous CPU path | 87 ms | 29 ms | 58 ms |
| Warm GPU path | 2 ms | 0 ms | 0 ms |

These are coarse monotonic-clock call timings. GPU submission is asynchronous:
2 ms is not a measurement of complete GPU execution and is not comparable to
end-to-end remote latency. The test establishes removal of the CPU readback and
resize work from this preparation path, not a promised speedup on the GEEKOM.
GPU encode/decode and pixel checks separately verify that useful output arrives.
The legacy 1080-to-1072 CPU preparation measured 46 ms in a single sample; native
1080p bypasses that operation. That single sample is only a diagnostic control.

Local evidence:

- `artifacts/gpu-preparation-tests/release/build.log` and `test.log` contain
  the isolated optimized run and the measurements above.
- `artifacts/gpu-preparation-tests/acceptance-0.3.186.log` records a successful
  full `scripts/test.ps1` build and acceptance run.

## Validation

`VideoFramePreparationTests` is built and run by the regular video scripts.
It covers native 1920x1080 in all four hardware/software encoder/decoder
combinations, quadrant color and visible-size checks, real 4K GPU resizing,
adaptive-pipeline integration through H.264 and decoded pixels, no source GPU
readback on accelerated paths, retained-surface lifetime across geometry changes
and scaler destruction, and a deterministic GPU refusal followed by CPU fallback.
The legacy algorithm can be selected inside the test harness for comparison.

The complete suite passed, including the 21 static-desktop delivery checks,
decoder lifetime, real capture, GPU presentation, hardware/software H.264,
application startup, core/network, input and crypto tests. No physical session
between two machines has yet run this version. Exact text fidelity, scaling
filter quality across drivers, sustained latency and repeated-session resource
behavior still need physical validation.

## Physical comparison

Run **0.3.186 on both peers**. Start at 1920x1080, then repeat at the TV's
3840x2160 resolution, reconnecting after changing the Windows display mode.
Use the same dragging, pause, windowed and full-screen scenarios as 0.3.185.
Check fine text, window borders, full-image geometry and responsiveness.

At 1080p, expect encoded dimensions 1920x1080, passthrough preparations and
GPU frames queued/encoded. At 4K with the Quality profile, expect 2560x1440,
GPU resize preparations and zero preparation readbacks/CPU resizes. A GPU
fallback must be evaluated from its diagnostic reason, not hidden by aggregate
FPS. Hardware encoding may still independently fall back on unsupported drivers;
its existing encoder-name telemetry identifies that path.

Collect the merged log and the assisted local shutdown tail. Compare preparation
times, GPU counters, capture/encoding rate, total sender latency, bitrate changes,
backpressure and resources against the 0.3.185 reports. Watchdog classification,
bitrate policy, motion refinement and the startup queue-estimate anomaly remain
separate work; no congestion thresholds were tuned in this change.

## Rollback and API references

The baseline is commit `b00e50c`, tagged
`codex/pre-gpu-preparation-0.3.185-20260905`. The unchanged executable and four
runtime DLLs were copied and hash-checked in
`artifacts/checkpoints/before-gpu-preparation-0.3.185/`, including `SHA256.csv`.
The older 0.3.184 bundle and runtime checkpoint remain available as well.

The D3D11 rectangle behavior was checked against Microsoft's
[source rectangle](https://learn.microsoft.com/en-us/windows/win32/api/d3d11/nf-d3d11-id3d11videocontext-videoprocessorsetstreamsourcerect)
and [destination rectangle](https://learn.microsoft.com/en-us/windows/win32/api/d3d11/nf-d3d11-id3d11videocontext-videoprocessorsetstreamdestrect)
documentation. Media negotiation was checked against the official
[H.264 decoder](https://learn.microsoft.com/en-us/windows/win32/medfound/h-264-video-decoder)
and [frame-size attribute](https://learn.microsoft.com/en-us/windows/win32/medfound/mf-mt-frame-size-attribute)
documentation. The specific padded 1080p behavior was verified by the local
encode/decode and pixel tests rather than assumed from an alignment rule.
