# LetsAssist 0.3.91 architecture

Version `0.3.91` measures the scaling step that 0.3.90 identified as the cause
of the assistant-side collapse. It changes no behaviour.

## What is being measured, and why

The 0.3.90 session located the fault: the D3D11 video processor blit costs
0 ms in the windowed state and 170-235 ms in full screen, correlating with the
state rather than with the window recreation that had previously been blamed.
`DXGI Present` stayed flat at 0 ms (max 47) throughout, so frame delivery to
the Remote Desktop client is not involved.

That leaves two possibilities with different fixes:

- the cost is **proportionate** — full screen simply asks for many more output
  pixels, and the answer is to bound the output size;
- the path **loses hardware acceleration** above some size, and the answer is
  a different scaling route entirely.

One number separates them: milliseconds per output megapixel. Steady across
the two states means the first; a jump means the second. The new
`Assistant scaling:` log line reports the configured input and output sizes,
their pixel ratio, the last blit time, that time normalised per output
megapixel, and the adapter serving the session.

## The binding this needed

`IDXGIAdapter` was declared in the project with `EnumOutputs` followed by two
placeholder slots. Reading the adapter name meant binding `GetDesc`, which is
where a hand-written vtable can quietly destroy everything measured through
it: a method declared at the wrong slot compiles perfectly and then calls
whatever address is really there.

The order was taken from the Windows SDK header 10.0.26100.0
`shared/dxgi.h`, which declares the interface as `EnumOutputs`, `GetDesc`,
`CheckInterfaceSupport`. The Microsoft Learn reference page for
`IDXGIAdapter` lists those three **alphabetically** and is not usable for this
purpose — a detail worth remembering the next time an interface needs
extending.

`DXGI_ADAPTER_DESC` carries three `SIZE_T` fields, so they are bound as
`PtrUInt` rather than `Cardinal`; the smaller type would silently shift every
field after the first and still compile.

Compiling is not evidence for any of this, so `D3D11VideoPresenterTests` now
calls `GetDesc` against a live adapter and rejects an empty or unprintable
name. On the development machine it returns `Intel(R) UHD Graphics`, which is
also a useful fact in itself: a Remote Desktop session with a real GPU behind
it makes lost acceleration a more interesting hypothesis than absent hardware.

## Wire format

Unchanged.
