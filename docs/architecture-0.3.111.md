# LetsAssist 0.3.111 architecture

Version `0.3.111` fixes the crash introduced in 0.3.107 and closes the hole
that let it destroy its own evidence.

## The crash

0.3.107 moved the bench controls onto a diagnostics page and deleted the
remote-screen preview with `FreeAndNil(GroupRemoteScreen)`. Freeing a group
box frees its children, so `ImageRemoteScreen` and `LabelRemoteScreen` were
destroyed with it - but the form's published fields still pointed at them, and
eight places in the code still used them.

The worst of the eight is in `UpdateButtons`:

    if not CanSendRemoteInput then
      ImageRemoteScreen.Cursor := crDefault;

`UpdateButtons` runs after every session state change, and `CanSendRemoteInput`
is false for all of them until control is granted. So from the moment the
application started, every state change wrote through a dangling pointer. A
freed block that has not been reused absorbs the write silently, which is why
an idle application looked healthy. Connecting allocates buffers and TLS state,
the block gets reused, and the write then corrupts live data - so the process
died shortly after connecting, on whichever peer connected, with no exception
and no log line.

`StopVideoSession` and the frame renderer touched the same two controls.

## Why nothing was logged

None of the four MsQuic C callbacks had an exception boundary. MsQuic's
Execution documentation states that the library runs in-process and delivers
every event on its own worker threads, calling the application's handler
directly from C. A Pascal exception leaving one of those handlers unwinds
through frames with no handler for it and takes the process down where it
stands - past `Application.OnException`, past the file logger added in 0.3.104.

The four callbacks now catch everything, write the fault to the log, and
return `QUIC_STATUS_INTERNAL_ERROR` - `$80410003`, taken from `msquic_winuser.h`
in the 2.5.8 sources, not from memory. The documentation requires the handler
to return a status for every event; refusing the event is the truthful answer
when the application is in a state it did not expect.

## How the fix is guaranteed

The preview controls are deleted from `MainForm.lfm` and from the class, not
freed at run time. Every remaining reference is therefore a compile error, and
the compiler found all eight. That is a stronger guarantee than a test: the
controls cannot come back as dangling pointers, because they do not exist.

Where the removed controls carried information, it moved to the log rather
than being dropped. Pointer normalisation, whose fallback surface was the
preview, now reports that it cannot map a point instead of measuring against a
control that is gone.

## Why 0.3.106 to 0.3.110 looked fine

They were never connection-tested. 0.3.105 was the last version taken through
a session, and the four releases after it changed the main window, the viewer
and the authentication flow without a two-peer run. The fault was present from
0.3.107 and was found on the first connection attempt after it.

## Tests

The full suite passes. `MsQuicAbiTests` now checks the internal-error status
against the header value. The dangling references have no test because they
have no run-time existence left to test.
