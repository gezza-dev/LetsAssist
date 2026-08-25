# LetsAssist 0.3.42 architecture

Version `0.3.42` retains hardware H.264 capability discovery from
[0.3.41](architecture-0.3.41.md) and corrects Windows cursor composition in the assistant preview.

The decoded BGRA frame remains immutable in `FRemoteBaseBitmap`. Each preview refresh copies it into
a separate opaque 24-bit bitmap before drawing the transported Windows cursor. `DrawIconEx` can
therefore apply the AND/XOR masks used by monochrome cursors, notably the I-beam, without changing an
alpha channel that Lazarus would later interpret as a gray rectangular region. Pointer-only refreshes
reuse the unchanged decoded base frame and never feed the composed cursor back into video decoding.

`WindowsCursorBitmapRenderer` isolates this GUI-platform behavior. Its local regression renders every
advertised system cursor on both white and black backgrounds, requires an opaque target, confirms that
the cursor changes pixels, bounds the changed area, and verifies a distant background pixel. Capture,
session, transport, video framing, and receiver overlay behavior are unchanged.
