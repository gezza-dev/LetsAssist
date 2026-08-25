# LetsAssist 0.3.47 architecture

Version `0.3.47` retains the verified application behavior from
[0.3.46](architecture-0.3.46.md) and advances the isolated hardware H.264 gate from interface probing
to stream readiness.

The automated test activates every hardware H.264 transform, applies the asynchronous unlock and
low-latency attributes, configures a 1280x720 progressive H.264 output at 30 FPS and 2 Mbit/s, and
configures the corresponding NV12 input. It then sends the begin-streaming and start-of-stream
messages and consumes Media Foundation events until `METransformNeedInput` arrives. A two-second
bounded timeout prevents a nonresponsive driver from blocking the suite.

Each test transform is flushed, sent end-streaming, shut down through `IMFActivate`, and released.
No screen pixel or synthetic sample is submitted in this increment. The GUI startup retains the
lighter activation/event-interface probe, and the production worker continues to select the verified
synchronous software encoder.

Hardware selection remains ineligible for real sessions until a synthetic NV12 sample produces
H.264 output through `METransformHaveOutput`, drain completes, and that output passes the existing
software decoder.
