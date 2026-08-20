# LetsAssist 0.3.6 architecture

Version `0.3.6` retains the 10 FPS, 2 Mbit/s, 1280x720 low-latency baseline from
[0.3.5](architecture-0.3.5.md) and addresses two observations from its two-peer test.

The video wire sink now queries transport-independent session state before forwarding encoder output.
Once the receiver leaves `Ready`, late frame or drain output is ignored because the QUIC video stream
is already closing. This closes the race between a peer-initiated disconnect and capture-worker
shutdown without hiding encoder or transport failures during an active session.

The latest-frame GUI sampler now runs at 20 Hz rather than the same 10 Hz cadence as the decoder.
This avoids phase-lock replacement when decoded frames arrive just after a display tick while keeping
the single-slot bounded handoff.

Remote control remains deliberately non-elevated. The receiver logs that Windows UIPI can block input
to elevated applications, UAC prompts, and the secure desktop even while protocol permission remains
granted. Elevated desktop support requires a future privileged broker or service; the application does
not elevate itself automatically.
