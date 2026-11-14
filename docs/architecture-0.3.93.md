# LetsAssist 0.3.93 architecture

Version `0.3.93` paces assistant presentation to what the display can actually
retire, closing the Remote Desktop full-screen investigation.

## What the investigation established

The console control run settled it. The same 0.3.92 binary, the same cap
active, four full-screen toggles, both peers on physical consoles:

| | RDP full screen | console |
|---|---|---|
| displayed / decoded | 1017 / 1096 | 1912 / 1920 |
| latency wait timeouts | 149 | 0 |
| overflow / key frames | 52 / 15 | 0 / 0 |
| video processor | up to 250 ms | 0 ms (max 16) |
| working set | 168 to 298 MB, retained | 140 to 144 MB |

The only variable is Remote Desktop versus console, so this is the RDP display
pipeline rather than a defect in LetsAssist. Two earlier hypotheses die with
it: window recreation is innocent — four rebinds on the console changed
nothing — and the retained memory is RDP-specific rather than an application
leak.

## What was still wrong on our side

The frame-latency waitable object is precisely the signal that the display
cannot keep up, and 0.3.87's bounded wait overrode it. That bound was right —
without it a permanently silent object parks the worker forever, which is the
freeze 0.3.87 fixed — but presenting anyway on every timeout pushes another
frame into a queue that is already full. The blit then blocks on a back buffer
that is not free, and since the blit and DXVA decoding share the D3D11 device,
the decoder is dragged down with it. That is the whole chain: 149 timeouts, a
blit reaching 250 ms, one Present of 2672 ms, and a decoder collapsing behind
it.

So the presenter was competing with the display instead of following it.

## The pacing

A timeout now widens a minimum interval between presents; a frame-latency
signal narrows it. Frames arriving during the pause replace each other in the
mailbox, so what is shown afterwards is the newest frame — the picture becomes
slower, not staler.

Additive increase and decrease let the interval settle around the capacity the
display demonstrates rather than latching onto a guessed number. Recovery is
deliberately slower than back-off (10 ms against 25) so a single good frame
cannot undo the restraint and set the picture oscillating. The ceiling of
200 ms is a floor of five frames a second: low enough to be worth having, high
enough that a genuinely dead display still looks wrong rather than quietly
slow.

The console guarantee matters more than the RDP improvement, because the
console is the priority configuration and it was already correct. Pacing is
inert unless a latency wait actually expires, which on the console never
happened once across a whole session. `D3D11VideoPresenterTests` asserts both
halves: the arithmetic never slows a healthy display, and the live worker
finishes a real run with its maximum interval still at zero.

## The test this exposed

The real-screen capture test began failing on the console at 4 frames of the 8
it demands. Nothing in this release touches capture; the test's premise was
wrong. Desktop Duplication hands over a frame only when screen content
changes, so on an idle desktop the count measured how busy the machine was
rather than whether capture worked. It had passed for weeks only because the
development machine was in a Remote Desktop session, where Duplication is
unavailable and the GDI fallback captures unconditionally.

The threshold is worth keeping, so the test now draws to a small window
throughout the capture window and produces the changes it was always assuming.
It captures 14 frames repeatably.

## Wire format

Unchanged.
