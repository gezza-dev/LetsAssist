# Diagnostic log compression: 0.3.224

This release preserves the validated 0.3.223 H.264/HEVC codec binaries and adds
lossless diagnostic transfer compression using Free Pascal's statically linked
PasZLib. No additional system DLL or Windows-only compression API is required.

Authenticated session capability 0x2000 enables compressed blocks only when
the peer advertises support. Older peers retain the existing D packets.
Compressed Z packets carry source ID, original offset, original byte count
and hexadecimal zlib data. The protocol envelope stays below 1900 bytes and
compressed payloads stay at most 768 bytes, like existing raw payloads.

The sender tries up to 4096 original bytes during video and 8192 during drain,
halving the block when its compressed result cannot fit. Incompressible input
uses the old raw block without expansion. Compression uses the fast setting,
with at most a few bounded attempts per packet. Existing transport priority,
pacing and the eight-packet window remain in place. No entire log is buffered.

Decompression permits at most 8192 output bytes, requires the exact declared
length and a complete zlib stream/checksum, and rejects trailing data. ACKs,
resume offsets and final SHA256 verification refer to original bytes. Originals
and merged files remain unchanged plain text. Compression does not omit lines.

Transfer statistics report original/payload byte totals before hex/envelopes,
compressed/raw block counts, acknowledged or received bytes and pending bytes.
Cached packet retries do not count again; blocks regenerated after resume or
integrity repair do.
Drain completion and deadline expiration now have distinct diagnostic messages.
The five-second no-progress and thirty-second maximum bounds remain unchanged.
Compression improves throughput but is not a guarantee of completion on every
connection. A partial transfer still retains its original local file.

Validation covers raw and compressed restart, loss, duplicate delivery, prefix
corruption repair, final SHA256 and exact original copies; delayed mobile ACKs,
bounded windows, malformed streams and decompression limits. Physical validation
must check the final mobile manifest is complete, not just video performance.

Use the HEVC launcher on both peers as in 0.3.223. Test LAN and mobile with
motion, a >=90-second pause and immediate disconnect after resumed motion.
Review drain outcome and the merged manifest. A connection with 0.3.223 should
select uncompressed diagnostics while preserving negotiated video behavior.
