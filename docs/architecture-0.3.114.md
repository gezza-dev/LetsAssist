# LetsAssist 0.3.114 architecture

Version `0.3.114` stops a refused password from looking like a connection that
succeeded and did nothing, and adds the one instrument that could still name
the assisted peer's crash.

## The connection that did nothing

The assistant's log names it in one line:

    23:16:18.472 [ERROR] The temporary password was not accepted for sending:
                         Temporary password must contain exactly 8 characters

The password typed into the dialog was not eight characters. The dialog
accepted it anyway, closed, and `SupplyTemporaryPassword` refused it. The
reason went to a log the operator was not reading, and the session stayed in
`ssAwaitingPassword` with no window open and nothing to press, until the
handshake timed out thirty seconds later. From the outside that is exactly
what the operator described: everything looked fine, and then nothing
happened.

Two things were wrong, and both are fixed.

The rule was only known to the code that sends the password. It is now stated
once, in `CheckTemporaryPassword`, and the dialog asks it on every keystroke:
the button stays disabled until the value is a temporary password, and a value
that is too long or contains a character the alphabet does not have says so
underneath the field. A typo can no longer get past the window. The wording
stays with the caller - the session raises in English, the dialog speaks
Italian - because only the rule needs to be shared.

And a refusal is no longer terminal. The dialog is asked again, carrying the
reason, until the password is accepted or the operator cancels.

## The crash that no layer sees

The assisted peer has now ended three times at the same point, as a connection
closes, with nothing written. Three layers report faults and none of them saw
it: `Application.OnException` covers the main thread's message loop, the
MsQuic callbacks have guarded themselves since 0.3.111, and `ExceptProc` and
`ErrorProc` have caught escaping exceptions and runtime errors since 0.3.112.

So it is neither a Pascal exception nor a runtime error. What is left is a
structured exception that no handler claimed, and Windows offers exactly one
place to observe one before the process ends.

`WindowsFaultReport` installs a top-level exception filter that writes the
exception code, the fault address, and - the part that matters - the module
the address falls inside. Our own executable, `msquic.dll`, a Media Foundation
transform and a display driver are four different investigations, and the
address alone does not distinguish them. Nothing is handled: the filter logs
and returns `EXCEPTION_CONTINUE_SEARCH`, so the process ends exactly as it
would have.

This is an instrument, not a fix. Whether a given fault reaches it or is
claimed by the runtime first is the open question it exists to answer.

## Tests

`CryptoPascalTests` covers `CheckTemporaryPassword` across length and alphabet;
loosening the length check fails it. `WindowsFaultReportTests` covers the part
of the filter that can be exercised without ending a process - turning an
address into a module - including an address that belongs to no module, which
is the case worth reporting.

The dialog's own use of the rule has no test: it needs a form and a keystroke,
and reverting it to the old permissive check breaks nothing in the suite. That
is a real gap, and for now the physical test is what covers it.
