# OID buffers and versioned structs

## OID buffers

libgit2 passes object IDs as a pointer to 20 raw bytes. Perl code has to
allocate that buffer itself and keep it alive across the call:

```perl
use FFI::Platypus::Buffer qw( scalar_to_buffer );

my $oid    = "\0" x 20;                  # Git::Libgit2::GIT_OID_RAWSZ
my ($optr) = scalar_to_buffer($oid);
my $content     = "hello\n";
my ($cptr, $clen) = scalar_to_buffer($content);

check_rc Git::Libgit2::FFI::git_blob_create_from_buffer($optr, $repo, $cptr, $clen);
# --- $oid and $content must both still be alive at this point ---

print Git::Libgit2::oid_to_hex($optr), "\n";
```

`oid_from_hex` and `oid_to_hex` convert between the raw form and the
40-character hex string. Note the asymmetry: `oid_from_hex` returns a *scalar
holding the bytes* (pass `scalar_to_buffer` on it to get a pointer), while
`oid_to_hex` wants the *pointer*.

## Versioned structs

The layout of libgit2's options structs changes between releases. How to
allocate them is in the POD of
[`git_fetch_options_init`](../lib/Git/Libgit2/FFI.pm), and why no field offset
may be compiled in is in the POD of
[`fetch_options_prune_offset`](../lib/Git/Libgit2.pm). A new binding that needs
to poke a field inside such a struct probes the offset the same way.
