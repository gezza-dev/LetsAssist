# LetsAssist 0.3.17 architecture

Version `0.3.17` retains explicit temporary-password rotation from
[0.3.16](architecture-0.3.16.md) and adds a bounded local security audit.

`LetsAssistSecurityAudit` is a platform-neutral file sink with a closed event enumeration. Callers
cannot add arbitrary text, peer data, passwords, addresses, clipboard contents, or diagnostic details.
The GUI records application start/stop, password rotation, receiver listening, incomplete and
successful authentication, role-specific session readiness, and closure.

The current log is `%LOCALAPPDATA%\LetsAssist\security-events-v1.log` on Windows. Each line contains a
local timestamp and one fixed event name. Before an append would exceed 256 KiB, the current file
replaces a single `.previous` file. Total audit retention is therefore bounded to two 256 KiB files.
Write failure disables audit for the process and emits a content-free diagnostic warning without
preventing assistance.

This development audit is not signed or tamper-resistant and has no GUI viewer or export path. Those
properties, retention policy controls, and privacy review remain future release work.
