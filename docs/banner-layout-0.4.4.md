# Compact, stable elevation banner in 0.4.4

The user verified the administrator restart in 0.4.3, but observed the yellow
banner moving above the black Settings header when the assisted window was
restored after disconnect. Both panels previously used alTop on the main form;
their ordering could depend on transient positions during minimization/restore.

A standard LCL HeaderArea panel now owns both controls. HeaderPanel stays at
the top and ElevationBanner aligns to the bottom. The container height is the
sum of the visible bands. Child z-order changes cannot swap them, and hiding
the banner in administrator mode leaves no empty space. Layout calculation is
skipped while the main window is minimized.

Vertical padding drops from 16 to 3 logical pixels, and the Restart button uses
a compact, font-aware height. At ordinary width, the banner is about 32 logical
pixels instead of 66. Font size and horizontal spacing are retained. If Windows
constrains the available width, text wraps and the banner grows enough to keep
all lines visible instead of enforcing a height that would clip them.

Validation: the full app suite passed, including startup, certificate reuse,
clean shutdown and GUI tests at 100%, 150% and 300%. The regression exercises
three minimize/restore cycles at each scale, reorders children, and hides/shows
the banner. It verifies stable header ordering, no overlap or text clipping,
and no empty band when elevated. The initial compact rendering was inspected.
Elevation, session and diagnostic transfer logic is unchanged.

Physical acceptance: use 0.4.4 on both peers, leave the assisted peer in User
mode, connect and disconnect repeatedly, and confirm that the compact banner
remains below the Settings header after restoration. Include the 4K/300% setup.
