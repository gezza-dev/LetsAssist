# LetsAssist 0.3.92 architecture

Version `0.3.92` stops the assistant's video processor from magnifying, which
is what made full screen unusable over Remote Desktop.

## The measurement this rests on

0.3.91 instrumented the scaling step. Two windowed and two full-screen drags,
alternated:

| state | output | pixels | blit max | ms per megapixel |
|---|---|---|---|---|
| windowed | 2240x1280 | 2.87 MP | 16 ms | 5.8 |
| full screen | 4040x2436 | 9.84 MP | **250 ms** | **26.6** |

3.4 times the pixels for 15.6 times the time: the cost per pixel is 4.6 times
worse. A proportionate cost would have turned 16 ms into 55, not 250.

The geometry is the point. The source is 2304x1440 and the full-screen client
area is 4040x2436 — a Retina Remote Desktop session from a Mac — so the video
processor was being asked to **magnify**, inventing 6.5 megapixels of detail
that the source does not contain, which the RDP client then scaled back down
for the Mac's display. Windowed it shrinks to 0.86x and costs almost nothing.

The adapter is `Intel(R) UHD Graphics`, a real GPU, so this is not absent
hardware. Whether the processor switches to a costlier filter when magnifying
or loses acceleration above a size threshold was left undetermined: both lead
to the same fix, so distinguishing them would have been research, not
engineering.

Everything downstream followed from this one fact. `VideoProcessorBlt` and
DXVA decoding share the D3D11 device, so a 250 ms blit serialised decode calls
into 484 ms, which overflowed the decode queue, which produced the key-frame
storm and the receiver starvation of the preceding versions.

## The fix

`CapPresentationSize` bounds the swap chain and video processor output so
neither axis exceeds the source. A 4040x2436 client area with a 2304x1440
source becomes 2304x1389 — 3.20 megapixels instead of 9.84.

No swap-chain change was needed for the final stretch back to the window.
`DXGI_SCALING_STRETCH` is value 0, which a zeroed `DXGI_SWAP_CHAIN_DESC1`
already selects, and the restriction documented for flip-model swap chains
applies to `DXGI_SCALING_NONE`, not to `STRETCH`. The stretch therefore happens
in the composition engine, which is a fraction of the cost of a blit.

The cap is uniform. Bounding each axis independently would give 2304x1440 for
a 4040x2436 client and DXGI's stretch would then distort the picture; the test
mutates the function that way and the aspect assertion catches it.

Shrinking is deliberately untouched. A client area at or below the source is a
genuine downscale — the cheap direction, and the one that has to stay sharp.

Magnifying invents no detail, so the visible result should be unchanged or
better: the same interpolation now happens once, in the compositor, instead of
twice.

## Verification

`D3D11VideoPresenterTests` exercises the rule directly with the geometry the
session produced: the full-screen case is capped, the aspect ratio survives,
the windowed case is left exactly alone, and degenerate sizes do not produce a
zero-sized swap chain. Automated tests cannot reproduce the cost itself, which
needs a real Remote Desktop session; step 53's windowed and full-screen samples
remain the measurement that decides whether this worked.

## Wire format

Unchanged.
