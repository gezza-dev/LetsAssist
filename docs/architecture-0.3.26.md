# LetsAssist 0.3.26 architecture

Version `0.3.26` replaces the ineffective cursor display-counter lease from
[0.3.25](architecture-0.3.25.md) with an explicit local assisted-screen overlay.

`ShowCursor` changes the display state associated with the calling thread and cannot reliably make a
cursor owned by another application's input queue visible. The receiver now renders the current
transport-neutral cursor shape at the injected system position in a small topmost Win32 layered
window while control is granted. The window is non-activating, absent from Alt+Tab, and transparent
to pointer input, so applications underneath continue to receive the injected events.

The overlay uses `WDA_EXCLUDEFROMCAPTURE` so it is visible on the assisted monitor but omitted from
the desktop capture. The authenticated cursor channel continues to supply the cursor shown in the
assistant preview. Revocation, disconnection, and shutdown hide or destroy the local overlay.

The implementation remains confined to the Windows platform layer. Common input, session, transport,
and protocol units are unchanged except for the exact patch-version negotiation.
