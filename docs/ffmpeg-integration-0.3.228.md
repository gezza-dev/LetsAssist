# HEVC automatic mode and portable executable: 0.3.228

HEVC now requests low_power=-1 in both the initialization probe and the live
encoder. H.264 retains low_power=1. The driver-reported VDENC choice is exposed
through an optional bridge ABI v3 export and logged with applied HEVC bitrate.
Unknown is reported explicitly; automatic mode is not assumed to mean ON.
This follows successful GPU/bitrate diagnostics on the assistant PC, GEEKOM
and Skylake MacBook. It still needs a real-session check, particularly because
automatic selects OFF on GEEKOM while its earlier forced-ON mode worked.

scripts/package-portable.ps1 builds a separate Windows x64 self-extracting EXE
from the complete release package. It embeds only LetsAssist.exe and eight
DLLs, preserving the ffmpeg subdirectory. Payloads use Windows XPRESS Huffman
compression. SHA-256 and exact sizes are compiled into the launcher. Windows
system libraries and GPU drivers are not embedded.

The cache is %LOCALAPPDATA%\LetsAssist\Portable\0.3.228-<payload fingerprint>.
Every launch verifies all payload files; matching files are reused, missing or
corrupt files are repaired through temporary files and atomic replacement.
Reparse points in the created cache directories/files are rejected. A per-user
session mutex serializes extraction. The app is launched only after every
file is verified, with the cache as its working directory and arguments quoted
and forwarded. The launcher waits for the child to exit, including its normal
diagnostic drain, and returns its exit code. Logs/settings remain in the app's
existing locations. No elevation or system installation is requested.

The first portable increment retains cache directories; it does not delete
old versions or files during shutdown. --portable-extract-only is a diagnostic
switch which verifies/extracts the payload without launching the application.
Executable signing and an installer are separate distribution work.

The portable EXE contains no sources, diagnostic launchers, logs or handoffs.
The full release ZIP continues to supply matching source archives, patches,
licenses and notices separately. Keep it available with the portable download.
Build reproducibility: package-ffmpeg-integration.ps1 then package-portable.ps1.

Physical test: run the single portable EXE on both peers, test HEVC sessions
with MacBook and GEEKOM, and inspect VDENC reports and merged completion. A
second launch should reuse the extracted files. Keep the validated 0.3.227
package for rollback; the portable cache is separate from that installation.

## Validated reference release
The user approved 0.3.228 after MacBook LAN/mobile and GEEKOM LAN sessions.
Both assisted caches matched all nine original runtime files by size and SHA-256.
All three sessions used HEVC QSV auto (VDENC OFF), with dynamic bitrate changes,
no encoder rebuilds and complete declared diagnostic snapshots.
The current distribution is LetsAssist-0.3.228.zip and
LetsAssist-0.3.228-portable.exe. scripts/package-release.ps1 builds both and
refreshes artifacts/bin, preserving the required ffmpeg DLL subdirectory.
The earlier experimental packages remain local rollback archives.
