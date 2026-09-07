# Restore the 0.3.205 home-field font behavior — 0.3.208

The centered home fields introduced in 0.3.206 selected a font on their outer
control before that control had a parent. This disabled font inheritance too
early and left the inner edit with the wrapper's initial font DPI rather than
the home panel's font DPI. Increasing the height from 19 to 23 in 0.3.207
did not correct that discrepancy.

The new startup regression test recreates the 0.3.205 direct-edit construction
order and compares it with the centered field under a parent whose font DPI
is already 96, 144, or 288 before either edit is created. With only the size
restored to 19, the old wrapper failed at 144 DPI:

```text
Startup font differs from 0.3.205 at 144 PPI: old -19/144, new -19/96
```

The fix allows the outer control to inherit its real parent's font first.
Once parented, the inner edit inherits that font and its PixelsPerInch, then
receives the original 19-pixel font height, matching 0.3.205's order. The
0.3.207 size compensation is removed. The existing borderless native edit
remains vertically centered within the unchanged field dimensions.

Tests compare both font properties before window creation and actual native
Windows text heights after the controls are realized. Existing tests still
verify centering, hint fit, single-line behavior, read-only mode, preserved
values, and subsequent 150% → 300% → 150% DPI changes. The startup test uses
parent font DPI rather than changing the operating system's display settings;
physical 4K/300% confirmation is still required.

Physical acceptance: launch directly on the TV already set to 4K/300%, compare
ID, One-time password, and Remote ID text with 0.3.205, and verify vertical
centering. Also check normal scaling and Remote ID typing/focus.

The previous five-file runtime and source are retained at
`artifacts/checkpoints/before-font-inheritance-0.3.207` and tag
`codex/pre-font-inheritance-0.3.207-20260907`. No publication is included.

Full fresh `scripts/test.ps1` passed (exit 0): `LetsAssist 0.3.208 tests: OK`.
All three startup font-reference comparisons, centering/layout checks, the
267 video transport assertions, hardware video, input, and cryptography passed.
Evidence is retained in `artifacts/font-inheritance-tests/acceptance-0.3.208.log`
and `artifacts/font-inheritance-tests/runtime-0.3.208-sha256.csv`.
