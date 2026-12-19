# Language-neutral PETSGI notes

The Perl distribution is the reference implementation, but the protocol model
should remain implementable in PHP, Python, Go, Rust, or another language.

The following concepts are intended to become specification material:

- normalized operations (`DIRECTORY`, `STAT`, `READ`, `CREATE`, and so on)
- semantic directory entries
- semantic response kinds
- dynamic-resource consistency across stat/range requests
- binding-specific wire contracts
- target-specific executable view contracts

The following are Perl implementation choices and must not become protocol
requirements:

- `CGI::Tiny`
- `Dispatch::Fu`
- `Util::H2O::More`
- Perl callback APIs
- filesystem layout of the materializer

A future conformance suite should be made of language-neutral request/response
vectors. The current Perl mocks are the starting point, not the final standard.
