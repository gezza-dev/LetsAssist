# LetsAssist 0.3.45 architecture

Version `0.3.45` retains the verified collaboration and cursor paths from
[0.3.44](architecture-0.3.44.md) and advances hardware H.264 support through an isolated activation
gate.

`WindowsMediaFoundationEncoderDiscovery` now treats each object returned by `MFTEnumEx` as an
`IMFActivate`, requests `IMFTransform`, reads `MF_TRANSFORM_ASYNC`, applies
`MF_TRANSFORM_ASYNC_UNLOCK` when required, and calls `ShutdownObject` before releasing the activation
array. Counts for enumerated, successfully activated, and asynchronous transforms are logged without
device names or other identifying data. A zero-device result remains valid.

The production capture and encoding worker still instantiates the established synchronous software
encoder. No hardware transform receives pixels in this increment, so an activation or driver failure
cannot weaken session availability. The next hardware increment must add the Media Foundation event
contract and keep an automatic software fallback.

The binding test activates every locally enumerated hardware encoder and requires each activated
transform to declare asynchronous processing. The existing real software encode/decode and session
regressions remain mandatory.
