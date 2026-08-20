# LetsAssist 0.3.10 architecture

Version `0.3.10` retains the verified video, remote-input, clipboard, and emergency-stop behavior from
[0.3.9](architecture-0.3.9.md) and separates public device identity from session authentication.

On first application start, the Windows GUI generates a random nine-digit ID formatted as
`123 456 789` and stores it in `%LOCALAPPDATA%\LetsAssist\identity-v1.txt`. Later runs load and validate
that file, so the ID remains stable across application restarts and executable updates. The ID is not
derived from hardware, the Windows account, network addresses, or other machine fingerprints. It is
not secret and is not sent in the LAN protocol yet.

This locally generated ID is provisional until the serverless rendezvous exists. The future service
must claim an unassigned ID or resolve the rare collision before treating it as globally routable.
Reinstalling Windows or deleting the local identity file creates a new ID unless a future protected
identity backup and recovery mechanism is implemented.

Each application process also generates a fresh eight-character password from `a-z0-9` using the
operating-system cryptographic random source and unbiased rejection sampling. The receiver displays
the password for the entire process lifetime. Starting or stopping the listener does not rotate it;
closing and reopening LetsAssist does. Only this password is passed to the existing OPAQUE
authentication boundary, and neither the password nor OPAQUE session keys are logged.

The current LAN prototype still requires the receiver IPv4 address, UDP port, and certificate
fingerprint. The persistent ID is display-only until rendezvous lookup is implemented. Automatic test
consent also remains visibly enabled for private development and is not a release security policy.

An eight-character base-36 password provides about 41 bits of search space. Before Internet exposure,
the rendezvous design must add bounded attempts, per-ID and per-source throttling, expiry/rotation
policy, and abuse monitoring without ever transporting screen, audio, input, clipboard, or files.
