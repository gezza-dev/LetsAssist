# LetsAssist 0.3.184 architecture: what a session costs, measured

Twenty versions, 0.3.165 to 0.3.184, and two subjects. The first is finished:
a keyboard that types what was typed, a screen that can be chosen and can go
away, and a session record that lives where a person would look for it. The
second is not finished and is honest about it: why video stutters when a
window is dragged, taken from a guess to a set of numbers.

The transport, the private network and the admission are unchanged from
[0.3.164](architecture-0.3.164.md).

## The keyboard, and the difference between a key and a character

Until 0.3.172 only `a`-`z` reached the assisted machine. Everything else — the
punctuation, the symbols, the numeric keypad, and on a European layout the
accented letters, which sit on the OEM keys — was dropped without a word.

Widening the map by hand was the obvious correction and was wrong. The OEM
virtual keys are not positional: Windows assigns them per layout, so `VK_OEM_1`
is the key beside L on an American keyboard and the key beside P on an Italian
one. A table written from the American assignment sent the wrong position for
nine keys, and the technician's punctuation row arrived displaced. The sending
half now asks Windows where the key is and converts that position to a HID
usage; the receiving half converts back through an inverse computed by
searching the forward table, so the two cannot drift apart.

Three things still have to be named by hand, and each is about a position
rather than a layout. `MapVirtualKeyEx` omits the extended prefix for the
navigation cluster, which shares its scan codes with the keypad — unnamed,
`End` arrives as a keypad `1`. Print Screen is reported at the SysRq position,
which cannot be injected back. Pause answers with left Control and is refused
outright, because a key that types the wrong thing is worse than one that does
nothing.

Getting the position right does not make two machines on different layouts
agree about characters, and it cannot: the layout that decides is the assisted
machine's. So a keystroke travels as one of two things. Text travels as the
character the technician's own layout composed, and the assisted machine writes
it with `KEYEVENTF_UNICODE`, which consults no layout at all; commands travel
as a position, because a command must land on the same command. The rule
classifies the key rather than predicting its output — asking Windows what a
keystroke would produce means `ToUnicodeEx`, which consumes pending dead-key
state as a side effect, a subtle fault introduced into exactly the area being
repaired. Ctrl or Alt alone marks a command; both together are AltGr and
compose text.

The full account is in [remote-input-foundation](remote-input-foundation.md).

## A screen that can be chosen, and can go away

The monitor list is rebuilt at every start and the chosen screen is remembered
between runs, by geometry rather than by position in the list: the order the
system reports screens in is not stable, so an index would silently come back
pointing at a different screen.

A screen that is unplugged mid-session is the interesting case. Desktop
Duplication matches its output by exact rectangle and refuses when the
rectangle is gone; the fallback then read that rectangle out of a desktop
which no longer contained it and returned black. Two hundred and ninety-nine
black frames reached somebody waiting to be helped, over thirty-one seconds,
with no fault reported at either end. Capture now refuses rather than falling
back, and falling back to a *different* screen was considered and rejected: a
person who chose to share one screen must not find another one shared because
a cable came loose.

## The session record

The logs were written beside the executable — a directory that is often
read-only, is shared between every user of the machine, and is not where
anybody looks for the record of a session. They are under
`%LOCALAPPDATA%\LetsAssist` now.

Two kinds of file, deliberately not in the same place. The merged files are the
finished record, one per session, and `Logs\` holds those and nothing else at
any moment — which is what makes it safe to point a sweep at. The two working
files are live and cumulative and mean nothing once a merged file holds them,
so they sit one level up and are deleted when it does. Deleted after the merged
file is on the disk and never before it: a merge that fails leaves both of them
where they were, because the evidence is worth more than the tidiness.

Merged files older than thirty days are removed at launch. Only files this
application named and can date from that name are ever candidates, so a
directory that has acquired something else keeps it; a name that does not parse
is never deleted, and neither is one dated in the future.

One consequence is not yet addressed. Log sharing runs one way, from the
assisted machine to the assistant, so only the assistant ever merges — and only
the assistant ever deletes its working files. On the assisted machine they grow
without bound, as they did before.

## Faults that reported themselves twice

Unplugging a screen mid-session wrote four `[ERROR]` lines, all of them the
same fact: two from the capture wrapper, which said it and then raised it, and
two more from the pair of upstream reporters that both logged the exception.
The wrapper says nothing now and the whole reason travels in the exception;
whoever decides the session is over reports it, once, and adds how far the
session got. The same duplication was in the log for an aborted QUIC send, and
went with it.

## Why the picture stutters, in numbers

This is the part that is not finished. Four measurements, each one displacing a
guess.

**The decode queue was sized in packets, not in time.** Its budget is 250 ms of
decode work divided by the measured cost of a frame, and a ceiling of four sat
above the calculation as a default constructor argument nobody passed. A
hardware decoder reports nought or one millisecond a frame, so the budget
divided up to more packets than anyone would queue and the ceiling answered
every time: about twelve milliseconds of arrival burst absorbed instead of two
hundred and fifty. The bursts needed five slots. The ceiling was four — short
by one. It is twenty-four now, and the queue's own byte budget bounds memory
while the time budget bounds latency.

**Periodic key frames were being paid for and not used.** `AVEncMPVGOPSize` was
never set, and Microsoft documents its default of zero as "the encoder selects
the GOP size" — it selected one every five and a half seconds. Twenty-eight of
thirty-two key frames in one session were not asked for by anything. Over a
reliable ordered stream they buy very little: the reference chain does not break
from lost packets because none are lost, and when it does break the decoder asks
for a key frame. Six hundred frames now, between twenty-five seconds and a
minute at these rates.

**A key frame does not fit the queue that decides whether a captured frame may
be encoded.** That queue's floor carries a promise in its own comment — that a
single large key frame stays admissible at low bitrates — and nothing had ever
measured a key frame. The average one was 98930 bytes against a floor of 98304.
It did not fit, by six hundred bytes. The largest was 274243.

**The remaining key frames are larger still.** With five times as much change
accumulating between them and a higher bitrate to spend, they reached 538426
bytes against a budget of 198750, and the telemetry showed one of them filling
the whole queue on its own: most pending at a drop 538458, thirty-two bytes
more than the frame itself. Six key frames, five bitrate reductions, 8 Mbit/s
down to 2. Fewer, and each one now costs a step.

Net, on the two machines: decode-queue overflows 4 to 0, key frames 32 to 8,
bitrate changes 7 to 3 settling at 5.3 Mbit/s rather than walking down to 2.0,
and 75 MB of picture in 150 seconds where there had been 46 MB in 191.

## Measuring in a place the other machine can read

Two attempts failed before the measurements arrived, and both failures were the
same mistake in different clothes.

They were first written at the close of the teardown, which on the assisted
machine runs after the connection has gone — the summary was stamped
twenty-seven milliseconds after `Idle: Connection closed`. They were then moved
to the disconnecting callback, where a flush already lives because that is the
last moment a stream exists. It is, when this machine hangs up. It is not when
the other one does: the assistant asked to disconnect at 17:13:50.723 and the
connection closed at 17:13:50.788.

There is no moment at the end of a session that can be relied on, because the
end may not be ours to choose. The measurements go with the periodic telemetry
now, which arrives for the same reason every other periodic line does — the
session is still running.

## What this still does not explain

**An encoder that stalls.** The assisted peer's hardware H.264 encoder — not a
software fallback — takes 359, 421, 437 and 547 ms on single frames across four
sessions, with capture-to-output peaks of 594 to 829 ms. Swapping the roles
removes it entirely: the same builds show nothing of the kind when the other
machine encodes. The stalling machine is a fanless MacBook running Windows under
Bootcamp, which is a likelier explanation than a defect here, but it has not
been isolated.

**A window that is recreated.** Switching between windowed and full screen
rebinds the presentation target and leaves a gap of 200 to 250 ms in the
interface timer. Nothing in the presenter accounts for it — its own work
measures zero to sixteen milliseconds.

**A resolution that never moves.** The controller for it exists, with three
tiers, hysteresis and tests, and its bitrate threshold would have fired: the
ratio reached 25 per cent against a threshold of 35. It is gated behind severe
network *and* severe receiver congestion together, and in every session
measured both were clear while the sender's own encoder was the level that
rose. That gate was added deliberately, to stop a 2304x1440 machine being
pinned at 1152x720 in front of a large display, and the architecture note for
[0.3.56](architecture-0.3.56.md) excludes the sender's own pressure from
resolution decisions by name. The pendulum has been at both ends. Reopening it
needs a signal that tells a machine which cannot keep up from a quiet session on
a big screen, and that signal has not been found.
