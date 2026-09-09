# Experimental FFmpeg integration: 0.3.221

The mobile 0.3.220 session switched from direct GPU input to the compatibility
encoder after 837 frames with a generic input/timestamp/state error. A targeted
test reproduces that exact error on the previous adapter by submitting two
frames with the same timestamp. The original session did not log the offending
timestamp, so its precise trigger remains unproven.

The FFmpeg adapter now separates capture metadata from codec presentation time.
For each accepted input it submits max(capture timestamp, previous codec PTS+1).
An already increasing timestamp is unchanged, and idle gaps are preserved.
Repeated or backwards timestamps use the next millisecond. The original capture
frame is never modified. No frame is inserted or discarded by this mapping.
Packets carry the monotonic codec PTS. Capture-to-output age derived from those
packets can differ by the recorded adjustment; it should not be interpreted as
an exact original capture timestamp for adjusted frames. Existing age guards
handle a PTS slightly ahead of the current clock without unsigned underflow.

State is committed only after successful native input acceptance. An EAGAIN
retry reuses the same candidate PTS. Configure/reset clears the sequence; an
exhausted signed timestamp range remains an error. Invalid capture timestamps
above Int64 maximum are rejected before normalization. The policy is local to
the FFmpeg adapter and applies to direct GPU, NV12 memory and BGRA memory input;
the standard Media Foundation backend, capture pacing and bitrate policy are
unchanged. Keyframe requests on repeated timestamps remain effective.

Logs record original capture PTS, submitted codec PTS, adjustment and count for
the first eight corrections and every hundred thereafter. Existing cumulative
telemetry includes total corrections and the last capture/codec pair. Logging
does not submit video or wake an idle encoder.

The native bridge remains strict. Its shared submission guard distinguishes
draining, negative/non-increasing PTS and invalid keyframe flags, reporting PTS,
last accepted PTS, frame count, key flag, draining state and input mode. GPU
resource absence and wrong input mode have separate errors. Device identity,
geometry, buffer bounds and mapping checks remain in force. ABI v3 is unchanged.
The 0.3.219 compatibility path and existing hardware/software fallbacks remain
available for genuine resource or encoder failures.

Validation includes a pre-fix failure saved locally, then actual QSV encoding
and MF decoding of repeated/backwards timestamps, a simulated 90-second media
gap, keyframe/rate changes, invalid-range input and two resets per input mode.
Each sequence produces exactly 12 frames, two IDRs and five timestamp corrections;
direct GPU stays at zero readback. Native C-entry tests bypass the adapter and
verify strict duplicate/backwards/negative/key/draining errors. Existing color,
geometry, GPU ownership, device-change fallback and worker lifecycle tests remain.
The media timestamp jump is not a 90-second real-time GPU-idle test.

Build: scripts/build-ffmpeg-integration.ps1 (-TimestampOnly selects the new cases).
Package: scripts/package-ffmpeg-integration.ps1, isolated under
artifacts/ffmpeg-integration-221. Prior packages and the approved runtime are
preserved. Matching source archives and licenses are included.

Physical validation: repeat mobile drag, a real pause of at least 90 seconds,
resume, disconnect and reconnect using the FFmpeg launcher on GEEKOM and the
Standard launcher on the assistant. Review whether direct GPU remains True
throughout, whether corrections were logged, and any newly specific native
error. A successful run verifies the tested scenario, not the unlogged historical
trigger with certainty.
