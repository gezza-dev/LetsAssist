# LetsAssist 0.3.164 architecture: one file for a session

Eleven versions, 0.3.154 to 0.3.164, and one subject running through most of
them: making a session leave behind a single account of itself that a person
can read.

The transport, the private network and the admission are unchanged from
[0.3.153](architecture-0.3.153.md). What changed is the diagnostic surface,
the window it is read in, and - at the end - the honesty of one line that had
been saying something it could not know.

## Why a session had two stories

A session has two machines, and until 0.3.154 it had two logs. Reading them
meant opening two files written by two clocks and reconstructing by eye an
order the machines already knew between them.

That is tolerable while the two machines are on one desk. It stops being
tolerable the moment the software is in somebody else's hands, because then it
means asking a stranger to find a file and send it before anything can be
looked at - and the part of a session most worth reading is usually the part
that happened before anybody thought to start looking.

So the assisted machine now sends its log to the technician, and the
technician writes one merged file when the session ends.

## What carries it

Not a datagram, which is what was originally asked for. QUIC datagrams are
unreliable and unordered by design, and a lost line vanishes without trace,
which is the opposite of what a diagnostic is for. `LOG_LINES` sits on the
authenticated control stream beside `CLIPBOARD_TEXT`: reliable, ordered,
encrypted, already gated by consent, and bounded at eight kilobytes a batch so
that a batch cannot sit in front of a video frame on a slow uplink.

Only the assisted machine sends, and only the technician collects. An assisted
machine has no business keeping the technician's log, and the collector
enforces that by its role rather than trusting the sender not to.

## The logger that holds them

`TLetsAssistLogShare` wraps the real logger, and four things it must never do
shaped it.

It must never lose a line locally, so every line reaches the logger underneath
first and unconditionally: sharing is a copy, never a diversion. It must never
grow without bound, so the queue is a quarter-megabyte ring that drops its
oldest lines and counts them - the newest are the ones nearest whatever is
being diagnosed. It must never take the session down. And it must never send
by itself: it holds lines, and the session takes them when it has room, one
batch a second.

Debug is excluded by default, because that is where the per-frame chatter
lives and a session's worth of it would be most of what crossed.

The backfill needed no mechanism of its own, which is the part worth
recording. The copy is kept from launch, in the ring the share already had, so
a session that becomes ready finds the history sitting there and sends it as
its first batches. Nothing leaves the machine before then: until a session is
ready and consent has been given, it is a quarter of a megabyte of local
memory.

## Two clocks, one order

The merge is the hard part, and it is not what sorting the timestamps gives.

The 0.3.155 session proved it: the assisted machine recorded receiving a
credential at 19:46:43.180 and the technician recorded sending it at
19:46:44.427. Sorted by what is written on them, the credential arrives 1.25
seconds before it is sent - which is worse than having no file, because it is
believable.

So the offset is measured rather than assumed. Each batch carries the moment
its sender let it go; the difference from the moment it arrived is the offset
plus one trip's latency, and the smallest difference seen across a session is
kept, being the one least inflated by a batch that waited. On the real logs it
came to 1250 ms, and the corrected file put the despatch three milliseconds
before the receipt, which is what the relay hop costs.

Nothing is invented and nothing is lost. Each line keeps the time its own
machine wrote, the file is ordered by the corrected time, and the header says
what was done and by how much - which is what stops a reader trusting an order
that was computed rather than observed.

The merge is a unit with tests rather than a procedure in the window, because
every rule in it has a way of going wrong that produces a plausible file.

## Four faults found by reading the file

The pattern of this stretch is worth recording on its own: four of these
versions were corrected by reading the artefact the feature produces, not by
reading the code that produces it.

- **0.3.157.** The 0.3.156 file ended on `Connection closed` and omitted this
  machine's own summary, path, relay counters and key withdrawal. All four are
  written by the teardown, and the merge was being taken before it. The
  comment said "while both are still here", which was the wrong worry: the
  peer's lines are already in hand and nothing about them expires. What the
  merge was racing was this machine's own last words.
- **0.3.159**, twice over. One line out of order between two of this machine's
  own, two milliseconds apart: the file logger read the clock before taking
  its lock, so two threads could read it in one order and reach the file in
  the other. It stamps inside the lock now - a line is dated when it is
  written down rather than when it happened, and in exchange the dates and the
  order agree. And a second and a half of the assisted machine's last words
  still missing, because the closing flush was queued through the window and a
  session closes in less than the timer's own period. It runs on the thread
  that hears the state change now.
- **0.3.161.** The 0.3.160 session produced no merged file and no reason for
  it, which is two faults and the second is worse. `TStringList.LoadFromFile`
  opens with `fmShareDenyWrite`, this application's own logger holds that file
  open for writing many times a second, and the teardown immediately before
  the merge is one of the chattiest moments there is. The read raised, and an
  empty `except` block swallowed it. Reproduced with a probe before it was
  changed, and both ways of producing nothing now say so.
- **0.3.162.** A line on the way into the merge, before anything can exit, and
  a second attempt at shutdown for a session still closing when the window
  closes. What it writes is cleared as it writes it, so the two paths cannot
  produce the same file twice.

What no ordering can recover is the other machine's teardown: it is written
after the session that carried it has closed, so it stays in that machine's
own file, as does the last second or two before the close. The merged file is
the story of a session up to its end, not past it.

## The window

Three changes, asked for together and separately, and one of them is a
correction of taste rather than of behaviour.

**Dark.** A remote-assistance window is open for as long as somebody needs
help, often in the evening and often beside the bright rectangle of somebody
else's desktop, and a sheet of white is the wrong thing to sit next to for an
hour. It is a very dark grey rather than black, with text that is not quite
white: both scatter less light than the extremes, and neither produces the
halo that pure white on pure black does. The colours live in `LetsAssistTheme`
so that the day this becomes a choice rather than a decision there is one
place to change.

What the theme cannot reach is worth knowing and not worth pretending about.
Windows draws a themed button, a check box's own caption and a drop-down list
itself and ignores the colour it is given. The check box's caption is a label
beside it now, painted by this application, and the drop-down is owner-drawn.
The buttons stay the shade the system paints them, and are the brightest thing
left on the window.

One rule in the theme was written backwards, and a screenshot caught it. It
recoloured only labels still set to `clWindowText`, and the LCL does not leave
them all at that value: the page titles came out black on a dark panel, which
is invisible rather than merely wrong. Naming what to keep is safer than
trying to name everything to change.

**A page for the choices.** The diagnostics window was the old bench with a
new frame around it - twenty-two controls, most of them commands the
application now gives itself. It holds the log and nothing else. Three of them
were never diagnostics: which screen to share, how much of the connection to
spend on the picture, and whether to answer for the assisted user while this
is being built. Those are a person's choices and have a General page, which is
where Settings now opens. They are adopted rather than rebuilt: this form
still owns them and every handler that reads them keeps working, only their
parent changes. Everything else is hidden rather than deleted, because the
listening port is still read every time the assisted machine says where it can
be reached, and the buttons still answer to code that enables and clicks them.

**English.** Every string the interface shows is a `resourcestring` in one
unit, extracted to a `.po` through `rstconv`. The official language of the
project is American English - documentation, identifiers, comments and
interface text - and resource files for other languages are what this makes
possible rather than what it delivers.

## What the path line was reading

The last two versions are a correction of something that had been quietly
wrong since the line was introduced in 0.3.152.

The path to the peer was read twice: once when the session became ready, once
at teardown. Both moments are wrong.

NetBird carries a peer over its relay while it attempts the hole punch and
moves it to the direct path when that succeeds, so the reading at session
ready caught a state that had usually stopped being true within seconds. The
only `path=relayed` this project has ever recorded came from that, on a
session whose own closing line said direct. And stopping the transport takes
several seconds, in which the assisted machine's ephemeral peer leaves the
account - so the reading at teardown was a peer back in `Connecting` with its
counters at zero, and three of the first four sessions to carry that line
reported having transferred nothing at all.

Both are recognisable by the same absence, which `OverlayPathHasSettled` names:
ICE has produced no candidate pair, so the line reads `candidates=none`. A
settled path always says what it settled on. The path is now read repeatedly
while the session runs, only settled readings are written down, and the last
of them is kept for the end where it can no longer be asked for.

0.3.163 proved both and added a fault of its own: the change was decided by
comparing whole lines, and a path line carries `tx=` and `rx=`, which climb
with every frame. Forty-two identical `path changed` lines, one seventh of the
merged log, about a path that never changed. The comparison is on what
describes the path now; the line written is still the whole one.

## The stall nobody had looked for

The same session showed what the reading costs. Between `Ready` and the path
line the interface produced nothing for 1413 ms on one machine and 1390 ms on
the other, and `max UI timer gap` read 1406 ms against 297 ms in 0.3.160.

`Status` reaches into the embedded client and takes its locks, and the first
call after a join is far slower than the rest. It was being made on the
drawing thread, and it had been the largest interface stall in every session
since 0.3.152 - at 312 and 314 ms, small enough to be recorded and ignored.

So the wait moved to `TOverlayPathSampler`, a thread that asks every two
seconds and keeps the answer under a lock, and the interface reads what it
last found. The sampler starts on the tick where the join succeeds - not
beside the join, which still holds the bridge - and stops first of all in
`Leave`, before the client it is asking is stopped.

In 0.3.164 `max UI timer gap` is 125 ms and the maximum display queue 47 ms,
down from 1234. The display latency had been the drawing thread being stopped,
not the video, which is the sort of thing a diagnostic finds only when it
measures the right thing.

## Verified

0.3.164, two machines on one network, 3 September 2026. Technician on Windows
11 build 26200 with the Schannel backend, assisted machine on Windows 10 22H2
build 19045 with OpenSSL, so both certificate branches were exercised.

- direct, `candidates=host/host` and `host/prflx`, 20 and 6 ms, with the relay
  connected and unused;
- one path line at each end and no redundant one;
- the closing line taken from a reading 1.5 s old and saying so, carrying
  137,104 bytes sent and 12,618,500 received;
- 27.2 s of video, 445 frames decoded and 433 displayed, 17-18 FPS at about
  2.5 Mbit/s, 11 frames dropped to backpressure;
- merged file of 128 and 85 lines, offset 236 ms, zero out-of-order lines;
- two session keys withdrawn from the account; no exception at either end.

## What this still does not prove

The fall back to the last settled reading has not run: both sessions still had
a good reading at the end. A genuinely relayed path has still never appeared.
Two peers both behind carrier address translation have not been tried, and
neither has a network that refuses to be traversed at all.

The merged file is still the story of a session up to its end. The other
machine's teardown - its own summary, its path line, its key withdrawal - is
written after the connection that would have carried it is gone, and stays in
that machine's own file. Nothing in this design can reach it, and a mechanism
that could would be a second connection opened at the moment the first one is
being taken down.
