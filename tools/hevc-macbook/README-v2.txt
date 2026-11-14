HEVC MacBook Diagnostics v2 - GPU input and dynamic bitrate

Extract the entire ZIP into a NEW folder, close LetsAssist and run
Run-Diagnostics.cmd. No administrator rights or installation are needed.
Keep the ffmpeg subfolder intact. Send the complete timestamped Reports folder.
Four isolated cases, each limited to 60 seconds, test HEVC low_power=0:
memory-input control 640x360, direct GPU 1920x1080 and 2304x1440 with GPU
decoding, and direct GPU 2304x1440 with software decoding.

Each case encodes 90 synthetic frames at nominal 24 FPS, requests bitrate
2 -> 1 -> 4 Mbps, checks independent driver parameter readback, and requests
an immediate IDR at frame45. Counts, decoded colors/dimensions/timestamps,
fresh-decoder IDR recovery and encoder reopening are checked.
Direct GPU cases require zero encoder readback and zero CPU/fallback input.
Decoder readback for pixel verification is intentional and is separate.
Synthetic textures are uploaded from CPU; these tests verify the encoder's
GPU-input path, not screen capture or end-to-end desktop performance.

The diagnostic uses isolated copies of the 0.3.227 bridge and test harness.
Only the private diagnostic bridge changes HEVC low_power from 1 to 0 and
forwards detailed logs. LetsAssist source and application packages are unchanged.
Do NOT copy this diagnostic DLL into LetsAssist. A successful bitrate readback
confirms applied parameters, not a guaranteed measured network bitrate.

Exact adapted diagnostic sources and the original runtime sources/licenses
are included in sources/. Reports may contain expected failures on this GPU.
No screen content is captured or sent; no drivers/settings are modified.
