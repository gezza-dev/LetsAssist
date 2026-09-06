# Transport evidence before bitrate reduction — 0.3.193

The previous controller could reduce bitrate by 25% on discarded inputs alone:
four drops in one observation, or drops in two consecutive observations. Encoder
input replacements could independently cause a reduction. Neither count proves
that the transport cannot sustain the target. After an encoder rebuild, temporary
work and a large keyframe could therefore contribute to another cut.

In 0.3.193 the live session uses confirmed transport pressure for network-driven
bitrate reductions. Drops and replacements continue to control capture pacing,
latest-frame admission and recovery eligibility. They no longer independently
lower the bitrate. There is no LAN override or assumption about link speed.

## Transport observation

`LetsAssistTransportPressure` observes pending bytes and cumulative completed
bytes in the existing capture pacing callback. It adds no polling thread,
bandwidth probe, frame submission or idle capture. Measurements use the local
transport clock and never subtract timestamps from different peers.

Each window lasts at least one second. A slow window requires all of:

- pending work at the end and in at least 75% of the sampled time;
- some completion progress, below 90% of the current target bitrate;
- estimated queue residence of at least 150 ms.

Residence is the time integral of sampled pending bytes divided by completed
bytes in that window. It is an estimate of queue pressure, not a measurement of
individual packet delay or display latency. Two consecutive slow windows confirm
pressure. Independently, pending work with no completion progress for two seconds
confirms a stall. Empty queues immediately clear the signal.

The existing five-second adaptation observation consumes this signal only while
fresh (no older than 1.5 seconds). Clock rollback, counter reset, an observation
gap over 1.5 seconds, capture restart or a target change discards old evidence.
A further reduction after a target change needs new observations. The existing
five-second reduction cooldown, target floor and 25% reduction step still apply.

Completed throughput is not available bandwidth: source-limited or idle traffic
cannot measure spare capacity. The queue occupancy and residence conditions avoid
treating low traffic alone as congestion. MsQuic send buffering is disabled in
this application; completion indicates transport progress, not successful decode
or presentation. ACK delay can contribute to residence: this is a conservative
pressure heuristic, not proof of exhausted physical bandwidth. Byte queue budgets
and prompt pacing continue to bound latency
while evidence accumulates. This change does not enlarge those budgets or exempt
keyframes from queue protection.

## Local protection and recovery

Encoder replacements alone now affect pacing. Existing protection for critical
CPU load, a running encoder call lasting at least two seconds, and repeated fresh
slow encoder observations remains. Thus a bitrate reduction can still be caused
by confirmed local overload on a fast LAN; logs distinguish it from transport
pressure. Receiver pressure remains a pacing signal.

Discarded inputs still interrupt the healthy recovery streak. A boundary case was
also corrected: a drop on the sixth otherwise healthy sample cancels an already
computed recovery decision. The bounded static quality recovery from 0.3.192
remains: one eligible increase and at most three retained-image refreshes. At the
profile ceiling it submits no refinement frames.

The controller retains its legacy drop-only option for existing callers/tests;
the GUI session explicitly disables it when passing the classified pressure.

## Diagnostics and validation

`Video transport pressure` reports the bitrate pressure level, reason, window
completion rate, estimated residence, pending permille, consecutive bad windows
and time without completion progress. `Video bitrate adapted` now also records
`bitrate network`; the existing raw `network` field continues to describe pacing.
Use these with `Video sender pressure` to attribute an actual reduction.

`VideoTransportPressureTests` covers slow links, high completion rates, low
source traffic, repeated brief bursts, stalled/resumed/idle transport, observation
resets and freshness, controller recovery, and production change-filter sampling
and target resets. A selected sequence of drop counts from the 0.3.192 physical
test reproduces the legacy 8 → 2.53125 Mbit/s cascade; with clear transport
evidence the new decision path stays at 8 Mbit/s. This is a counterfactual test,
not a reconstruction of sub-second network measurements absent from those logs.

Full `scripts/test.ps1` passed, including 90 transport assertions, 84 sender
checks, 57 static-desktop probes, real software/hardware codec refinement and
the application, network, capture, input and crypto suites. The acceptance run
is recorded locally in `artifacts/throughput-pressure-tests/acceptance-0.3.193.log`;
runtime hashes are in `runtime-0.3.193-sha256.csv` beside it. Synthetic tests cannot
establish the GEEKOM's visual quality or the actual cause of its previous bursts.
0.3.191 remains the physically verified baseline; 0.3.193 is a new candidate.

## Physical validation

Run 0.3.193 on both peers with the assisted desktop at 4K. In windowed and then
full-screen mode, drag a window continuously or scroll text for 30 seconds, leave
the desktop still for 60 seconds, and repeat. Check fluidity, text sharpness,
final window position and any transient softening. Save the usual merged and
assisted native logs, including shutdown.

Look for unnecessary reductions/rebuilds disappearing, unchanged dimensions,
prompt final delivery and low idle activity. Zero refinement frames is correct
if bitrate remains at its ceiling. If reductions occur, inspect their classified
transport or local reason. Actual constrained-link behavior is covered by
deterministic tests here and still needs a separate physical network test.
