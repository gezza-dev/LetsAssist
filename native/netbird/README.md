# LetsAssist NetBird bridge

A C ABI around NetBird's `client/embed`, built as a shared library, so the
Object Pascal application can join a NetBird overlay network without a
separate daemon, a TUN adapter, or administrator rights.

The same shape as `native/crypto`: a C ABI, hand-declared on the Pascal side,
with every allocation freed by the side that made it.

This directory currently holds the phase 0a spike, whose job is to answer two
questions before any of the design depends on the answer:

- do the Go and Free Pascal runtimes coexist in one process;
- how large does the library become once it links `client/embed`, which pulls
  in most of NetBird.

Nothing here requires a NetBird account. `la_netbird_open` builds the client
and stops short of `Start`, which is the first call that needs a real setup
key.
