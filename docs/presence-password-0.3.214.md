# Network changes and one-time passwords — 0.3.214

After the GEEKOM switched networks, the rendezvous repeatedly refused its
registration with `receiver already present`, including after client restarts.
The old WebSocket could remain registered while the new connection was rejected.

The rendezvous now replaces an existing receiver only after validating a fresh
signature and ownership of the requested ID. It removes the previous socket's
role before closing it, so its delayed close cannot announce that the newly
registered peer has gone, and queued relay messages cannot use the retired role.
Additional assistants remain rejected. Password authentication and session
consent are still required by the client protocol.

Clients request an explicit `registered` acknowledgement for the requested ID.
The presence thread reports Attached only after that acknowledgement. Missing
confirmation times out after 15 seconds; a refused registration is reported as
Waiting. Both opening failures and closed/rejected connections wait five seconds
before retrying, with cancellation checked every 200 ms. Acknowledgements are
opt-in to keep older clients compatible with the updated server.

The local one-time password is regenerated during final session cleanup, on
both peers, before automatic listening resumes. Generation guarantees a value
different from the previous password. Both password fields are updated, copied
password cleanup is invoked, and the existing security audit records rotation
without recording the password. The active session-log flag prevents a second
rotation from duplicate Idle events; application startup/listener transitions
alone do not rotate it.

Validation:

* Full fresh `scripts/test.ps1`: passed for 0.3.214.
* Worker TypeScript check and 17 tests: passed, including obsolete receiver
  replacement, delayed close, bidirectional relay, wrong owner and replay.
* Rebuilt Pascal rendezvous tests: acknowledgement and wrong-ID handling,
  no premature Attached state, rejection backoff and retry passed.
* Real Windows WinHTTP client against local Worker: signature, registration
  acknowledgement, introduction and bidirectional envelopes passed.

Evidence: `artifacts/presence-password-0.3.214`.

Deployment order: update the cloud Worker before installing 0.3.214 clients;
the clients require its registration acknowledgement. No schema migration is
needed. After the user completed Cloudflare login, the Worker was deployed on
2026-09-08 as version `9a368818-2620-4e59-9873-a6e975269575` at 100% on
`rendezvous.letsassist.net`. Previous version for rollback:
`33417f08-10e2-40d7-85e0-33fc7a3a8cf2`.

The real Windows client smoke test against production verified signed identity
registration, acknowledgement, peer introduction and bidirectional envelopes.
Deployment snapshots and smoke-test output are in the evidence directory.

Physical check after deployment: reconnect repeatedly over LAN, verify a new
password after each session and rejection of the previous password, then switch
the assisted machine LAN → mobile → LAN without restarting either app. Repeat
after restarting both. Confirm new registration, successful connection and
separate session logs.

Rollback source tag: `codex/pre-presence-password-0.3.213-20260908`.
Previous runtime: `artifacts/checkpoints/before-presence-password-0.3.213`.
