# LetsAssist 0.3.103 architecture

Version `0.3.103` fixes the GPU-to-CPU readback of decoded frames, which had
never worked on the hardware decode path. 0.3.102 made it load-bearing and the
assistant died on its first frame.

## The defect

`TWindowsDecodedD3D11Surface.Materialize` copied the decoded texture's
descriptor, switched it to `D3D11_USAGE_STAGING`, and asked for a staging
texture of the same shape. A DXVA decoder does not hand out a lone texture: it
hands out one slice of a texture array, typically sixteen to twenty deep. The
staging request therefore asked for the whole array, and the driver refused it:

```
ID3D11Device.CreateTexture2D(NV12 staging) failed: 0x80070057
```

`E_INVALIDARG`, on Intel UHD, on the very first frame.

The readback now stages a single slice — `MipLevels` and `ArraySize` forced to
one — and copies only the decoded slice into it with `CopySubresourceRegion`,
mapping subresource zero. That is both correct and far cheaper: nineteen slices
were being copied to be discarded.

## Why it surfaced only now

Nothing had ever called it in anger. With hardware decoding the presenter
consumed the D3D11 surface directly and never needed CPU pixels; with software
decoding the frames arrive as pixels already and carry no surface. The path
existed for the case where both were true at once, and that case did not occur
until 0.3.102 stopped building the presenter in a Remote Desktop session and
sent every frame through it.

The tests did not catch it because every one of them implements `Materialize`
on a stub. The real method — the staging copy, the `Map`, the NV12 to BGRA
conversion — had no coverage at all.

`MediaFoundationH264Tests` now calls it on a genuinely decoded DXVA surface and
checks the stride, the buffer length and that the last pixel was written, so a
conversion that stops short or overruns is caught too. Restoring the whole-array
staging fails it with the same `0x80070057` the field crash produced.

## Not a fix for the Remote Desktop picture

This makes 0.3.102 runnable; it does not by itself say whether presenting
through the GUI path is the right answer for a Remote Desktop session. That
remains step 54's measurement, and the numbers to watch are unchanged:
`overflow drops` and `key-frame requests` should collapse now that nothing
holds the decoder's device, and `Video decoder mirror: GUI sample age` is where
an over-taxed GUI timer would show first.

One cost is now explicit and worth watching: on this path every frame is
converted from NV12 to BGRA on the CPU, on the UI thread, at full resolution.
That work used to be the GPU's.

## Wire format

Unchanged.
