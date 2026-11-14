# Authentication layout and field labels — 0.3.205

The Network authentication description now follows the actual native height
of its combo box. After Windows changes the selected-field height, the theme
control refreshes the LCL interface height constraints and layout bounds from
the native window rectangle. The existing sibling anchor can then preserve
its gap below the visible control. Previously the LCL could retain a 24-pixel
height while the Windows control extended farther down the screen.

The regression test reproduced this discrepancy before the correction. It
now compares the actual Network description and combo bottom in screen
coordinates through 150% → 300% → 150% layout, including the required gap.
The existing tests continue checking both selected-field and menu text fit.

The home screen adds left-aligned labels **ID** and **One-time password**
above their respective read-only fields. The labels anchor to the fields;
the password row and centered content block reserve additional space. Labels
above the fields preserve the space available for the ID and password values.

The password dialog always displays the requested text:
**Enter the One-time password shown on the remote machine**.
It no longer substitutes the remote computer name into this instruction.
The resource catalog contains 81 interface strings after the two labels are
added and the obsolete peer-specific prompt is removed.

Physical acceptance should check the Network description at both 4K/300%
and 1080p/150%, the home labels, and the password prompt. Video, input, and
network-adaptation behavior is unchanged.

The previous runtime is retained at
`artifacts/checkpoints/before-ui-labels-0.3.204`; the source checkpoint is
`codex/pre-ui-labels-0.3.204-20260907`. No publication is included.

Full fresh `scripts/test.ps1` passed (exit 0): `LetsAssist 0.3.205 tests: OK`.
This includes GUI/layout, 267 video transport assertions, hardware video,
remote input/cursor, and cryptography. Local evidence:
`artifacts/ui-labels-tests/acceptance-0.3.205.log` and
`artifacts/ui-labels-tests/runtime-0.3.205-sha256.csv`.
