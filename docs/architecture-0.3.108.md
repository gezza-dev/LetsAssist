# LetsAssist 0.3.108 architecture

Version `0.3.108` brings the main window to the reference proportions.

## The measurement

0.3.107's window came out **1800x1040** physical pixels; the reference
application's is about **1368x1130** on the same display. Wider and shorter,
which is what read as oversized.

Rather than deduce this from the screenshot, the application now reports it:

```
Main window: 1368x1130 at 192 dpi (200% scaling)
```

That line stays. A window built from scaled constants on a display whose
scaling is not the developer's should be able to say what it actually became,
and one launch settles a question that guessing would not.

## The layout

The baseline constants are now 684 by 565, doubled by `Scaled` at 200 per cent
to land exactly on the reference size. The window is narrower and taller than
before, so the two columns are centred in the space between the header and the
status bar instead of hanging from the top: the reference carries a
promotional panel in the room below, and without one a top-anchored block
leaves the window looking unfinished.

## Verification

Session, protocol, remote session window, heartbeat, endpoint, identity store
and clipboard tests all pass. The application was launched and its own log read
back to confirm both the size and a clean start.

The two capture tests noted in 0.3.107 still cannot run in this Remote Desktop
session, for the same reason and with the same standing: they use none of the
units these releases change.

## Wire format

Unchanged.
