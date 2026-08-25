# LetsAssist 0.3.41 architecture

Version `0.3.41` retains the Per-Monitor V2 collaboration path from
[0.3.40](architecture-0.3.40.md) and adds isolated Windows hardware H.264 capability discovery.

`WindowsMediaFoundationEncoderDiscovery` initializes COM and Media Foundation locally, enumerates
video-encoder transforms whose output subtype is H.264, releases every returned activation object,
and shuts down its temporary runtime state. The GUI logs only the number of matching transforms, or
a content-free enumeration error. A zero result and any discovery failure select the existing
software fallback without preventing application startup.

Hardware Media Foundation transforms are asynchronous. This increment therefore does not activate
one inside the existing synchronous encoder class. The production capture, NV12 conversion,
encoding, framing, adaptive bitrate/resolution, and QUIC paths are unchanged. A later increment can
add an asynchronous encoder adapter without weakening the verified software path.

The Pascal binding test checks the `MFT_REGISTER_TYPE_INFO` ABI and performs real hardware H.264
enumeration. The application test also requires the capability diagnostic to be linked into the
built executable and repeats normal startup, certificate reuse, and shutdown.
