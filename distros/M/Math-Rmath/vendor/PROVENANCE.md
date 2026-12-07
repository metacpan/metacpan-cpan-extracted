# Vendored R sources

For reproducible verification and future upgrades, see
[VENDORING](../docs/VENDORING.md) and `maint/vendor-r.pl`.

* R release: **4.6.2**, SVN revision **90784**, 2026-10-29.
* Official release archive supplied by the user:
  https://cloud.r-project.org/src/base/R-4/R-4.6.2.tar.gz
* Archive SHA256:
  `c297040f6392b1dac6e5c0eb398422cfdaedf540ae2205edb9ad0d10cb10ee00`

The archive's `VERSION` and `SVN-REVISION` identify the release. Selected unmodified
files from `src/nmath`, public `R_ext` headers, `Rmath.h0.in`, `src/main/RNG.c`,
`src/library/base/R/TAOCP.R`, and `src/library/parallel/src/rngstream.c`
are retained under `R/`. Vendored files are verified byte-for-byte against the
checksum-pinned archive; no moving branch or Git mirror is used as the source.
The obsolete `R_ext/PrtUtil.h` from the previous vendor version was removed.

The selected tree contains **144 unmodified upstream files**. Only the four
required R_ext headers (Boolean.h, Print.h, Random.h and RS.h) are retained;
30 unused interpreter/graphics/other interface headers are omitted. R_ext's
Makefile.in remains an upstream reference, not an invoked build script. The standalone
`test.c` demonstration and alternative `sunif.c` RNG are retained as requested,
although they are not compiled into the Perl binding.
All 120 top-level Mathlib C files remain: 119 are compiled separately and
`snorm.c` is included by the owning RNG translation unit. The original RNG.c
and rngstream.c are needed for kernel/matrix extraction, not standalone objects.
Retained upstream Makefiles remain byte-identical provenance/source manifests;
they are not a complete standalone R build tree. Build this binding with its
Makefile.PL.

`maint/configure.pl` reads the vendored `VERSION`, extracts the original uniform
RNG kernels and jump matrices, and replaces the interpreter interface.
`include/rng.h` supplies owned generator state, callback handling, and a C
translation of `.TAOCP1997init`. Normal generation uses upstream `snorm.c`
with Inversion as the default and the other built-in normal methods selectable.
The original snorm.c is included unmodified in the binding translation unit
to isolate its Box-Muller cache per RNG object; it is not separately compiled.

No download, R installation, external R headers, or preinstalled libRmath is
needed when building this distribution.

R source notices are preserved. See COPYING (GPL-2-or-later); individual
headers and the embedded Knuth/Mersenne-Twister code retain their own notices.
