#!/bin/sh
# Build PerlVips with AddressSanitizer + UndefinedBehaviorSanitizer in a
# temporary copy and run the test suite under them.
#
#   tools/test-sanitizers.sh            # all tests
#   tools/test-sanitizers.sh t/threads.t t/source-custom.t
#
# perl itself is not instrumented, so the sanitizer runtimes are preloaded.
# Leak detection is off: GLib and perl keep some memory until exit on
# purpose; GObject leaks are checked with VIPS_LEAK=1 instead.
# Exit code: 0 when all tests pass and no sanitizer reported anything.
set -eu

src=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cd "$src"
tar --exclude=blib --exclude='*.o' --exclude='*.so' --exclude='*.bs' \
    --exclude='lib/Vips/*.c' --exclude=lib/Vips.c --exclude=Makefile \
    -cf - lib t tools typemap vips_perl.h Makefile.PL MANIFEST | tar -xf - -C "$work"
cd "$work"

flags="-O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined"
lddlflags="$(perl -MConfig -e 'print $Config{lddlflags}') -fsanitize=address,undefined"
preload="$(gcc -print-file-name=libasan.so):$(gcc -print-file-name=libubsan.so)"
perl Makefile.PL >/dev/null
# make also runs perl on the instrumented modules (Vips::Operations POD),
# so it needs the sanitizer runtimes too
LD_PRELOAD="$preload" ASAN_OPTIONS="detect_leaks=0:verify_asan_link_order=0" \
    make OPTIMIZE="$flags" LDDLFLAGS="$lddlflags" >/dev/null

[ $# -gt 0 ] || set -- t/*.t
status=0
for test in "$@"; do
    # the sanitizer runtimes only for perl, not for grep etc. below
    if out=$(LD_PRELOAD="$preload" ASAN_OPTIONS="detect_leaks=0:verify_asan_link_order=0" \
            UBSAN_OPTIONS="print_stacktrace=1" perl -Mblib "$test" 2>&1); then rc=0; else rc=$?; fi
    if printf '%s\n' "$out" | grep -qE 'ERROR: AddressSanitizer|runtime error:'; then
        echo "$test: SANITIZER REPORT"
        printf '%s\n' "$out" | grep -E -A20 'ERROR: AddressSanitizer|runtime error:'
        status=1
    elif [ "$rc" -ne 0 ]; then
        echo "$test: FAILED (exit $rc)"
        status=1
    else
        echo "$test: ok"
    fi
done
exit $status
