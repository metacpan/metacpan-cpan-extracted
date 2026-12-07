# Adversarial XS-boundary review and remediation

**Author:** Dr Suman Khanal

## Executive summary and scope

This pass corrects the confirmed tied-value conversion error and malformed
internal XS-container crashes, and hardens selected vendoring paths against
portable path hazards. It also adds operation-arity, RNG-presence and
empty-parameter guards to adjacent XS paths.

It is a targeted remediation of independently reviewed and reproduced
findings, not certification that every API, platform or upstream kernel is
defect-free. Earlier downloads and the initial findings report predate these
corrections. Separate queued work is not claimed as completed here.

## Architecture and interoperability assessment

Perl wrappers normalize public inputs and choose RNGs. XS connects them to
owned double buffers, validity bitmaps and vendored R Mathlib. Native vector
objects use Perl magic free hooks; forward views share reference-counted
buffers. RNG/math calls serialize upstream global state and use scoped
cleanup around callbacks. The inspected implementation is C/XS, not C++;
there are no C++ exceptions or smart-pointer destructors in these paths.

The failure boundary was Perl-to-native container handling, not a change to
the Rmath ABI or statistical algorithms. Tied/magical values can execute Perl
code when read. They must be fetched before testing missingness and retained
when callbacks can change the source that supplied them.

## Findings, reproducers and corrections

### B01 — Medium, confirmed: tied values became NA

**Origin/location:** XS, Rmath.xs, _from_array; baseline around lines 132–140.

**Trigger:** an unfetched tied array or tied scalar element with numeric FETCH.
**Expected:** import the numeric value, preserve undef/NaN distinctions and
propagate a throwing FETCH. **Actual:** values could silently become NA because
SvOK was inspected before fetching magic.

```perl
use v5.36;
use Math::Rmath;
{
    package ReviewNumbers;
    sub TIEARRAY ($class) { bless {},$class }
    sub FETCHSIZE ($self) { 2 }
    sub FETCH ($self,$index) { $index+10 }
}
tie my @numbers,'ReviewNumbers';
say mv(\@numbers); # Corrected: MathVector(10, 11); baseline: NA, NA.
```

**Correction:** retain the input array while reading it and snapshot magical
elements before definedness/numeric checks. FETCH occurs once per imported
element; invalid strings/references still fail rather than being accepted as NA.
The output is mortalized before conversion, allowing ordinary Perl unwinding
to clean it when FETCH throws. Nonmagical scalar imports avoid extra snapshots.

### B02 — Medium, confirmed: invalid internal calls crashed Perl

**Origin/location:** unchecked XS array casts/entries in _concat and
_rank_bounds; baseline Rmath.xs around lines 149–160 and 210–213.

**Expected:** a safe Perl exception. **Actual:** independent bounded processes
running the following calls terminated with exit 139:

```perl
Math::Rmath::_concat(undef);
Math::Rmath::_rank_bounds("wilcox",1,[],1);
```

A sparse concatenation input also failed in the independent review. These
are callable **internal** entry points; ordinary public wrappers were not
shown to crash by these reproducers.

**Correction:** validate array reference types and entries, take owning shallow
snapshots before native traversal, and retain earlier objects when a later
FETCH releases source entries. The private _apply dispatcher now derives its
required argument count and random/nonrandom mode from the same registry that
generates calls. Wrong arity/operation IDs fail before reading uninitialized
arguments; random operations require an RNG. Rank, uniform and hypergeometric
preflights reject empty/incompatible parameters before modulo indexing.

RNG restoration traverses a fixed snapshot rather than repeatedly consulting
a potentially changing source-array length. This is defensive hardening;
the regression does not claim a separately demonstrated state-buffer exploit.

### B03 — Medium, confirmed pathname acceptance; Windows escape unconfirmed

**Origin/location:** maint/vendor-r.pl selection/staging.

The baseline filename selector admitted selected names containing Windows
separators or a colon, for example src/nmath/..\\..\\escape.c. On Linux this
can create a literal backslash-containing filename; a Windows traversal
exploit was **not** executed. The tool also requires a matching explicit
archive checksum, limiting the threat model.

**Correction:** reject backslashes, colons, NUL and dot/dot-dot components in
selected paths before output creation. Existing output paths, including
dangling symlinks, are refused. Malicious correctly checksummed fixtures now
fail without creating an output tree. Selection is not a sandbox for arbitrary
untrusted build code: authenticate the official R archive/checksum separately.

## Ownership, numerical and compatibility assessment

Array snapshots copy Perl scalars/references, not native numeric buffers.
Pinning arrays and magical entries prevents their release during FETCH.
Copied vector references keep the native object alive; MVBuffer view counts,
the read-only borrowing ABI and explicit mutation rules are unchanged.

Normal native calculations, zero-based indexing, vector sorting APIs, RNG
algorithms/seed formats, Inversion/Rejection defaults and the analytical
large-offset variance policy are unchanged. The module still stores doubles.
No vendored R source was edited and no new runtime dependency was introduced.
This is not a promise that private XS functions form a general hostile-code
sandbox or a supported end-user API.

## Tests and verification procedure

* t/08-xs-boundary.t: numeric/NA/NaN tied arrays, unfetched tied elements,
  exactly-once FETCH, invalid/throwing FETCH, subprocess-safe rejection,
  wrong operation/arity, missing RNG, empty parameters, ordinary dispatch,
  tied/growing RNG-state sources and native-object retention.
* t/94-vendor-tool.t: correctly checksummed unsafe selected-path fixtures,
  rejection before staging, and existing checksum/link/identity checks.
* The existing suite checks seeded R behavior, callbacks, buffers/views,
  thread restrictions, precision policies and the installed native header.

Run from the distribution root:

```sh
perl maint/update-docs.pl
perl Makefile.PL
make
prove -b t/08-xs-boundary.t t/94-vendor-tool.t
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl --dist
```

Use the configured make tool on Windows and set the environment variable
appropriately. The archive check rebuilds/tests/installs the actual source
archive into an isolated location. Retain fresh logs and checksums; older
test counts are historical snapshots.

Compiler analysis and native sanitizers should exercise the corrected XS
translation unit and new regressions. A sanitizer build must be separate from
the release build. Do not change the Perl/XS/libm long-double ABI to simulate
another platform. Valgrind availability and the uninstrumented host Perl limit
leak-check interpretations; record what actually ran rather than claiming
exhaustive leak freedom. Hosted Windows/macOS runs, all compiler/Perl versions,
fork-during-native-call behavior and all numerical inputs are not inferred
from local Linux checks.

## Files changed and readiness interpretation

Rmath.xs and include/vector.h implement conversion, ownership and native
container guards; maint/configure.pl generates registry-derived safety metadata;
maint/vendor-r.pl rejects unsafe staged names. The two regression files capture
the failures and adjacent paths. MANIFEST and user/contributor references
package and explain the changes.

Passing targeted/full tests establishes that these reproduced failures are
corrected in tested configurations, not universal production certification.
See the accompanying fresh verification report for actual commands, counts,
sanitizer/analyzer results and limitations.
