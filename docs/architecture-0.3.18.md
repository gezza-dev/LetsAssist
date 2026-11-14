# LetsAssist 0.3.18 architecture

> Manual validation failed: `TClipboard.Clear` did not empty the active Windows clipboard. The defect
> is corrected in [0.3.19](architecture-0.3.19.md); this document otherwise records the original
> 0.3.18 design intent.

Version `0.3.18` retains the bounded local security audit from
[0.3.17](architecture-0.3.17.md) and adds explicit access-data clipboard actions to the Lazarus GUI.

**Copy ID** places the non-secret persistent device ID on the local clipboard. **Copy password** is
available before a receiver session is established and arms a 60-second monotonic deadline. At the
deadline, LetsAssist clears the clipboard only if it still exactly matches the current temporary
password. If the user or another application has replaced the clipboard, the newer content is left
untouched.

Password rotation and normal application shutdown apply the same equality guard immediately, before
the application-owned password string is cleared. Clipboard comparison strings are cleared on a
best-effort basis after each check. The security audit records only
`temporary_password_copied`; neither the password nor clipboard content enters diagnostics or audit.

This is a local GUI policy and introduces no Windows dependency into common protocol or session code.
Clipboard history, cloud clipboard, and other operating-system copies remain outside the application's
control and are documented security limitations.
