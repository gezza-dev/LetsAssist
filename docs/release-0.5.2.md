# LetsAssist 0.5.2

Nostr is the default signaling transport; ntfy is the fallback. Both carry the
complete admission and endpoint exchange. Production no longer starts a Cloudflare
Quick Tunnel, accesses the project's Named Tunnel, or needs cloudflared.exe.
NetBird and the authenticated desktop/file-transfer connections are unchanged.

## Identity and authentication

On first startup, the persisted signing key is retained and its public key derives
a stable 12-digit ID. The previous server-assigned nine-digit ID is replaced.
Both peers must use version 0.5.2 and the newly displayed ID. Existing saved targets
are retained, but old numeric IDs cannot locate the upgraded peer.

Packets have device signatures, attempt IDs, message IDs, sequence numbers and a
90-second expiry. The receiver verifies that its advertised public key derives the
entered ID; OPAQUE still requires the one-time password and binds authentication to
both public keys, the attempt and the selected transport. Endpoint and NetBird
address envelopes are encrypted using the resulting session key.

Public services can observe topic hashes, timing, signing keys and admission protocol
messages (including peer display names); these are not a private directory.
The numeric ID is a locator, not a secret or proof of password knowledge. Signatures
alone do not provide confidentiality. Services can deny delivery. Client expiry and
ephemeral/no-cache requests cannot guarantee that a third party erases its copies.

## Routing and proxy

The assisted peer subscribes to both transports. The technician tries Nostr across
three relays, then starts ntfy if discovery fails or receives no answer within eight
seconds. An exchange remains on its selected transport once authentication begins;
a wrong password does not trigger fallback. A subsequent connection tries Nostr again.

WebSockets and HTTP publications reuse the application's WinHTTP/proxy transport,
including manual HTTP/HTTPS/SOCKS5 and system PAC/WPAD. Certificate verification and
credentials keep the existing policy; no direct-network bypass is introduced.

Retransmissions, acknowledgments, ordering and duplicate suppression are bounded.
Nostr uses ephemeral kind 29382; ntfy uses two directional topics with Cache:no and
Firebase:no. Public relay availability and ntfy quotas remain external dependencies.

## Interface and proxy profiles

The quality monitor now shows FPS, Bitrate (Mbps), Codec, NetBird, Rendezvous
(Nostr/Ntfy), and Proxy (Assisted/Technician). The duplicate Speed row is removed.
Proxy flags use YES/NO in assisted/technician order and describe each peer's active
proxy routing policy, independently of NetBird Direct/Relayed. They are exchanged
in the authenticated session capabilities; addresses and credentials are not sent.
An older peer without this metadata is shown as `--`, as is a connection without
a public rendezvous. PAC can choose different routes for different destinations;
the flag does not claim that every packet traverses the proxy.

Manual HTTP, HTTPS, and SOCKS5 profiles are stored independently in settings.json.
Each retains its server, port, username, protected password, and certificate setting.
Selecting a type restores its profile; Save persists the selected profile. Existing
settings migrate on save, and Direct mode continues to show empty/default controls.

File browser names and sizes use the theme text color, including light gray in the
dark theme. The main header explicitly shares the status bar's background color.
Form definitions remain editable in Lazarus. This update retains version 0.5.2.

The quality monitor is now translucent (210/255 opacity) and can be dragged by
its background or text. Its position is clamped to the displayed remote desktop,
excluding letterboxing, and is retained proportionally through window resizing,
fullscreen changes, and DPI changes during the viewer's lifetime. Dragging does
not send remote mouse input. Windows composes the layered child over the video;
no frame readback or additional network messages are needed. Automatic hiding
behind remote windows is not part of this change.

## Validation details

`scripts/test-public-rendezvous.ps1` covers signed/expired/tampered packets, encrypted
endpoint messages, routing, and a local fixture that drops a packet and duplicates
deliveries. `-PublicNetwork` additionally runs native two-peer OPAQUE exchanges over
real Nostr and ntfy services, using temporary keys and no production credentials.

Version 0.5.2 is the validated reference release. Physical tests passed for Nostr
in LAN and on mobile, directly and through an HTTPS proxy, and for ntfy directly
and through an HTTPS proxy. The interface, independent proxy profiles, and movable
translucent quality monitor were also validated by the user. Automated tests cover
authentication, fallback, protocol handling, proxy profiles, GUI layout, drag bounds,
DPI/fullscreen changes, startup, and clean shutdown.

To exercise ntfy deliberately, close the technician application and start it with
`Start-LetsAssist-Ntfy-Test.cmd` from the extracted ZIP. The assisted peer can keep
running normally. This process-only diagnostic override does not alter settings;
normal startup restores Nostr preference. The automated fixture tests actual
failure-triggered fallback separately.
