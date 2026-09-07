# Vertically centered home fields — 0.3.206

The ID, One-time password, and Remote ID fields now center their text
vertically inside the existing visual field height. A native Windows
single-line edit otherwise places text near the top when given extra height.

`TCenteredEditField` keeps a borderless native edit at its preferred font
height and centers it inside the framed field. It recalculates after resize,
font changes, and DPI layout. Home labels and neighboring controls anchor or
position against the outer field, while existing code continues to use the
native edit for values, initial keyboard focus, read-only state, and hints.
Clicking the field's vertical padding gives the edit keyboard focus.

Native single-line editing, selection, copy/paste, and the Remote ID hint are
retained. No multiline edit style or custom text rendering is used. The
password-entry dialog is outside this specific three-field change.

The regression test measures the first character's native position and the
actual Windows font height in screen coordinates. Top and bottom space must
differ by no more than two pixels at the initial size and through
150% → 300% → 150% layout, in both editable and read-only modes. It also
checks that the field stays single-line and its contents survive scaling.

Physical acceptance: check all three home fields, including the empty Remote
ID hint and typed text, at the normal display scaling and on the GEEKOM TV.
Verify typing, selection/copy, and the initial Remote ID keyboard focus.

The previous five-file runtime is retained in
`artifacts/checkpoints/before-centered-fields-0.3.205`, and the source tag is
`codex/pre-centered-fields-0.3.205-20260907`. No publication is included.

Full fresh `scripts/test.ps1` passed (exit 0): `LetsAssist 0.3.206 tests: OK`.
GUI/layout, remote viewer, hardware video, transport, input, and cryptography
checks passed. The local acceptance log and five-file runtime hashes are in
`artifacts/centered-fields-tests/acceptance-0.3.206.log` and
`artifacts/centered-fields-tests/runtime-0.3.206-sha256.csv`.
