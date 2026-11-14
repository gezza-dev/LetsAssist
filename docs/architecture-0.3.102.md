# LetsAssist 0.3.102 architecture

Version `0.3.102` stops using the D3D11 presenter in a Remote Desktop session
and lets the GUI path carry the picture there. The console path is untouched.

## What the research settled

Microsoft's driver documentation for
[`D3DKMT_OUTPUTDUPLPRESENTFLAGS`](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/d3dkmthk/ns-d3dkmthk-_d3dkmt_outputduplpresentflags)
states it plainly for the `RemoteSession` flag: *"If TRUE, the present
operation will go through a GDI path."*

In a remote session every present ends in a GDI blit regardless. The swap
chain, its flip model, the frame-latency object and the video processor are
therefore emulated on top of one — which is why fifteen versions of tuning
kept moving the symptom without removing it. The layer being tuned was not the
layer doing the work.

Microsoft's
[guidance for remote sessions](https://learn.microsoft.com/en-us/windows/win32/termserv/detecting-the-terminal-services-environment)
says to detect them and drop graphics work the session cannot honour. In our
own domain, RustDesk's recurring community remedy for exactly these symptoms is
to disable hardware codec and D3D rendering
([#3434](https://github.com/rustdesk/rustdesk/issues/3434),
[#8136](https://github.com/rustdesk/rustdesk/issues/8136),
[#6886](https://github.com/rustdesk/rustdesk/issues/6886)).

Nothing in the search implicated the transport, and the measurements agree: the
assisted peer logged zero errors, pacing at 42-46 ms in most samples, and QUIC
pending well inside its limits. The 61 key-frame requests are downstream of the
assistant's decoder overflow, not a cause.

## What 0.3.101 actually did

Nothing, on the real machine. The `presentation device` field it added reads
`shared with decoder` in all seventeen samples of its own test session: the
Media Foundation decoder's device refuses a shared keyed-mutex NV12 texture, so
the bridge never engaged and the behaviour stayed identical to 0.3.100. The
bridge code remains, still exercised by the presenter test on a device we
create ourselves, but it is not the answer here.

## The change

`WindowsDisplaySessionIsRemote` — the same `SM_REMOTESESSION` check the capture
path has always branched on — now also governs presentation. In a remote
session `DisableDirectPresentation` is called once, and the D3D11 presenter is
never built.

That switch has to hold in three places, because two of them create the
presenter lazily: `PrepareVideoPresenter`, `SetVideoSurface` and
`SetVideoPixels`. With all three declining, decoded frames fall through to
`SetVideoImage` and the LCL image path, which is the GDI route.

This is not new or untested code. The frame fanout already feeds the GUI mirror
in parallel on every session, and it kept pace with decoding throughout the
0.3.101 logs at a sample age of 15 to 32 ms.

## Verification

`RemoteSessionFormTests` presents a real frame through the pixel path, checks
it is accepted, disables direct presentation, and requires both the pixel and
the surface handoff to decline afterwards. Removing the guard from
`SetVideoPixels` fails it — the first check exists so that a presenter which
refused the frame for some unrelated reason cannot make the second one pass for
the wrong reason.

What no test here can measure is whether the GUI path sustains the rate in a
Remote Desktop session; that is step 54's business. The prediction is specific:
`overflow drops` and `key-frame requests` should collapse, since nothing is
holding the decoder's device any more, and the picture should move smoothly.
The number to watch on the other side is `Video decoder mirror: GUI sample age`
— if the GUI timer cannot keep up, it will show there first.

## Wire format

Unchanged.
