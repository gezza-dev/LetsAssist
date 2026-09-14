# LetsAssist 0.4.8

User-validated reference release, succeeding 0.4.7.

- The home screen's controls are moved upward together, centering the ID, remote ID, one-time password and Connect controls in the gray area with the elevation banner visible. Sizes and relative spacing are unchanged.
- Settings scrollbar tracks follow the page background in Light and Dark themes. The moving thumb retains the system theme colors.
- Scrolling uses a separate position and range, preventing the native scrollbar from reappearing alongside the themed scrollbar. Wheel, thumb dragging, arrow/page clicks and navigation keys remain available.
- Layouts use standard Lazarus components in MainForm.lfm. Existing session, codec and network behavior is unchanged.

Validation includes GUI layout/scaling, wheel and thumb movement, repeated scrolling with native scrollbar styles absent and stable page width, theme switching, application startup/shutdown, and package extraction/hash checks.

Use 0.4.8 on both peers: ALPN is version-specific. Standard packages are LetsAssist-0.4.8.zip and LetsAssist-0.4.8-portable.exe. The local runtime is in artifacts/bin.
