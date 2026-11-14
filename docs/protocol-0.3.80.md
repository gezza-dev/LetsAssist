# LetsAssist application protocol 0.3.80

Peers require exact protocol version `0.3.80` and ALPN
`letsassist-0.3.80`.

The control and video wire formats are unchanged from 0.3.79. This release
only updates the MsQuic transport implementation and its diagnostics: ideal
send-buffer events and canceled send completions are local transport events,
not application messages.
