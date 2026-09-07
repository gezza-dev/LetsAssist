# Larger home-field text — 0.3.207

The ID, One-time password, and Remote ID fields use a base font height of 23
design pixels instead of 19, an increase of approximately 21%. The outer
field dimensions and vertical-centering behavior remain unchanged. The
password-entry dialog and other application text retain their existing sizes.

Synthetic DPI tests showed that the prior font already scaled during LCL
layout changes; these tests did not establish a missing-scaling defect on the
physical TV. This change increases the intended text size, with physical
readability still to be confirmed on the GEEKOM 4K display at 300%.

Regression checks apply the app theme and exercise initial size,
150% → 300% → 150% scaling. They verify font growth, native vertical text
centering, text containment, single-line behavior, and preservation of values.
Physical acceptance should check all three values and the empty Remote ID
hint at normal scaling and on the TV.

The 0.3.206 runtime is retained in
`artifacts/checkpoints/before-font-scale-0.3.206`; the source checkpoint tag is
`codex/pre-font-scale-0.3.206-20260907`. No publication is included.

Full fresh `scripts/test.ps1` passed (exit 0): `LetsAssist 0.3.207 tests: OK`.
A final app/test rebuild and targeted layout run also passed the added native
Remote ID hint-width assertion. There were no application-code changes
between these runs. Evidence is retained in `artifacts/font-scale-tests`:
`acceptance-0.3.207.log`, `final-layout.log`, and
`runtime-0.3.207-sha256.csv`.
