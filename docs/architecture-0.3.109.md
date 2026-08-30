# LetsAssist 0.3.109 architecture

Version `0.3.109` stops the shell scaling sizes that the LCL already scales.
The window now measures the same as the reference application, to the pixel.

## The mistake

0.3.107 introduced a `Scaled` helper that multiplied every size by
`Screen.PixelsPerInch / 96`, on the reasoning that a window built from fixed
constants would come out half-size on a 200 per cent display. The reasoning
was wrong: the LCL already rescales a form and its children for the running
display's dpi, so values set in code live in the same design units as the form
file. Multiplying them first put every size through the factor twice.

The self-report added in 0.3.108 was telling the truth and was still
misleading. `Main window: 1368x1130` are design units; the framework then
doubled them.

## How it was settled

By measuring both windows rather than reasoning about them. Enumerating the
visible top-level windows on this display, with the measuring process made
dpi-aware first, gives:

```
Supremo        1390x1141
LetsAssist     2742x2311      before
LetsAssist     1390x1141      after
```

Two earlier attempts to measure through `Process.MainWindowHandle` returned
zeros, because for both applications that handle is not the visible window.
Enumeration by window text found the real one.

## The sizes

Plain design units now, and nothing multiplies them: a 692 by 545 client area,
with 40-pixel entries at a 19-pixel font rather than the 52 and 26 of the first
attempt. The chrome accounts for the rest — 6 pixels horizontally and about 51
vertically at this scaling.

## Verification

The window was measured against the reference side by side, on the same
display, in the same units. Session, protocol, remote session window,
heartbeat, endpoint, identity store and clipboard tests all pass.

## Wire format

Unchanged.
