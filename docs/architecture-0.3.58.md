# LetsAssist 0.3.58 architecture

Version `0.3.58` retains the quality-safe adaptive streaming and source-sized cursor transport from
`0.3.57` and corrects the final assistant-side scaling stage.

The dedicated remote-session `TImage` continues to center and proportionally fit the complete decoded
desktop, preserving its aspect ratio with letterbox or pillarbox margins. It now explicitly selects
Lazarus `amOn` antialiasing. On Windows, the LCL maps this setting to the HALFTONE `StretchBlt` mode
instead of the default COLORONCOLOR mode, so text, diagonal lines, icons, and window borders are
resampled rather than converted into visibly enlarged or discarded pixel blocks.

This change affects presentation only. The stream remains at the source resolution unless the existing
quality-safe congestion policy confirms simultaneous severe network and receiver pressure. Cursor size,
input-coordinate normalization, H.264 encoding, and the adaptive feedback format are unchanged.
