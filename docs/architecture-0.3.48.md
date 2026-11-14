# LetsAssist 0.3.48 architecture

Version `0.3.48` retains the verified application behavior from
[0.3.47](architecture-0.3.47.md) and advances the isolated hardware H.264 gate through one complete
asynchronous input/output/drain cycle.

After `METransformNeedInput`, the test creates a 1280x720 NV12 sample with deterministic luma and
chroma planes, assigns timestamp and duration, and calls `ProcessInput`. It then requests drain and
consumes events for up to five seconds. `METransformHaveOutput` drives `ProcessOutput`; the expected
initial `MF_E_TRANSFORM_STREAM_CHANGE` is handled by selecting the transform's revised output type and
waiting for the next output event. Success requires a nonempty contiguous H.264 sample and
`METransformDrainComplete` from every enumerated hardware encoder.

The sample is synthetic and never enters the network or GUI. The production capture worker still
uses the synchronous software encoder. Hardware selection remains disabled until the returned H.264
is validated by the decoder and the event-driven adapter supports repeated frames, reset, errors, and
automatic fallback.
