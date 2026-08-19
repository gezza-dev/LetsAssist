# Video encoder contract

The common video layer has no Windows or network dependency. `IVideoEncoder` accepts owned capture
frames synchronously and emits zero or more encoded packets to `IEncodedVideoPacketSink`. A packet can
represent codec configuration, a key frame, a regular frame, or end of stream.

Both callbacks borrow their input only for the duration of the call. A sink that retains data must
copy it. Producers explicitly clear temporary encoded buffers after delivery, just as the capture
worker clears BGRA buffers after its frame sink returns.

`TVideoEncodingPipeline` adapts `ICaptureFrameSink` to an encoder and downstream packet sink. It keeps
transport-neutral counters for submitted frames, produced packets, encoded bytes, and timestamps.
`Finish` drains exactly once; destruction resets the encoder but deliberately does not emit output.

The first supported codec identifier is H.264. The contract does not prescribe Media Foundation,
MsQuic, packet framing, or a remote renderer. Those remain isolated platform and transport concerns.
