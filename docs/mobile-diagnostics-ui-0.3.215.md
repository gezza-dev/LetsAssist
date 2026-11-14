# Mobile diagnostic shutdown and password UI — 0.3.215

The 0.3.214 mobile test transferred only 37,395 bytes of the assisted log before
the fixed five-second close deadline. An in-flight log packet then arrived in
Disconnecting and caused a spurious protocol failure.

Authenticated diagnostic packets arriving in Disconnecting are now discarded
without changing session state. Authentication rules for other states remain.
Diagnostic draining still begins after video stops. Its deadline is extended
only when durable received bytes or acknowledged source bytes advance: five
seconds without progress, thirty seconds maximum from the start of closing.
Completion still requires the existing snapshot/hash handshake. Transfer window,
packet size, admission priority and video algorithms are unchanged. A stopped
or very slow network can still produce an honestly marked partial bundle.

The password prompt now uses TCenteredEditField, like the home password field:
298 by 40 design units, the same inherited entry font, vertical centering,
background/frame and prominent text color. It remains editable, with existing
validation, keyboard handling and focus.

Copy ID and password now writes both labeled values in one clipboard operation.
The clipboard lease remembers the complete copied text, so expiry and password
rotation clear it only when both text and clipboard sequence still match.
Copying only the ID cancels the secret lease as before.

The remote viewer previously called Windows.SetCursor even while hidden or when
the pointer was over another control. It now updates the native pointer only
when the actual window under the pointer belongs to the visible video panel.
This prevents periodic viewer updates from replacing a home-page link's hand
cursor with an arrow.

Regression coverage: late authenticated log packet during shutdown; delayed
mobile archive transfer with packet/ACK loss and progress-based drain limits;
password field dimensions, native font metrics and centering at 150% and 300%;
hidden viewer must preserve another control's cursor. Existing clipboard lease,
network, video, input and GUI tests also run.

Physical acceptance: install 0.3.215 on both peers. Check password prompt on the
4K/300% TV, hover the copy link without moving for several seconds and paste its
contents into a local text editor. Repeat after a remote session. Check clipboard
expiry/rotation without sharing passwords or including them in logs. On mobile,
move a window for about one minute, disconnect and allow diagnostic completion;
closing can now take longer while logs are still progressing, at most 30 seconds.
Inspect manifest completion and confirm no late-log protocol failure. Repeat LAN.

Rollback: tag codex/pre-mobile-diagnostics-ui-0.3.214-20260908 and runtime files in
artifacts/checkpoints/before-mobile-diagnostics-ui-0.3.214.

Validation: full fresh scripts/test.ps1 passed for 0.3.215 (exit 0), including the new regressions. Evidence: artifacts/mobile-diagnostics-ui-0.3.215/acceptance.log. Physical acceptance remains pending.
