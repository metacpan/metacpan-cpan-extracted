# CI portability fixes and failure reporting

**Author:** Dr Suman Khanal

## What was reported

A Windows run failed maintenance assertions 9, 11, 52 and 66, all 13 malformed
XS-input subprocess checks, and several hostile-archive fixture checks. The
reported run contained 24 test files; the current source also contains the
Dist::Zilla regression file and later header-selection checks.

The subsequent Linux log identified a different issue: the tanpi half-integer
check and the corresponding executable USAGE example failed. Compilation and
the archive-fixture checks passed in that Linux run. A local Linux pass is
still not a substitute for an actual hosted Windows result.

## Non-threaded Perl, strict C11 and XS header order

The native jobs use threaded Perl; exact Dist::Zilla archive verification
deliberately also covers non-threaded Perl. In the reported Perl 5.44 job,
the latter lacked the threaded build's incidental -D_GNU_SOURCE flag.
Rmath.h included system headers before Perl's config.h could expose the libc
features needed by Perl's own headers. Under -std=c11 that produced the
unknown sigjmp_buf type error. The archive and its metadata had built correctly.

Rmath.xs and the internal vector header now include EXTERN.h, perl.h and
XSUB.h before Rmath/system headers. This lets Perl's own configuration select
its required features in time, rather than forcing GNU-specific flags onto
every platform or switching the packaging job to threaded Perl to hide the bug.

t/88-xs-header-order.t checks ordering on all platforms and, on GNU libc,
compiles the actual generated XS after cancelling incidental command-line
feature macros. It reproduced the missing sigjmp_buf/off64_t types before
the change and compiles afterward. It does not alter Perl's configured ABI
or load this additional test object.

The archive/install runner also restores its original working directory when
a checked child fails. Otherwise File::Temp refuses to remove an extraction
directory that is still the current directory, adding a misleading cleanup
warning and leaving files behind. A deliberate failing-child archive verifies
that the original error survives and its extraction directory is removed.

## Linux system math symbol conflict

R's tanpi half-integer contract is NaN, but a system libm may export tanpi with
infinity-at-pole semantics. On ELF, an earlier-loaded definition can preempt
the same C name in an XS shared object. The public registry now explicitly
calls the existing upstream Rtanpi kernel, which implements R's contract.
Vendor bytes, public Perl names and operation ordering stay unchanged.

The regression checks the native mapping and R boundary behavior on all OSes.
On Linux it also preloads a deliberately incompatible tanpi into a fresh
child Perl and proves that it loaded with a constructor marker. Before the
fix that reproduces the pole failure; after the fix the child still returns
R's NaN and exact quarter-period values. Direct installed-R comparisons also
include a vector of poles and regular values. LD_PRELOAD is scoped to the
test child; this is not a production workaround or a precision/ABI change.

## Maintenance files and CRLF

The four maintenance failures were reproduced on Linux using a complete CRLF
fixture, including templates and the bundled workflow:

* Regenerating a stale README changed CRLF to LF instead of restoring its bytes.
* Recreating a missing README did not inherit its template's newline style.
* Updating the version block rewrote line endings in historical verification
  prose outside that block.
* Newly generated root and existing bundled workflows differed in newline style.

ReleaseTools still compares logical LF-normalized text for freshness, allowing
ordinary LF and CRLF checkouts without rewriting files during --check. When a
write is necessary, it now preserves the existing document's newline style.
Missing generated files inherit the appropriate template's style; workflow
mirrors use their shared template's style. Binary staging avoids another
platform-level newline conversion. Tests check both complete LF and CRLF
fixtures without normalizing away historical byte differences.

For mixed-newline files that require regeneration, the first newline determines
the output style. Keep historical source files consistently LF or CRLF.

## Windows subprocess quoting

On Windows, even system LIST must ultimately construct a process command line.
Passing a Perl program containing quotes/metacharacters through -e is therefore
not a reliable way to test native argument handling.

The malformed-XS tests now write each program to a temporary .pl file, with a
space-containing filename, and pass only that filename to the child Perl.
They still require normal exit with the exact expected exception class;
signals, syntax errors and unrelated exceptions remain failures.

The isolated installed-module smoke check also uses a temporary script rather
than a quoted -e program. It verifies the resolved module is under the isolated
installation prefix using File::Spec rather than a Unix-only path prefix.

## Hostile tar fixtures must preserve hostile bytes

Archive::Tar::add_data splits paths through the host File::Spec implementation.
Windows can normalize a backslash/dot-dot filename before it reaches the
vendoring validator. That turns a malicious-name test into a different,
harmless/unselected entry. Reusing an output destination then makes one
unexpected success cause additional misleading failures.

Setting the raw name/prefix after add_data alone is insufficient:
Archive::Tar::write clones each entry and splits its path again. That second
normalization caused the remaining six Windows failures even after the
maintenance and XS subprocess checks passed.

The fixtures add a harmless placeholder, explicitly set the raw name/prefix,
and locally enable the documented Archive::Tar::DO_NOT_USE_PREFIX switch
while writing. These short names then stay in the tar name field without
another host-dependent split. The switch is scoped to fixture serialization;
it does not change the vendoring reader or normal distribution packaging.

On every host, the regression temporarily models Win32 splitting specifically
inside that writer call and asserts it is never used. Without the switch this
reproduces the exact Windows name changes on Linux:

* R-4.6.2/src/nmath/..\\..\\escape.c becomes R-4.6.2/escape.c.
* R-4.6.2/src/include/R_ext/..\\escape.h becomes R-4.6.2/src/include/escape.h.

A real tar write/read roundtrip then asserts that each attack name survived
unchanged; the actual, unmodified vendoring child must reject it before
creating output. Each case has its own destination. This narrow writer
regression is not a substitute for a complete Windows CI run.

All existing rejection/no-output checks remain; no security test was skipped
or relaxed. No unsafe archive member is extracted by the fixture or vendoring
tool. Visibility-attribute warnings and the intentionally rejected metadata
fixture in a passing t/09-dist-zilla.t are not the six failures reported here.

## Reproduce and collect useful diagnostics

From the module root, using the intended Perl and its configured make:

```sh
perl -V
perl Makefile.PL
prove -bv t/06-maintenance.t t/08-xs-boundary.t t/94-vendor-tool.t
```

For a full suite, use make test TEST_VERBOSE=1, substituting gmake/dmake if
that is Perl's configured tool. Do not use Git Bash's Perl instead of the
ABI-matched Strawberry interpreter on Windows.

For R comparisons, set RMATH_RSCRIPT to an absolute R 4.6.2 Rscript path
before running the test command. CPAN end users still do not need R.

When sharing a failure, include:

1. The OS, Perl/compiler version, source commit or archive checksum, and job name.
2. The first failing assertion plus got/expected diagnostics, or the first
   compiler/linker error, with surrounding lines.
3. The summary as additional context, not as a substitute for the actual error.

Use the updated checkout/archive: the version remains 0.80 during unpublished
preparation, so the version string alone does not identify which fixes are
present. A newer file count is not itself proof that CI used the intended source.
Hosted OS jobs must be rerun before reporting them as passing.
