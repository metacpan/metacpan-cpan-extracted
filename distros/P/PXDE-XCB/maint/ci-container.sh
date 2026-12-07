#!/bin/sh
set -eu
# These installs run only inside disposable CI containers, never on user hosts.
case "$FAMILY" in
  debian) apt-get update; apt-get install -y --no-install-recommends build-essential perl libxcb1 ca-certificates ;;
  fedora) microdnf install -y --setopt=install_weak_deps=0 gcc make perl-core perl-devel libxcb tar gzip findutils diffutils binutils ;;
  arch) pacman -Syu --noconfirm --needed gcc make perl libxcb tar gzip findutils binutils ;;
  alpine) apk add --no-cache build-base perl perl-dev libxcb tar gzip binutils ;;
  *) exit 2 ;;
esac
# Arch bundles headers and the linker symlink in its runtime package. Remove
# only these development files in this disposable container, then verify.
if test "$FAMILY" = arch; then
    rm -rf /usr/include/xcb /usr/share/xcb
    rm -f /usr/lib/libxcb.so /usr/lib/pkgconfig/xcb*.pc
fi
# Fedora's Perl toolchain brings Python transitively. It still has no XCB
# development package; strict tool-absence proof comes from the other images.
if test "$FAMILY" = fedora; then
    sh maint/check-runtime-only.sh --xcb-only
else
    sh maint/check-runtime-only.sh
fi
sh maint/test-dist.sh
# Functional tools are added only after the runtime-only archive build passed.
case "$FAMILY" in
  debian) apt-get install -y --no-install-recommends xvfb ;;
  fedora) microdnf install -y xorg-x11-server-Xvfb ;;
  arch) pacman -S --noconfirm --needed xorg-server-xvfb ;;
  alpine) apk add --no-cache xvfb ;;
esac
PXDE_XCB_REQUIRE_XVFB=1 sh maint/test-dist.sh
