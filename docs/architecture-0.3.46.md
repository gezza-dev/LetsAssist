# LetsAssist 0.3.46 architecture

Version `0.3.46` retains the verified collaboration and cursor paths from
[0.3.45](architecture-0.3.45.md) and adds the Media Foundation asynchronous-event contract to the
isolated hardware H.264 capability gate.

After activating each hardware transform and applying `MF_TRANSFORM_ASYNC_UNLOCK`,
`WindowsMediaFoundationEncoderDiscovery` now requests `IMFMediaEventGenerator` and performs a
nonblocking `GetEvent`. Both a queued event and the expected `MF_E_NO_EVENTS_AVAILABLE` result prove
that the event interface and ABI are callable without waiting. Counts for enumerated, activated,
asynchronous, and event-driven transforms are logged without device names or identifying data.

The binding includes the transform event identifiers needed by the future adapter:
`METransformNeedInput`, `METransformHaveOutput`, `METransformDrainComplete`, and
`METransformMarker`. No asynchronous callback or worker lifetime is introduced yet.

The production capture and encoding worker still uses the established synchronous software encoder.
Hardware transforms receive no screen pixels in this increment; any activation, driver, or event
interface failure leaves session availability unchanged. The next isolated hardware step must
configure media types and drive a synthetic frame through the event contract before hardware is
eligible for a real session.
