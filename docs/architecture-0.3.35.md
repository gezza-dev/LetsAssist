# LetsAssist 0.3.35 architecture

Version `0.3.35` retains the local video-session summaries from
[0.3.34](architecture-0.3.34.md) and corrects their assistant-side lifecycle.

The receive pipeline now starts the same monotonic session clock used by the sender. A summary is
eligible only while that clock is active. The first shutdown snapshots the duration and latest-frame
statistics before clearing the receive resources, then resets the clock. Any later cleanup call is
therefore idempotent and cannot emit a duplicate all-zero summary.

The sender summary path and all measured fields remain unchanged. Summary values are still written
only to the local diagnostic log and contain no screen content, encoded payload, credentials, peer
identity, address, input, or clipboard text.

This increment does not change a platform-neutral interface, application message, video payload,
transport contract, or security rule.
