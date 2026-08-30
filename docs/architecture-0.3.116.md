# LetsAssist 0.3.116 architecture

Version `0.3.116` closes off the remaining explanation for a strip that stays
on screen after a session ends, because the code that takes it down has now
been shown to work.

## What the logs already settle

Returning to listening works. From the assisted peer's 0.3.115 run:

    23:47:45.324 [INFO] Idle: Connection closed
    23:47:45.340 [INFO] Selected capture monitor: 2304x1440 at 0,0
    23:47:45.402 [INFO] Listening: UDP port 45820

Seventy-eight milliseconds. The listener was back before anyone could have
looked at the screen.

The indicator works too. `WindowsCursorStateTests` now creates the real
window, shows it, hides it, and asks Windows - not the object's own belief -
whether it is on screen. Showing and hiding repeatedly, as the timer does for
the length of a session, ends hidden.

So the strip that outlives a session is not this process failing to take its
own strip down.

## What is left

Another copy of the application, still running, holding up a strip of its own.
That is not far-fetched: the assisted peer ended abruptly several times across
0.3.110 to 0.3.114, and a process that is wedged rather than gone keeps its
topmost windows exactly where they were.

Two copies is never right. They fight over the listening port - a second copy
reports `ListenerStart failed: 0x80072740` and stops - and a stale one's strip
is indistinguishable from the live one failing to take its own down. That
confusion has already cost a test round.

`AnotherInstanceIsRunning` names a mutex local to the logon session, so two
users each running their own copy stays normal and two copies for one user
does not. The application reports it at startup and carries on: whether it
should refuse to start is a behaviour question for the person who owns the
application, not something to decide inside a diagnosis.

Verified by running two copies: the warning appears once, on the second, and
the first is untouched.

## The temporary password is not the question

It is written when the application starts and when the operator asks for a new
one, and nowhere else. Returning to listening reuses the same value, and the
clipboard expiry clears the clipboard rather than the password. What is on
screen stays valid for as long as the application runs.

## Still open

The access violation caught during session teardown in 0.3.115 is still
unexplained. It can no longer strand the application, and `HandleUnhandledException`
now records the address and the module, so the next occurrence will say where
it came from.
