# LetsAssist 0.3.88 architecture

Version `0.3.88` closes a teardown race that reported a video failure at the
end of every normal session, and roughly doubles the picture rate the
assistant falls back to while a swap chain is stalled.

## The teardown race

Every 0.3.8x session ended with two errors on the assisted side:

```
Screen video failed: Frame sink failed:
  Video encoder worker failed: QUIC video stream is not open
Screen video worker failed: Frame sink shutdown failed:
  Video encoder worker failed: QUIC video stream is not open
```

Both come from one recorded encoder-worker error, surfaced once by the next
captured frame and once by the sink shutdown.

0.3.66 had already recognised this race and guarded it, but with the wrong
question:

```pascal
except
  if FSession.CanSendVideo then
    raise;
end;
```

`CanSendVideo` describes the *session*: state, role, capabilities, negotiated
codec. It says nothing about the QUIC stream. The two are torn down by
different threads and in either order, and the observed order is the one the
guard does not cover:

| time | assisted side |
|---|---|
| 08:49:38.579 | the peer's disconnect shuts the streams down; `FVideoStream := nil` on the MsQuic callback thread |
| 08:49:38.813 | the encoder worker submits one more frame — the stream is gone |
| 08:49:38.875 | the `DISCONNECT` control message is finally read; only now does the session leave `ssReady` |

For those 296 ms the session honestly reports that it can send video, so the
guard re-raised and a normal teardown became a logged failure.

The transport now answers the question the guard actually needs.
`ILetsAssistVideoTransport.VideoSendClosed` reports the open-then-gone
transition specifically — not merely "no stream", because a send attempted
before the stream was ever opened is a programming error and must stay fatal.
A send failure is swallowed only when the session still believes it can send
*and* the transport confirms the stream has closed underneath it. A failure
with the stream still open remains fatal, so a broken encoder or transport is
still reported for the whole session.

`SessionTests` drives a real authenticated session to `ssReady`, makes the
mock transport fail a send with the stream reported closed, and asserts
silence; it then repeats the identical failure with the stream open and
asserts the exception survives. Restoring the 0.3.87 predicate fails the first
assertion, which is what makes the test worth having.

## The stalled-presentation floor

0.3.87 bounded the DXGI frame-latency wait so a stalled swap chain could no
longer park the presenter worker forever. The 0.3.87 session shows that
working: the wait timed out 14 times and presentation continued instead of
freezing.

It also shows the cost of the value chosen. After each window recreation in a
Remote Desktop session, frame retirement stalls for seconds:

| sample | presented | displayed |
|---|---|---|
| 08:48:56 | 836 | 20.9 FPS |
| 08:49:06 | 947 | 5.0 FPS |
| 08:49:11 | 978 | 6.2 FPS |
| 08:49:16 | 1015 | 7.4 FPS |
| 08:49:21 | 1117 | 20.4 FPS |

Fifteen seconds at 5-7 FPS, then unaided recovery. With the latency object
silent, the 250 ms timeout was setting the rate.

The timeout is now 100 ms. A healthy swap chain signals within about a frame
interval, so at 60 Hz any value well above 16 ms leaves the gate untouched and
this constant governs only the stalled case. Presenting faster than the chain
retires cannot run away: with a maximum frame latency of one, `Present`
applies its own back pressure.

This raises the floor; it does not remove the stall. The underlying cause is
that a recreated window in an RDP session takes seconds to start retiring
frames, and that is the thing to attack next if the degradation proves
noticeable in use.

## Wire format

Unchanged.
