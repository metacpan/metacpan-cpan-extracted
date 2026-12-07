# Native storage and interoperability

**Author:** Dr Suman Khanal

Every MathVector owns or shares:

* an aligned, contiguous allocation of IEEE `double` values;
* a packed validity bitmap, one bit per value, **1 = valid**;
* a length and offset;
* a reference-counted allocation owner.

NA has a cleared bitmap bit; the corresponding numeric payload must not be
interpreted. NaN has a **set** bit and a numeric IEEE NaN payload. Never replace
the bitmap with a blanket `isnan()` test.

## Perl descriptor

```perl
my $native = $vector->as_native;
# {
#   abi_version => 1,
#   dtype => 'double',
#   length => ...,
#   data_ptr => ...,
#   validity_ptr => ...,
#   validity_bit_offset => 0..7,
#   owner => $vector,
# }
```

The descriptor keeps the vector alive through `owner`. The data pointer already
accounts for the slice's offset. The bitmap pointer accounts for whole offset
bytes, with the remainder in `validity_bit_offset`.

The caller must retain the descriptor, or another reference to its `owner`,
for the entire borrowing period. Do not retain raw addresses after that
reference is released. Do not free, resize, realloc, or write through these
pointers. These are process-local addresses, not persistence or IPC handles.

## Another XS library

`Math::Rmath::include_dir()` returns the installation directory for `Native.h`.
Add that directory to the other module's compiler include path.

```c
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "Native.h"

/* Inside an XS function, given SV *vector: */
MathVectorNativeV1 view = mathvector_borrow_v1(aTHX_ vector);
double total = 0.0;
for (size_t i = 0; i < view.length; i++) {
    if (mathvector_is_valid_v1(&view, i))
        total += view.data[i]; /* NaN remains a valid NaN */
}
mathvector_release_v1(aTHX_ &view);
```

The helper calls `as_native` once and copies only descriptor metadata. No double
buffer is converted or copied. Retained views may outlive their original lexical
Perl variables, but not their owning interpreter. For exception-safe consumers,
arrange release through a Perl scope destructor or another owned wrapper.
The caller must bounds-check `i` before using the validity helper.

The private `include/vector.h` is **not** the public ABI: it contains module-local
magic tables and allocation machinery. External modules must use `Native.h`
or the descriptor, never clone private structures or use a forged blessed
pointer object.

The separate XS consumer in `t/98-native-consumer.t` compiles against only this
public header, rather than the private vector representation. It checks pointer
identity, validity offsets, NA versus NaN, owner retention/release, empty buffers,
and the fact that a borrowed descriptor is not a snapshot.
The same consumer is also compiled with `PERL_NO_GET_CONTEXT`; all context-using
header helpers receive the caller's explicit Perl interpreter context. This does
not change the version-1 descriptor layout or public borrow/release signatures.

## PDL boundary

A future PDL bridge can borrow the double buffer and retain the descriptor as an
external-data owner. It must also preserve or explicitly translate the validity
bitmap. PDL's BAD-value conventions alone cannot preserve the distinction
between R NA and ordinary NaN without an additional mask.

The current distribution does not create PDL objects or take ownership of PDL
allocations. Arbitrary writable external buffers are intentionally not accepted:
their lifetime, alignment, reallocation, and validity cannot be guaranteed by
this module. Use a copying bridge explicitly until an owning external-buffer
protocol is implemented and tested.

## Performance and concurrency

Default math allocates output, but passes native input pointers directly to C.
Inplace and `out` perform direct writes with no payload copying.
Unit-step forward slices borrow storage. Gathers/filters/concatenation need new
contiguous allocations; no misleading “zero-copy gather” promise is made.

Ithreads create independent interpreters and generators. Native objects use
`CLONE_SKIP` and must not be transferred across threads. The upstream RNG
kernels and Mathlib caches are protected by a process-wide lock. Native
reductions and non-Rmath vector algorithms use independent local scratch.
Custom uniform and normal RNG callbacks run while that lock is held; recursively invoking Mathlib
from them raises an error instead of deadlocking.
Normal-algorithm selection and Box-Muller's spare are owned per generator and
loaded/saved inside that same lock. Integer R states omit the spare; use an RNG
`checkpoint` or `copy` when complete native RNG continuation is required.
