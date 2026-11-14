# Compact, stable elevation banner in 0.4.4

The user verified the administrator restart in 0.4.3, but observed the yellow
banner moving above the black Settings header when the assisted window was
restored after disconnect. Both panels previously used alTop on the main form;
their ordering could depend on transient positions during minimization/restore.

A standard LCL HeaderArea panel now owns both controls. At the user's request,
ElevationBanner aligns to the top, immediately below the native title bar,
and HeaderPanel aligns to the bottom, below the banner. The container height is the
sum of the visible bands. Child z-order changes cannot swap them, and hiding
the banner in administrator mode leaves no empty space. Layout calculation is
skipped while the main window is minimized.

Vertical padding drops from 16 to 3 logical pixels. The redundant Restart
button has been removed; clicking the banner or its text requests elevation.
The label uses the available width. At ordinary width, the banner is about 32 logical
pixels instead of 66. Font size and horizontal spacing are retained. If Windows
constrains the available width, text wraps and the banner grows enough to keep
all lines visible instead of enforcing a height that would clip them.

Validation: the full app suite passed, including startup, certificate reuse,
clean shutdown and GUI tests at 100%, 150% and 300%. The regression exercises
three minimize/restore cycles at each scale, reorders children, and hides/shows
the banner. It verifies stable header ordering, no overlap or text clipping,
and no empty band when elevated. The initial compact rendering was inspected.
Elevation, session and diagnostic transfer logic is unchanged.

The user accepted the final 0.4.4 GUI and designated it as the new validated
reference release on September 12, 2026.
This positioning revision retains version 0.4.4 and the same compact height.

The password dialog buttons move up from y=192 to y=154 in the LFM, reducing
the field-to-button gap from 76 to 38 logical pixels. Button sizes, horizontal
alignment and separation are unchanged. Validation hints appear below the
buttons to avoid overlap. Both form resources remain editable in Lazarus.
