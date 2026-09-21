# LetsAssist 0.5.4

This build retains the Nostr relay configuration and Session monitor changes
from the preceding 0.5.3 work. Nostr Relays remains immediately below Proxy.

The Custom relays field is again a standard Lazarus TMemo with native system
scrollbars. Each bar appears only when text overflows that axis and disappears
when the text fits again. There are no custom-painted tracks or clipping panels.
Word wrapping remains disabled so each relay address occupies one line.
Win32 receives a small visibility adapter because Lazarus maps ssAutoBoth and
ssBoth to the same native styles; it does not recreate the edit handle or replace
native scrolling. Other widgetsets retain their ssAutoBoth implementation.

Both peers must run 0.5.4 because the QUIC ALPN includes the version number.
The five project relays, custom-list persistence, agreed relay selection and ntfy
fallback are unchanged. Validation includes native scrollbar visibility for empty,
short, long, multiline and shortened text, caret preservation and DPI scaling.

Packages: LetsAssist-0.5.4.zip and LetsAssist-0.5.4-portable.exe.

Settings > General no longer contains Connection approval. Screen sharing is
now the first section, followed by Theme and Connection. Automatic approval
following successful authentication remains the default behavior; the removed
checkbox is no longer referenced by runtime code. The version remains 0.5.4.

The status bar now has two independent 12-pixel indicators (scaled with DPI).
The left LED shows rendezvous availability; the right LED shows whether another
LetsAssist peer is available on the LAN. Each uses only green (available) and red
(unavailable), with a separate explanatory tooltip. Version remains 0.5.4.

Both LEDs now use standard designer-owned TPaintBox controls with cached 8x8 subpixel coverage for smooth edges, preserving their size, status colors and tooltips across themes and DPI scales.
