# DXGI activity diagnostics — 0.3.188

## Purpose and scope

The physical 0.3.187 session remained smooth, but capture returned 3,917 GPU
frames from 3,921 calls. All sampled watchdog observations remained active,
including the apparent static pause. Those logs could not explain the desktop
presentations reported by DXGI.

Version 0.3.188 records dirty/move metadata to distinguish localized updates,
large reported regions, coalesced updates, accumulated presentations, timeouts
and pointer-only acquisitions. It changes diagnostics only. Metadata does not
control admission, duplicate suppression, refresh, the watchdog, bitrate,
resolution or pacing. The existing immutable GPU texture path is retained.
No new GPU pixel readback, hashing or image comparison is performed.

## Collection and cost bounds

While the duplication frame is owned, a non-pointer desktop presentation reads
move rectangles followed by dirty rectangles. Both use the same reusable byte
buffer; it grows to the reported metadata requirement, up to 64 KiB, and is
released with duplication resources on stop/recovery. There are at most two
metadata calls per desktop frame. Pointer-only acquisitions and timeouts do not
query rectangles. Zero reported metadata is recorded as an empty successful
observation without querying rectangle APIs.

Oversized metadata is counted as limited without allocation or driver calls.
Failed HRESULTs, inconsistent returned byte counts, and exceptions are recorded
as diagnostic failures, without retrying or failing the video frame. A partial
move result followed by a dirty-query failure is not included in aggregate
rectangle totals. Capture errors outside diagnostics retain their existing
recovery behavior. These constraints bound CPU parsing/allocation work, not the
execution time of an operating-system/driver call.

Observations accompany capture results, including those returning no image.
The capture worker aggregates them under its existing statistics lock, before
forwarding frames to the change filter. The fallback wrapper preserves them;
backends without this diagnostic information count as unavailable. The UI reads
snapshots rather than calling DXGI from another thread.

## Reading the log

The assisted log adds one `DXGI activity interval:` line approximately every
five seconds and one `DXGI activity session:` total during teardown. Interval
counters are differences from the previous logged snapshot. Use adjacent log
timestamps to establish the actual interval length.

| Field | Meaning |
| --- | --- |
| desktop/pointer-only/timeout/unavailable | Successful capture-call observations by kind; thrown capture errors remain in existing worker telemetry. |
| metadata ok/error/limited | Desktop metadata outcomes; absent metadata and failed retrieval are distinct. |
| rects dirty/move/invalid | Valid clipped dirty rectangles, move destinations and unusable rectangles. |
| empty/full-rect/coalesced/protected | Valid observations without rectangles; observations with a single dirty rectangle covering the texture; DXGI coalescing and protected-content flags. |
| accumulated | Sum of DXGI AccumulatedFrames; not an independently measured dropped-frame count. |
| pointer-with-desktop/repeated-present | Desktop acquisitions also reporting pointer activity; consecutive equal nonzero LastPresentTime values within one duplication lifetime. |
| area-sum-capped avg dirty/move | Mean reported rectangle area as a percentage of the texture, summed and capped at 100% per successful metadata observation. Move coverage uses destination rectangles. |
| metadata call avg/session-max | CPU-side microseconds for metadata collection/parsing; maximum is cumulative for the worker, not an interval maximum or GPU execution time. |
| last WxH metadata N bytes | Dimensions and reported metadata bytes of the latest desktop observation. |
| dirty[...] move-dest[...] | Bounding boxes for the last successful desktop observation in the interval, in texture coordinates; right/bottom are exclusive. |
| last error | Most recent metadata failure HRESULT/status, retained even after success resumes. |

Rectangles are clipped to texture bounds before area calculations. Area sums
and bounding boxes are not exact unions of changed pixels. Two tiny updates in
opposite corners can have a full-screen bounding box, while overlapping region
areas can reach the cap without a full-screen rectangle. Coalescing may include
unchanged pixels. Empty metadata does not prove that two images are identical.
No rectangles or pixels identify the responsible process in these logs.

Expected diagnostic patterns, to evaluate together with activity/watchdog logs:

- Repeated small dirty bounds during a pause suggest a localized update source
  worth matching to visible desktop content.
- Full-size dirty rectangles or coalescing suggest broad update reporting; they
  do not establish that all pixels actually changed or that a driver is faulty.
- Mostly timeouts/pointer-only events with little desktop activity provide a
  useful opportunity to exercise verified-idle watchdog behavior.
- Metadata errors or limited observations leave region coverage unknown and
  must not be interpreted as a healthy unchanged desktop.

## Verification

`CaptureActivityTests` is part of the capture acceptance suite. It covers COM
metadata retrieval through a fake duplication object, clipping, distant small
regions, overlap, full-frame rectangles, area accounting, reusable storage,
per-interval deltas, zero metadata, the 64-KiB limit, malformed sizes, HRESULT
failure and an exception. Partial results do not contaminate rectangle totals.
Worker tests exercise a single image followed by timeouts through the fallback
wrapper and two separate worker lifetimes. SDK C assertions check the native
move-rectangle size, destination offset and method slots; Pascal checks the
structure size and real DXGI capture exercises the new calls.

Run `scripts/test.ps1` to rebuild and execute full acceptance. Evidence is kept
locally under `artifacts/dxgi-activity-tests/`. Physical performance and the cause
of the GEEKOM's repeated desktop presentations remain to be established from the
next session. Synthetic metadata tests do not reproduce a faulty graphics driver.
The separate static-quality refinement diagnostic remains intentionally open.

## Physical test

Use 0.3.188 on both peers, with the assisted GEEKOM at 4K and the existing profile
(2560x1440 encoded output). After initial settling, keep a still desktop for
60 seconds with the pointer parked, no video or visible blinking text caret.
Then move only the pointer for about 10 seconds and drag a window for about
20 seconds. Window/full-screen transitions may be checked afterwards. Note any
visible anomaly and close the session normally. The merged log and assisted
shutdown tail will contain the new diagnostics; no additional file collection
or manual developer settings are needed.

Validation on September 5, 2026: the full `scripts/test.ps1` run passed at
0.3.188, including 19 metadata assertions, both worker-restart checks, C/Pascal
ABI checks, real capture, the 23 delivery and 23 watchdog probes, GPU preparation,
H.264 hardware/software encode/decode, presentation, network, app startup, input
and crypto. The two real DXGI metadata samples in this acceptance run took
21 and 11 microseconds on the development machine; those samples do not establish
sustained overhead on the GEEKOM. Full evidence:
`artifacts/dxgi-activity-tests/acceptance-0.3.188.log`.

## Baseline and API references

The source baseline is commit `19f6186`, tagged
`codex/pre-dxgi-activity-0.3.187-20260905`. The 0.3.187 executable and four DLLs
were copied and hash-verified in
`artifacts/checkpoints/before-dxgi-activity-0.3.187/`, with `SHA256.csv`.

The bindings and metadata interpretation were checked against Microsoft's
[frame information](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_2/ns-dxgi1_2-dxgi_outdupl_frame_info),
[dirty rectangles](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_2/nf-dxgi1_2-idxgioutputduplication-getframedirtyrects),
[move rectangles](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_2/nf-dxgi1_2-idxgioutputduplication-getframemoverects)
and [move structure](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_2/ns-dxgi1_2-dxgi_outdupl_move_rect)
documentation, together with the installed Windows SDK headers.
