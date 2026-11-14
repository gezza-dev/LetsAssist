# Automatic codec selection and private dispatcher: 0.3.227

Launching LetsAssist.exe without video environment overrides now selects
FFmpeg automatically. Start-LetsAssist-Auto.cmd explicitly selects the same
policy even if the parent environment contains older overrides.

The startup HEVC initialization probe advertises encoder and decoder
capabilities separately. The existing role-aware negotiation selects HEVC
only when the assisted peer can initialize QSV HEVC and the assistant can
initialize a hardware or software HEVC decoder. Otherwise it selects H.264,
including when connecting to older H.264 peers. The probe is at 640x360 and
does not guarantee all resolutions or recovery from later driver failures.

H.264 tries QSV GPU input, QSV memory input, then x264 and the retained MFT
compatibility path. Decoder preference is FFmpeg D3D11VA, FFmpeg software,
then H.264 MFT compatibility. Actual initialization failures trigger the
fallback; finding a codec by name is not treated as proof of hardware support.
HEVC keeps its same-codec GPU/memory and decoder GPU/software fallbacks.
Live HEVC-to-H.264 switching is not part of this change.

Environment overrides remain diagnostic controls: h264/hevc/auto codec,
ffmpeg-qsv/ffmpeg-x264/auto/mft encoder, ffmpeg/auto/mft decoder. Forced x264
disables HEVC advertisement even with a conflicting HEVC override. Selecting
MFT on either side of the local pipeline disables the local HEVC probe.
The Standard launcher now explicitly selects MFT rather than clearing values.

The package includes a private libvpl.dll built from Intel's MIT-licensed
dispatcher at commit 674d015bcb294bc39fa276e99a652ea045423e82. It lives beside
the FFmpeg libraries, whose loader uses the private DLL directory. The
dispatcher has only Windows system/UCRT imports; the compiler runtimes are
linked statically. Exact dispatcher source and license accompany the package.
No System32 DLL is copied, replaced or installed. Intel GPU runtimes still
come from the graphics driver, but x264 does not require an installed Intel
dispatcher or a working Intel GPU. Other GPU encoder backends and operating
systems are not added by this Windows x64 increment.

Reproduce: scripts/build-private-vpl.ps1, then
scripts/package-ffmpeg-integration.ps1 -ReuseValidatedCodec with the verified
0.3.225 FFmpeg runtime artifacts. The existing codec/bridge binaries are reused.
tests/FFmpegPrivateDependencyTests.cpp checks the actual loaded dispatcher
path with restricted DLL search and opens x264. VideoBackendPolicyTests checks
default selection and overrides; SessionTests covers role-aware negotiation
and H.264 compatibility. Real codec tests exercise the new private dispatcher.

Physical test: run LetsAssist.exe directly on both updated peers, first LAN
then mobile. Logs should show the policy, HEVC probe and negotiated codec.
Repeat with the H.264 or x264 launcher on the assisted peer and automatic on
the assistant. Also check the 0.3.226 diagnostic drain during normal disconnect.
Deployment on a machine without Intel hardware remains a physical test target.
