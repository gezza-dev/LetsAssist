# LetsAssist 0.3.27 architecture

Version `0.3.27` retains the assisted-screen cursor overlay from
[0.3.26](architecture-0.3.26.md) and completes the phase-5 requirement for an always-visible local
session indicator.

The Windows receiver owns a small top-center layered window for the ready-session lifetime. It shows
`LetsAssist session active` before control is granted and `LetsAssist remote control active` while
the authenticated assistant can inject input. The indicator remains topmost when the Lazarus window
is covered, does not activate, does not appear in Alt+Tab, and uses `WS_EX_TRANSPARENT` so pointer
events pass to the application beneath it.

`WDA_EXCLUDEFROMCAPTURE` keeps the local safety indicator out of both Desktop Duplication and GDI
capture on supported Windows versions. A diagnostic warning is emitted at startup if Windows rejects
that exclusion. Disconnect, failure, or application shutdown hides or destroys the window.

The indicator is Windows-specific and does not alter the transport-independent protocol beyond exact
patch-version negotiation.
