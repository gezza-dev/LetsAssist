# LetsAssist 0.3.70 architecture

Version `0.3.70` stabilizes adaptive sender bitrate changes on the GPU capture path. A bitrate-only
encoder reset now preserves the compatible D3D11 BGRA-to-NV12 converter and reattaches its DXGI device
manager to the new Media Foundation transform. The converter is recreated automatically when the
encoded dimensions change.

This avoids a transient bitrate change turning into a permanent CPU color-conversion fallback at high
desktop resolutions. Resolution changes still intentionally rebuild the converter because the processor
geometry is part of its configuration. The wire protocol and assistant presentation remain unchanged
from `0.3.69`.
