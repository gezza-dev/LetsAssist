LetsAssist 0.4.1 - validated Lazarus GUI

Extract the ZIP into a separate folder on each computer and close older instances.
Run LetsAssist.exe directly on BOTH peers. Without video environment overrides,
it automatically selects the compatible codec and prefers hardware acceleration.
Start-LetsAssist-Auto.cmd explicitly selects automatic mode even if environment
variables were previously configured.

Automatic selection:
- HEVC when the assisted peer passes encoder initialization and the assistant
  passes hardware or software decoder initialization; otherwise H.264.
- H.264 encoding: matching GPU encoder -> hardware memory input -> x264 -> MFT compatibility.
- FFmpeg decoding: D3D11VA GPU -> software, with final MFT compatibility for H.264.
- The actual selected codec and fallback events are recorded in the session logs.

Diagnostic launchers (optional):
Start-LetsAssist-HEVC.cmd: request HEVC, subject to peer capability negotiation.
Start-LetsAssist-FFmpeg.cmd: select H.264 with FFmpeg hardware preference.
Start-LetsAssist-x264.cmd: force H.264 software encoding (no encoder fallback).
Start-LetsAssist-Standard.cmd: force the previous H.264 MFT compatibility path.

HEVC cannot change to H.264 during an active video stream. If all HEVC encoder
backends fail, reconnect using the H.264 launcher. HDR/Main10 are not supported.
The capability probe does not guarantee every resolution or driver state.
This package supports Windows x64, QSV encoding and D3D11VA decoding; other GPU
encoder backends AMF/NVENC are present but hardware validation is pending. Native builds for other operating systems remain pending.

A private Intel VPL dispatcher is included in ffmpeg/libvpl.dll. No installation
or System32 changes are required. Hardware acceleration still requires suitable
GPU drivers. Software x264 does not require a separately installed Intel VPL
package. The FFmpeg path does not use Microsoft HEVC Video Extensions.

The x264 preset is veryfast/zerolatency, four threads, without B-frames/lookahead
or filler. GPU capture may still prepare pixels before readback to the CPU.
FFmpeg/x264 source archives, patch, licenses and build recipes are included,
as are the exact MIT-licensed private VPL dispatcher source and license.
No handoff files, private test registry, credentials or session logs are included.

For the physical test, run automatic mode on both peers, then check LAN/mobile,
movement and long pauses. Test one peer in H.264/x264 mode for compatibility.
After Disconnect, allow log cleanup to finish. Progressing diagnostic transfers
can now run for up to 120 seconds; five seconds without progress ends the wait.
Keep the validated 0.3.228 package for rollback.

Intel HEVC QSV uses low_power=-1; its logs report the runtime VDENC choice.
The separate portable EXE embeds only the application and eight runtime DLLs.
Matching sources and licenses remain in this full release package.

AMD AMF and NVIDIA NVENC are now included alongside Intel QSV for H.264/HEVC.
Automatic GPU input follows the capture adapter. Driver support is required.
Physical validation on AMD/NVIDIA remains pending. 0.3.228 is the validated rollback.

The Remote ID or address field is editable and offers the ten most recently used
connection targets. History persists per user; passwords are never saved there.

0.4.1: Diagnostic log sharing is off by default. Enable it on the assisted computer in Settings > Diagnostics before connecting. The technician's own preference does not affect collection.
