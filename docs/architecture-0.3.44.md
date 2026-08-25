# LetsAssist 0.3.44 architecture

Version `0.3.44` retains the durable assisted-screen overlay from
[0.3.43](architecture-0.3.43.md) and corrects the local I-beam's contrast.

The Windows I-beam is a monochrome AND/XOR cursor. Evaluating that mask over the overlay's nearly black
transparency color key can produce an almost entirely white visible glyph, which disappears over light
edit controls even though it is present. After drawing the system I-beam, the Windows-only overlay
extracts its non-key mask, paints a one-pixel white outline, and paints the original mask black. The
result remains legible over both white and dark application content. Other system cursor shapes are
left unchanged.

The overlay remains capture-excluded, input-transparent, non-activating, and selected-monitor aware.
The automated surface gate now requires both black and white I-beam pixels in addition to its existing
visible-pixel and non-rectangle checks. Preview composition and all common layers remain unchanged.

No application field changes beyond exact patch-version negotiation.
