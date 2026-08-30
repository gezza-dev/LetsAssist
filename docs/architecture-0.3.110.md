# LetsAssist 0.3.110 architecture

Version `0.3.110` gives the remote desktop the whole viewer window and opens
that window by itself.

## What the viewer looked like

A 48-pixel panel of buttons was docked permanently above the picture, and a
bare label sat below it. Both were designed into the form file. The picture
got what was left.

## What it looks like now

The system title bar is at the top, a status bar at the bottom, and between
them the remote desktop fills the window edge to edge. The session actions -
control, full screen, disconnect - float on a bar over the top centre of the
picture, and a small tab under that bar hides and restores it. The tab points
the way it will move the bar.

The actions are the same three controls, reparented rather than rebuilt. Each
already had a handler wired from the main form and code elsewhere that enables
and disables it; moving them keeps all of that working, which was the point.
The key-frame command moved with them and is hidden: it is a bench tool, not
something an operator needs on a toolbar, and the code that clicks it still
finds it. The captions on the visible actions are now Italian, matching the
shell the main window got in 0.3.107.

## Opening on its own

The viewer used to appear when the first decoded frame arrived, as a side
effect of a flag passed with the picture. A session that was slow to produce
video showed nothing at all, which is what 0.3.105 ran into.

It now opens when the session reaches `ssReady` on the assistant, and asks for
control in the same breath. That request previously hung off the bench
checkbox for automatic consent and logged itself as a test mode; there is
nothing to decide on the assistant's side, because the assistant asked for the
session and typed the one-time password to get in.

The assisted peer still grants control through the automatic-consent checkbox,
which is now on the diagnostics page. Whether handing out the password should
be the whole of the assisted peer's consent is a security decision, not a
layout one, and is left as it stands.

## Tests

`RemoteSessionFormTests` checks that the designed strip is gone, that the
video panel fills the window, that the status line lives in a bottom status
bar, that all three actions sit on the floating bar over the video with the
bench command hidden, and that the tab collapses and restores the bar with the
tab tracking it. Both new behaviours were mutation-tested: emptying the
collapse handler and leaving the designed strip visible each fail with the
assertion that names them.

`test-app.ps1` checks the shipped binary for the new captions and for the
control request that is no longer a test mode.

## Not done here

The reference viewer puts icons on its bar; these are text captions, because
the project has no icon resources yet. A file manager appears in the
reference's toolbar and has no counterpart in LetsAssist, so no button was
added for it.
