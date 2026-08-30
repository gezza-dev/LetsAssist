# LetsAssist 0.3.90 architecture

Version `0.3.90` adds **F13** as a second full-screen toggle on the assistant's
remote session window.

## Why

The assistant is reached over Remote Desktop from a Mac mini, where macOS
claims F1-F12 for its own functions. F11 is swallowed before it can reach the
RDP session, so the keyboard route into full screen did not exist on that path
at all — which matters right now, because the leading hypothesis for the
0.3.88 decoder collapse is video-window recreation, and F11 is how a tester
recreates it.

## What changed

`FormKeyDown` and `FormKeyUp` route through `IsFullScreenToggleKey`, which
accepts `VK_F13` and `VK_F11`. Both are consumed locally and neither is
forwarded to the assisted machine, exactly as F11 alone was before.

F11 is deliberately kept rather than replaced. On the Mac-hosted RDP path it
cannot fire anyway, so keeping it costs nothing; on a plain Windows keyboard —
most of which have no F13 key at all — it remains the only one that can. The
on-screen button reads `Full screen (F13)` because that is the key the current
tester can actually press, and the status line names both.

## Verification

`RemoteSessionFormTests` drives the form directly: F13 enters full screen, F13
leaves it, F11 still does both, and the key is zeroed on the way out so it
cannot reach the assisted machine as remote input. No mutation check was run
for this one — the test presses the key and asserts the window state, so the
link between change and assertion is direct rather than inferred.

## Wire format

Unchanged.
