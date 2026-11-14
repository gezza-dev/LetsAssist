# Control actions — validated release 0.4.6

The remote viewer uses a flat toolbar with Full screen, File transfer,
Control actions and Disconnect. It starts collapsed whenever the viewer opens.
The central tab expands or collapses the bar. Clicking Control actions again
closes its popup through the standard Lazarus toolbar menu behavior.

Hide desktop wallpaper starts unchecked for each session. The assisted computer
uses the Windows IDesktopWallpaper API to hide the image while preserving the
user's existing solid background color. Both users see that change. A checkmark
appears after remote confirmation. Wallpaper commands require negotiated support
and an authenticated session with remote control permission.

The original enabled/disabled state is restored when the option is cleared or
the session ends. Recovery information in settings.json is written before the
change and retained after a failed restore, allowing recovery on the next launch.
An originally disabled wallpaper stays disabled. Image files, wallpaper position,
slideshow configuration and the background color are not rewritten.

Send Ctrl-Alt-Canc remains disabled until Windows service integration.

The user validated the toolbar and wallpaper changes. Automated checks cover GUI
layout and lifecycle, authentication/permission/capability gates, late messages,
original wallpaper state, failed operations and recovery. A read-only native COM
probe also passed on the development machine.

Use version 0.4.6 on both peers. Standard distributions:
artifacts/LetsAssist-0.4.6.zip and artifacts/LetsAssist-0.4.6-portable.exe.
