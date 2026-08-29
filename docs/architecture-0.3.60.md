# LetsAssist 0.3.60 architecture

Version `0.3.60` retains the deferred D3D11 surface path introduced in `0.3.59` and removes a separate
assistant-side presentation bottleneck exposed by the physical two-peer test.

Remote cursor state continues to travel independently of H.264. The assistant now presents it through
a small capture-excluded, input-transparent Windows overlay positioned over the proportional video
rectangle. Moving the cursor changes only that overlay's position; it no longer copies, composites,
and reassigns the complete decoded desktop bitmap for every cursor update. Cursor dimensions and
hotspot are scaled using the same factor as the remote desktop, preserving the accepted 0.3.59 size.

For each decoded video frame, `MainForm` loads the Lazarus interface image directly into the retained
base bitmap. The former temporary bitmap and the full-size cursor-composition bitmap are removed from
the dedicated-window path. The remaining image assignment and HALFTONE stretch preserve the accepted
proportions and antialiasing behavior.

The sender still materializes the newest selected D3D11 texture and performs BGRA-to-NV12 conversion in
CPU memory. Direct D3D11 video processing and DXGI-surface submission to the Media Foundation hardware
encoder remain the next zero-copy stage. H.265/HEVC remains a later negotiated capability with H.264
fallback.
