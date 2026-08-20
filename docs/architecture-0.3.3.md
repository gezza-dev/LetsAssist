# LetsAssist 0.3.3 architecture

Version `0.3.3` adds the authenticated session boundary for future remote input. The assistant may
request control only after the session is ready. The receiver may grant or deny that request, and
either endpoint may revoke an active grant immediately. Disconnect, transport reset, or a new session
always clears pending and active permission.

The platform-neutral `LAI1` input records travel inside the authenticated reliable control stream. An isolated Windows
injector maps normalized pointer events and a bounded HID keyboard subset to `SendInput`, starts
disabled, and releases held buttons/keys on disable. Its automated tests use a mock native sender and
therefore inject no real input. The GUI emits events only from the proportional remote-preview image;
letterbox/pillarbox margins are rejected and coordinates are normalized to the receiver's primary monitor.

The receiver's visible control button and the assistant's stop button both revoke permission. Test mode
automatically grants an authenticated control request, matching its automatic connection-consent policy.

Screen video behavior is unchanged from [architecture 0.3.2](architecture-0.3.2.md).
