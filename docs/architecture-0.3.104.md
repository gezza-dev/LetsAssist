# LetsAssist 0.3.104 architecture

Version `0.3.104` makes a crash leave evidence, and stops a presentation
failure from being fatal. It is a diagnostic release: the 0.3.102 and 0.3.103
assistant crashes could not be investigated because nothing survived them.

## The obstacle

The GUI keeps its log in a memo fed by a queue that the UI timer drains.
Anything still queued when the process dies is lost, and so is the memo. Both
assistant crashes therefore produced no record at all — the only evidence was a
fragment the project owner read off the screen before the window closed.

Two things change that. Every log line is now also appended to
`LetsAssist-session.log` beside the executable, written and closed per line so
a killed process cannot leave it half-written, and written **before** the line
is queued for the memo. And `Application.OnException` now writes the class,
message and sender of anything that escapes an event handler straight to that
file rather than through the queue, which by then may never be drained again.

## The guard

The GUI presentation block — materialise, build the raw image, hand it to the
form — is now wrapped. Losing a frame is a visible fault; losing the process
loses the session and the log that would have explained it. A failure is
reported once so a persistent one does not bury everything else.

It also refuses an empty pixel buffer explicitly rather than dereferencing
`Frame.Pixels[0]`. That should be unreachable, since a frame carries either
pixels or a surface to materialise them from, but a fatal access violation is
too high a price for being wrong about it.

That block only became load-bearing when 0.3.102 stopped building the D3D11
presenter in a Remote Desktop session, and it has taken the assistant down
twice since.

## What this does not do

It does not fix the crash. 0.3.103 fixed one real defect on the way — the
decoded-surface readback had never worked on the hardware path — and the crash
outlived it, so there is at least one more. This release is what makes the next
report diagnosable: either the session survives with
`Assistant GUI presentation failed:` naming the fault, or it still dies and
`LetsAssist-session.log` holds the last lines and any unhandled exception.

Either outcome is progress, which the previous two were not.

## Wire format

Unchanged.
