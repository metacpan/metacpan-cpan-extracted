# Testing

Run `perl Makefile.PL && make && make test`. Tests without X11 always run.
Integration tests launch their own two-screen Xvfb and skip if it is missing.
Set `PXDE_XCB_REQUIRE_XVFB=1` to make missing Xvfb a failure. Set
`PXDE_XCB_XVFB=/path/to/Xvfb` to use a private binary.

By default the test server accepts Unix-domain connections only. For isolated
sandboxes that prohibit Unix sockets, `PXDE_XCB_TEST_TCP=1` enables TCP on the
test server and connects through 127.0.0.1. Use that mode only in a private
test environment: the disposable server has access control disabled.

`sh maint/test-dist.sh` builds the archive, extracts it into a new directory,
builds and tests that copy, installs into a temporary private prefix, loads
the installed module, and checks its ELF dependency on libxcb.so.1.

`sh maint/check-runtime-only.sh` fails if Python, pkg-config, system XCB
headers or the unversioned linker symlink are present. Use it before building
in dedicated runtime-only environments. Xvfb integration runs are separate
from these installation checks, since graphical tools may pull in packages.

Local results and CI coverage will be updated as implementation proceeds.

## Foundation checkpoint results

Local Debian 13, x86-64, threaded Perl 5.40.1, libxcb 1.17.0:

- 27 assertions passed, including two Xvfb screens, fork and ithreads.
- The CPAN-style archive rebuilt, passed tests, installed into a private
  prefix, and loaded. ELF NEEDED includes `libxcb.so.1`.
- No system XCB headers or `libxcb.so` development symlink are installed.
- A separate bubblewrap mount environment hid `/usr/bin` except the build
  toolchain and shell tools, plus `/usr/local` and `/opt`. The strict absence
  check passed and the archive built and installed there. Graphical tests
  skipped because this environment did not expose Xvfb. This is an isolated
  tool-visibility test, not evidence for a second distribution.
- Valgrind 3.24.0: 1,000 connection cycles, zero errors, zero definitely,
  indirectly or possibly lost bytes, unchanged descriptor count. No
  suppressions. `PERL_DESTRUCT_LEVEL=2` makes Perl release its interpreter
  allocations instead of retaining them until process exit.
- Running the fork regression under Valgrind also confirms the documented
  child-only inherited libxcb allocation is abandoned. Do not call that a
  leak-free fork path. The normal-process stress test does not fork with
  live connections. Close connections before forking a long-lived child.

Reproduce memory checks after building:

```
PERL_DESTRUCT_LEVEL=2 valgrind --error-exitcode=99 --leak-check=full \
  --show-leak-kinds=definite,indirect \
  --errors-for-leak-kinds=definite,indirect perl -Mblib xt/stress.pl
```

CI is configured for runtime-only Debian 12/13, Ubuntu 22.04/24.04, Fedora,
Arch and Alpine, plus Debian ARM64; each then adds Xvfb and tests the archive
again. Separate jobs cover Perl 5.20/5.40, with and without ithreads, and
Valgrind. Configuration is not a claim that those jobs have passed.

## Expanded API local results

115 assertions pass with Xvfb over TCP. The archive passes the same suite,
private installation, and runtime dependency check. The isolated tool-absence
build also passes. Events include an independent C fixture for mapping,
configuration, focus, exposure and unsupported synthetic-event delivery.

Valgrind: 1,000 connection cycles, 1,000 property/event/error cycles, 70,000
asynchronous replies with reverse collection and one retained old cookie
across the 16-bit wire-sequence boundary. Zero errors and zero definitely,
indirectly or possibly lost bytes; no suppressions. 25,021 reachable bytes
remain in interpreter/library process state. This is separate from the
explicitly documented inherited-connection allocation in fork children.

The first CI checkpoint passed six runtime-only image/architecture jobs,
Perl 5.40 with and without threads, and Valgrind. It caught older MakeMaker
silently dropping `-l:libxcb.so.1`; the flag now goes through `OTHERLDFLAGS`.
Arch ships development files with its libxcb runtime, so that disposable CI
container removes the bundled system headers, protocol XML and unversioned
linker symlink before the strict absence check. Fedora disables weak package
dependencies. Final CI results will be recorded after these changes run.

## Sanitizers and exception cleanup

All 115 functional assertions passed with AddressSanitizer and
UndefinedBehaviorSanitizer on the local XS build. LeakSanitizer was disabled
for that run (`ASAN_OPTIONS=detect_leaks=0`); unsuppressed Valgrind runs above
provide the separate leak checks. The Perl interpreter, system libxcb and
Xvfb were not rebuilt with sanitizer instrumentation.

A maintainer-only fault build forces a croak after a native reply arrives:

```
make clean
perl Makefile.PL DEFINE=-DPXDE_XCB_TEST_FAULTS
make
PERL_DESTRUCT_LEVEL=2 valgrind --error-exitcode=99 --leak-check=full \
  --show-leak-kinds=definite,indirect \
  --errors-for-leak-kinds=definite,indirect perl -Mblib xt/teardown-exceptions.t
```

1,000 forced decoder exceptions passed under ASan/UBSan and Valgrind. The
Valgrind run had zero errors and zero lost bytes, with no suppressions. This
fault switch does not exist in a normal build. Restore one with `make clean`,
`perl Makefile.PL`, and `make`.

The stress script prints RSS samples and checks descriptors before and after
both lifecycle and protocol work. Increase `PXDE_XCB_STRESS_CYCLES` for longer
runs; `PXDE_XCB_STRESS_REQUESTS` controls the async workload (rounded up to a
batch of 100). Stable RSS is only supplementary evidence, not the leak test.

Fedora's Perl toolchain pulls in Python transitively. Its CI job asserts the
absence of XCB development headers and the linker symlink, but does **not**
claim Python/pkg-config absence. Strict tool-absence checks remain enabled in
all seven other Linux image/architecture jobs. Arch removes inseparably
packaged development files in its disposable container, as described above.

## Verified CI matrix

[CI run 47596604607](https://github.com/haxmeister/perl-PXDE-XCB/actions/runs/47596604607)
passed all 14 jobs at `ad5ce44`. The functional suite at that checkpoint had
121 assertions; the final provenance check adds one license-presence assertion.

| Environment | libxcb runtime | Result |
| --- | --- | --- |
| Ubuntu 22.04 x86-64 | 1.14-3ubuntu3 | Archive, private install, Xvfb pass |
| Ubuntu 24.04 x86-64 | 1.15-1ubuntu2 | Archive, private install, Xvfb pass |
| Debian 12 x86-64 | 1.15-1 | Archive, private install, Xvfb pass |
| Debian 13 x86-64 and ARM64 | 1.17.0 | Archive, private install, Xvfb pass |
| Fedora 43 x86-64 | 1.17.0 | Archive, private install, Xvfb pass |
| Arch Linux x86-64 | 1.17.0 | Archive, private install, Xvfb pass |
| Alpine 3.22 x86-64 (musl) | 1.17.0 | Archive, private install, Xvfb pass |
| Perl 5.20 and 5.40, each threaded and non-threaded | Ubuntu runtime | All four jobs pass |
| Valgrind stress and forced decode exceptions | Ubuntu runtime | Pass, no suppressions |
| ASan + UBSan functional and forced exception tests | Ubuntu runtime | Pass |

Local configuration also correctly rejected an incompatible/masked runtime
and printed installation guidance. The screen and asynchronous examples ran
successfully against the local Xvfb. POD validation passed. The archive check
rejects generated XS C/objects, build directories and Git metadata.

Remaining coverage limits: no XFCE4/XFWM4 desktop session, no 32-bit Linux ABI,
no big-endian CPU, no overnight soak, no runtime older than libxcb 1.14, and
no live generic-extension payload test. Extensions retain raw data rather
than claiming complete decoding. The inherited-connection fork allocation,
blocking operations, 4 MiB property cap and per-connection sequence limit are
documented API limitations, not test failures hidden by suppressions.
