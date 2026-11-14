# LetsAssist 0.3.75 architecture

Version `0.3.75` adds explicit local Windows display-session labels to the
video telemetry. Each peer reports whether it is running in the interactive
physical console or in a Remote Desktop (RDP) session, based on
`SM_REMOTESESSION`.

The label is attached to sender capture-rate and assistant presentation-rate
logs. This makes it possible to compare the same workload in four controlled
combinations (console/RDP on each peer) without changing the video pipeline or
the negotiated feedback format. Capture and presentation FPS remain measured
independently: a gap between encoded and displayed FPS is therefore visible as
a receiver-side presentation bottleneck rather than being attributed to the
network automatically.

No capture backend behavior changes in this step. Desktop Duplication remains
preferred on console sessions and the existing GDI path remains selected for
RDP sessions.
