# LetsAssist 0.3.25 architecture

Version `0.3.25` retains the authenticated independent cursor channel from
[0.3.24](architecture-0.3.24.md) and makes remotely injected pointer movement visible on the assisted
Windows desktop.

The receiver acquires a cursor-visibility lease on its GUI thread only while remote control is
granted. If Windows reports the cursor hidden, the lease increments the documented `ShowCursor`
display count until it reaches the visible range. It records the exact number of increments and
reverses them when control is revoked, the connection closes, or LetsAssist exits. Repeated acquire
and release operations are idempotent and the adjustment loop is bounded.

Input injection, cursor-state publication, video capture, and cursor compositing remain separate.
The change is Windows-specific and introduces no platform dependency into common protocol or session
units.
