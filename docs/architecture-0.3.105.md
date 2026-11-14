# LetsAssist 0.3.105 architecture

Version `0.3.105` builds the D3D11 presenter in every display session again.
The 0.3.102 hypothesis — that a Remote Desktop session should present through
the GUI path — is disproven, not by reasoning but by throughput.

## What happened

The reasoning behind 0.3.102 still holds. Microsoft's driver documentation says
of the `RemoteSession` flag in `D3DKMT_OUTPUTDUPLPRESENTFLAGS` that *"the
present operation will go through a GDI path"*, so in a remote session the swap
chain, the flip model and the frame-latency object are all emulated over a GDI
blit. Removing that emulation was a reasonable thing to try.

The GUI path cannot carry the picture. It converts NV12 to BGRA one pixel at a
time on the UI thread: 3.3 million pixels per frame at 2304x1440, at the twenty
frames a second the decoder delivers. The UI thread never came back. The remote
window never opened, Disconnect stopped responding, and the session carried on
regardless because only the UI was starved — the assisted peer had to end it.

That is the same bottleneck 0.3.66 replaced with the D3D11 presenter, and it is
worse than what it was meant to fix.

## The position now, stated plainly

Neither option is good in a Remote Desktop session at full screen:

- the **D3D11 presenter** is emulated over GDI and gives roughly ten frames a
  second with visible stutter and blockiness;
- the **GUI path** freezes the interface outright.

The presenter is therefore restored everywhere. Poor and usable beats correct
in principle and unusable. On a physical console the presenter remains
excellent — 99.6 per cent of decoded frames displayed, not one latency timeout
across a session — and that is the configuration the project is built around.

`DisableDirectPresentation` stays, along with its test. The Remote Desktop
question is not closed, and any future attempt needs exactly that switch plus a
conversion that the UI thread does not pay for — on the GPU, or on a worker.

## What was salvaged from the attempt

Three things outlive the hypothesis, and none of them would have been found
without it:

- **The decoded-surface readback never worked on the hardware path.** It asked
  for a staging texture shaped like the decoder's whole array; the driver
  returned `E_INVALIDARG`. Fixed in 0.3.103 and now covered by a test that
  calls it on a genuinely decoded DXVA surface, where before only stubs
  implemented it.
- **A crash used to leave no evidence.** The log lived in a memo fed by a queue
  the UI timer drained, so a dying process lost both. Every line now also goes
  to `LetsAssist-session.log`, written before it is queued.
- **A presentation failure used to be fatal.** It is now reported once and the
  session continues, which is what turned this last report from a silent death
  into a description of a frozen interface.

## Wire format

Unchanged.
