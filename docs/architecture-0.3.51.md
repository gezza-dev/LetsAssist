# LetsAssist 0.3.51 architecture

Version `0.3.51` retains the verified collaboration behavior from
[0.3.50](architecture-0.3.50.md) and tightens the Windows hardware H.264 path for interactive latency.

`WindowsMediaFoundationCodecApi.pas` is the isolated minimal Pascal binding for `ICodecAPI`. Before
selecting H.264/NV12 media types, the hardware encoder requires `CODECAPI_AVLowLatencyMode` to be
supported, set, and read back as enabled. It also requests `CODECAPI_AVEncCommonRealTime` and sets
`CODECAPI_AVEncMPVDefaultBPictureCount` to zero when those optional properties are supported. A
hardware transform that cannot guarantee low-latency mode fails through the existing `EVideoEncoder`
boundary and therefore selects the software fallback without affecting protocol, session, or transport.

`TFallbackVideoEncoder` additionally measures each primary `EncodeFrame` call. Two consecutive calls
longer than 750 ms retire the primary encoder and route subsequent frames through the software encoder.
The already-completed slow frame is not encoded twice. A newly configured software encoder starts its
output with the H.264 headers and key frame required by the existing receiver path.

The independent C ABI oracle validates the `ICodecAPI` COM slots and property GUIDs against the
installed Windows SDK. Pascal tests verify property application on local hardware, decoded multi-frame
output, deterministic error fallback, deterministic slow-primary fallback, worker ownership, and the
complete real-screen pipeline. Diagnostics state only applied capability names and fallback state;
they contain no pixels, device names, or shared content.
