# Settings and secondary-window corrections — 0.3.204

This follows 0.3.203 with four requested interface corrections:

- Network lists **Personal Access Token** first, with that capitalization,
  and selects it for new configurations. Saved authentication preferences
  still load correctly, including an explicitly selected setup key; switching
  choices preserves the separate credential values.
- Combo-box sizing now also runs after Lazarus automatic DPI layout and
  reapplies both native Windows item heights, including the selected field,
  when the cached item height has not changed.
- The General checkbox begins **Automatically accept connections and request
  remote control. For development use only.** Its gap below the quality
  selector increases from 14 to 28 design pixels. The wrapping text aligns
  with the top of the checkbox so additional lines extend downward.
- **Open log window** opens **LetsAssist - Log**. The log memo fills the actual
  host client area with margins on all four sides. Outer automatic scrolling
  no longer expands the host to the memo's previous size; the memo retains its
  own scrolling.
- The password prompt inherits the main form's base font and shares the main
  input-field height and font metrics through `ShellMetrics`. Its buttons
  use the main button font, with a compact height of 34 design pixels.

Regression coverage exercises the actual Network selector through
150% → 300% → 150% Lazarus DPI layout and checks native selected/menu text
heights, the default authentication method and both option mappings. It also
checks the checkbox gap, all four log margins after resize/DPI layout, and
the realized password field against a reference using the main shell metrics.

Physical checks remain necessary on the GEEKOM TV at 4K/300% and 1080p/150%:
inspect both closed and expanded Network choices, the checkbox spacing,
the log window after resizing, and password typography relative to the main
window. No video or network-adaptation algorithm is changed.

Full fresh `scripts/test.ps1` passed (exit 0):
`LetsAssist 0.3.204 tests: OK`, including the 267 video transport assertions,
GUI regressions, hardware video, input/cursor, and cryptography checks.
The complete log and runtime SHA256 manifest are retained locally in
`artifacts/ui-followup-tests/acceptance-0.3.204.log` and
`artifacts/ui-followup-tests/runtime-0.3.204-sha256.csv`.

The previous five-file runtime is retained locally at
`artifacts/checkpoints/before-ui-followup-0.3.203`, with the source tag
`codex/pre-ui-followup-0.3.203-20260907`. The approved 0.3.202 rollback remains
available. Publication is not part of this change request.
