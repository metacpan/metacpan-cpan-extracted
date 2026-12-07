#!/bin/sh
set -eu
case "${1:-}" in
  '') check_tools=1 ;;
  --xcb-only) check_tools=0 ;;
  *) echo 'Usage: check-runtime-only.sh [--xcb-only]' >&2; exit 2 ;;
esac
if test "$check_tools" = 1; then
for tool in python python2 python3 pkg-config pkgconf; do
    if command -v "$tool" >/dev/null 2>&1; then
        echo "Unexpected installation dependency present: $tool" >&2
        exit 1
    fi
done
fi
for dir in /usr/include/xcb /usr/local/include/xcb; do
    test ! -e "$dir" || { echo "Unexpected system headers: $dir" >&2; exit 1; }
done
found=$(for dir in /usr/lib /lib /usr/local/lib; do
    if test -d "$dir"; then find "$dir" -name libxcb.so -print; fi
done)
test -z "$found" || { echo "Unexpected development linker symlink: $found" >&2; exit 1; }
if test "$check_tools" = 1; then
    echo 'Verified absence of Python, pkg-config, system XCB headers and libxcb.so.'
else
    echo 'Verified XCB runtime-only files; Python/pkg-config absence not asserted.'
fi
