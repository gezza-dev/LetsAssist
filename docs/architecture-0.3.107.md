# LetsAssist 0.3.107 architecture

Version `0.3.107` replaces the main window with the minimal one, moves the
bench controls out of it, and starts listening on its own.

## The window

Two columns. On the left the machine's own identity — its ID and the temporary
password for this run, both read-only — with a link that copies them together.
On the right the remote field and one button. A gear at the top right, a status
line along the bottom, and nothing else.

It is built in code rather than from a form file, for the same reason the
password prompt is: what matters about it is a small set of deliberate sizes.
The identity and the remote address are the two things a person reads or types
under pressure, often copying digits off another screen or dictating them over
a telephone, so their fields are 52 pixels tall with a 26-pixel font instead of
the default's cramped 21 and 12. A form designer would let those drift back to
the default on the next edit.

Every size is written for 96 dpi and scaled at construction. The development
assistant runs at 200 per cent through a Retina Remote Desktop session, where
an unscaled window would come out half the size intended — the opposite of the
point.

## The remote field

It takes whatever the operator was told. Nine digits is the shape of a
LetsAssist identity; anything else is treated as an address. The identity is
what this application will publish once a rendezvous service exists to resolve
it, and until then entering one is answered plainly rather than failing to
connect for reasons nobody can see.

That keeps the window in its final form now, with a single seam behind it for
the rendezvous to fill.

## The bench controls

They are moved, not rebuilt. The main form still owns them and every handler
they already had keeps working; only their parent changes, to a diagnostics
window behind the gear. That leaves several thousand lines of tested behaviour
untouched, which a rewrite would not have.

Most of them are meant to disappear. The log already goes to
`LetsAssist-session.log`, the video profile is to become automatic from the
measured bandwidth and both peers' hardware, and the bench buttons belong to a
phase of the project that is ending. Monitor selection is the one that stays,
and it will move to a settings page of its own.

The remote-screen preview is gone rather than moved. The picture belongs in the
remote session window, and a second live copy cost a full frame conversion per
tick for no one's benefit.

## Listening

A receiver that has to be started by hand is a receiver that is not there when
someone calls for help, so the application listens as soon as it is running.

## Verification

The tests that touch what changed all pass: session, protocol, remote session
window, heartbeat, endpoint, identity store and clipboard. The application was
launched and its own session log read back — the shell builds without an
exception and reaches `Listening: UDP port 45820` unaided.

Two capture tests cannot pass in the Remote Desktop session running here:
Desktop Duplication reports no attached output matching the selected monitor.
They passed in this same session earlier today, they use none of the units this
release changes, and they are the same class of Remote Desktop fragility
already handled once for the real-screen H.264 test. Making them
session-aware is a small follow-up, not part of this change.

## Wire format

Unchanged.
