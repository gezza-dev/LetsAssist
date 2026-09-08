# Cancellation and assisted-window cleanup — 0.3.217

Cancelling the password prompt restores receiver presence. Previously, a
presence thread still opening its WebSocket could outlive the 1.5-second stop
budget. The UI dropped its reference, and application destruction could free
the crypto library before that worker used its borrowed signer again.

Cancelled workers now remain owned in TRetiringThreads until they finish.
Normal UI ticks reap completed workers. Application CloseQuery requests
cancellation and defers closing while workers remain, showing “Closing
connections...” and preventing new UI actions. The timer remains responsive.
Destruction joins all retained presence and identity workers before releasing
crypto. Final queued UI events are discarded, not dispatched after resources
have been freed.

Cancellation is permanent for a rendezvous client/transport. A socket returned
after cancellation is aborted without sending hello. Cancellation prevents
further transport stages and identity fallback claims. Access to the client's
shared socket reference is synchronized. The identity task now frees its client
in a finally block, including successful and unavailable early returns.

WinHTTP HTTP/upgrade requests use explicit 15-second per-phase timeouts.
Cancellation is cooperative at synchronous API boundaries: a pending call may
still need to return or time out. It is not forcibly closed from another thread.
The UI retains the worker and waits asynchronously rather than discarding it.
This follows the [WinHTTP concurrency rules](https://learn.microsoft.com/en-us/windows/win32/winhttp/concurrency-in-winhttp).
The timeout is not a guarantee of a 15-second total application shutdown.

Stopping video no longer restores the assisted main window. Final session
cleanup first leaves the overlay, disposes session credentials, rotates the
one-time password, saves/stops the diagnostic archive, ends the session log and
applies retention. The next UI tick restores the window once retained workers
are finished. A newly ready session cancels an obsolete restore request.
Explicit application closure waits for the active session's cleanup too.

Diagnostic transfer limits are unchanged: progress extends the drain up to its
existing hard limit; a stalled connection can still produce a declared partial
archive. Remaining minimized does not promise delivery when the network fails.

Regression coverage in scripts/test-shutdown.ps1:

- Repeated cancellation during delayed socket opening, ownership beyond the old
  timeout, no late hello or reconnect, and no work on an already cancelled client.
- Identity success/cancellation releases the client and transport; cancellation
  does not fall back to another identity claim.
- Real MainForm video stop/final-idle cleanup keeps the assisted window minimized
  while a worker remains; completion restores it. Closing waits without blocking
  the UI or releasing crypto prematurely. Test-only access changes visibility,
  not the compiled method bodies, and uses separate unit output.
- Native WinHTTP upgrade and POST requests against a delayed loopback server:
  cancellation returns promptly, late successful responses are rejected, and
  workers join. A noncancelled upgrade against the same fixture succeeds.

Validation passed: fresh full scripts/test.ps1 (exit 0), final application
rebuild and test-app.ps1, and the strengthened native cancellation test with
successful HTTP/WebSocket responses and an uncancelled control case.

Physical acceptance on both 0.3.217 peers: Cancel at the one-time password prompt
and immediately close the assistant, repeating with LAN/mobile. Then establish
a session and click Disconnect on the assistant: the assisted app must remain
minimized through log draining and cleanup, then return. Check the merged
manifest and both shutdown logs. No cloud deployment is needed.
