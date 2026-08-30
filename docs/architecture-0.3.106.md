# LetsAssist 0.3.106 architecture

Version `0.3.106` asks for the temporary password after the peer has answered,
not before. It is the first step of the interface rework.

## Why the order was wrong

`Connect` took the password as a parameter, so the operator typed a secret
before anything was known about the address they had been given. If nothing
was listening there, or the machine spoke a different protocol, or the peer
was an older version, the password had already been typed for nothing — and
the failure that came back could not distinguish "wrong password" from "wrong
address" without reading the log.

## Where the pause belongs

Exactly one place, and the code says why. The assistant builds the
authentication transcript from both names, both nonces, both capability sets,
both protocol versions and the TLS channel binding. When that is complete the
peer has demonstrably answered, agreed a protocol version and a codec, and
sent its nonce — it is there and listening. No further exchange can precede
the credential request, so pausing costs nothing.

The session therefore reports `ssAwaitingPassword` and stops.
`SupplyTemporaryPassword` resumes from precisely that point through
`StartAssistantLogin`, which is the login half factored out of the transcript
handler.

## The prompt

`TPasswordPromptForm` is built in code rather than from a form file: it is
four controls and a set of sizes, and the sizes are the point. The entry is
46 pixels tall with a 24-pixel font, because a person copying an
eight-character code off another screen should not be squinting. It is centred
on the window that owns it rather than on the display, since that is where the
operator is already looking, and it names the peer so they can see which
machine they are authenticating against.

Cancelling disconnects rather than leaving a half-open connection waiting for
a password that is not coming.

## Verification

`SessionTests` asserts the pause happens and that supplying the password
clears it; `MsQuicSessionIntegrationTests` does the same over a real QUIC
connection, waiting for `ssAwaitingPassword` before handing over either the
correct or the deliberately wrong password. Removing the pause fails the suite
outright — the OPAQUE login start rejects an empty password, which is the
honest failure for an assistant that tried to authenticate with nothing.

## Still to come

The main window is unchanged in this version. Its rework, the settings pages
and the remote-control window are the next steps.

## Wire format

Unchanged; only the timing of `OPAQUE_CREDENTIAL_REQUEST` moves.
