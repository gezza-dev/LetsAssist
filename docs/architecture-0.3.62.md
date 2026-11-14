# LetsAssist 0.3.62 architecture

Version `0.3.62` retains the D3D11 BGRA-to-NV12 and DXGI hardware-encoder input introduced in
`0.3.61` and removes network round-trip latency from the assistant's perceived cursor position.

After remote input capture is activated, each valid pointer event is normalized by `MainForm` and sent
to the assisted peer as before. The same normalized coordinates are also applied immediately to the
assistant-side cursor overlay. The local Windows pointer remains hidden only over the proportional
remote image, so exactly one pointer is visible and it follows the local physical mouse without waiting
for an assisted-peer cursor-state response.

Returned cursor state remains authoritative for visibility, shape, native dimensions, and hotspot.
During active movement it can update those properties without replacing the locally predicted
position. After 150 ms without a local pointer event, prediction expires and the returned remote
position resumes ownership, correcting clamping, remote application behavior, or any divergence.
Prediction is cleared immediately when input capture, control, the window, or the video session ends.

No wire payload changed. H.265/HEVC remains a later negotiated video capability.
