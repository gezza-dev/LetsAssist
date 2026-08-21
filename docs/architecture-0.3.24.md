# LetsAssist 0.3.24 architecture

Version `0.3.24` retains desktop-change filtering from
[0.3.23](architecture-0.3.23.md) and adds an independent authenticated remote-cursor path.

The Windows receiver samples the primary-monitor cursor on the 20 Hz GUI timer. It sends only changed
position, visibility, or shape state. Coordinates are normalized to 16-bit values, and common Windows
system cursors map to a transport-neutral enumeration. A custom application cursor currently falls
back to the standard arrow.

The assistant keeps the latest decoded video bitmap without a cursor and composites the received
system cursor onto a temporary display bitmap using the corresponding hotspot. Cursor motion therefore
does not create H.264 frames, defeat duplicate-frame filtering, or depend on video frame rate. The
assistant's local pointer remains owned and rendered independently by Windows.

Directional `remote-cursor-send` and `remote-cursor-receive` capabilities are authenticated in the
OPAQUE transcript. Cursor messages are accepted only by a ready assistant from the authenticated
receiver. They contain no desktop pixels and are not written to diagnostics.

