# LetsAssist 0.3.100 architecture

Version `0.3.100` pairs every frame-latency wait with a present, which is what
the DXGI contract requires and what nine versions of symptom-chasing were
working around.

## The defect

Microsoft's documentation for `GetFrameLatencyWaitableObject` states the
contract plainly: *"For every frame it renders, the app should wait on this
handle before starting any rendering operations."* One wait per frame
rendered. The object is a semaphore and `Present` is what replenishes it, so a
wait that is not followed by a present consumes a count and never returns it.

The presenter waited **before** reading its mailbox. The wake event stays set
when a frame is replaced rather than consumed, so the worker regularly woke,
waited, found nothing to show, and returned — consuming a count each time.
After enough of those the semaphore was drained and the object never signalled
again.

## What that explains

Everything the last week of measurement could not.

**Why the object looked dead in Remote Desktop but never on the console.** The
leak needs frames arriving faster than they are presented. That is the
full-screen Remote Desktop case exactly, and never the console one.

**Why the wait bound became the frame rate.** With the semaphore drained, every
wait expires and presentation runs at one frame per bound: 1000 ms gave exactly
1 FPS in 0.3.98, 250 ms about 4 in 0.3.87, 100 ms about 10 through 0.3.88 to
0.3.92. The measurements lined up perfectly with a mechanism nobody had
identified.

**Why forced presents blocked the blit.** Presenting without a free back buffer
is what makes `VideoProcessorBlt` block, and the blit holds the D3D11 context
the DXVA decoder shares with it. That is the whole decoder collapse: 250 ms
blits, 484 ms decode calls, queue overflow, key-frame storms.

**Why the pacing versions seemed to help and then not.** Pacing added delay
after the wait, giving the swap chain room to retire before the next one. It
was compensating for a drained semaphore by hand, which is why it could be
tuned endlessly without ever being right.

## The correction

The wait moves to after the mailbox read, guarded by actually having a frame.
`FrameLatencyWaits` is now counted alongside `FramesPresented` so the pairing
is checkable, and `D3D11VideoPresenterTests` asserts that waits never outrun
presents.

Being honest about that test: it states the invariant but cannot force the
violation on this machine, because the worker never happens to wake with an
empty mailbox here. Restoring the old ordering still passes. It is a guard
against reintroduction, not evidence that the fix works — that evidence has to
come from a Remote Desktop session, where the numbers to watch are
`latency waits timed out` staying near zero and the displayed rate rising well
above the 10 FPS that a 100 ms bound has been imposing.

## Wire format

Unchanged.
