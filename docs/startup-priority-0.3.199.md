# Startup decision priority — 0.3.199

Physical 0.3.198 mobile session 1 had a useful two-window completion estimate
at the ordinary five-second deadline. That deadline reduced 8 to 6 Mbit/s and
reset transport evidence; the next one-second flow deadline arrived 24 ms later.
The faster convergence path therefore lost its opportunity. Source order inside
the GUI timer did not fix independently scheduled deadlines.

The controller now shares StartupTarget eligibility between TryStartupConvergence
(one-second flow) and ObserveSessionAt (ordinary five-second adaptation).
ObserveSessionAt passes the eligible candidate to the existing ObserveAt decision
before it can apply an ordinary reduction. Only one observation is performed:
drop/recovery samples and cooldown suppressions are not counted twice.

All startup eligibility remains from 0.3.198: first 60 seconds of capture, before
any recovery, one accepted fast cut, two fresh strong data-bearing windows,
faster paired completion plus 15% rounded upward, candidate strictly below an
ordinary 25% reduction after profile floor clamping. Existing cooldown applies.
A candidate cannot cause a cut when the supplied congestion level is clear.
After expiry, missing evidence or use of the startup allowance, ordinary
adaptation continues normally. The one-second path remains available.

The GUI logs `Adaptive video startup` with `priority over ordinary reduction`
when the five-second deadline selects convergence. Encoder and queue-budget
updates follow the existing accepted-change path; statistics, not requests,
indicate actual encoder rebuilds. The 0.3.197 static recovery memory and 0.3.196
control protection remain unchanged.

## Verification

An integration fixture feeds the production desktop-change sink with a standing
300000-byte queue and about 3.317 Mbit/s completions. It produces two strong
windows, invokes the ordinary deadline, updates the sink target (which really
resets its evidence), then invokes the flow deadline 24 ms later. Target must
be 3.9 Mbit/s and there must be exactly one reduction. The inverse deadline
order is also checked, as are subsequent ordinary protection, startup expiry,
and exactly one cooldown suppression per ordinary observation.

The fixture models the scheduling/reset failure; it is not a full QUIC or radio
replay. Existing transport, static recovery, real codec, capture, network and
application tests are run by scripts/test.ps1. Evidence is retained under
artifacts/startup-priority-tests. Physical validation remains pending.

The final fresh build and complete suite passed for 0.3.199, including 208
transport/controller assertions. An initial build caught a cleanup-method typo
in the new test, corrected before the successful full run. Runtime SHA256 hashes
and both build/acceptance logs are retained in the evidence directory.

## Physical test

Use 0.3.199 on both peers. Repeat mobile immediate dragging, then disconnect and
reconnect and repeat. Observe time from beginning a drag to visible motion and
time to fluid motion separately from first desktop appearance. If convenient,
include the existing motion/pause cycles, then restart both apps for LAN windowed
and full-screen validation (LAN 0.3.198 was not tested).

This fixes priority between decisions. It does not remove the initial encoder,
keyframe or transmission delay before measurement evidence exists, nor guarantee
that every network produces two qualifying windows. Preserve the 0.3.198 runtime
checkpoint and earlier baselines. No automatic publication.
