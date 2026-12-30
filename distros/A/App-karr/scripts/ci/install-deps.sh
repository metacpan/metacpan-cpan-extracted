#!/usr/bin/env bash
# Install what build-binary.sh needs, for the release-binaries workflow.
# Usage: scripts/ci/install-deps.sh [<dir of dist tarballs>]
#
# With a directory, our four dists (Alien::Libgit2, Git::Libgit2, Git::Native,
# MooX::Cmd) come from the tarballs in it -- versions not on CPAN yet. Without
# one they come from CPAN, as for a release.
set -euo pipefail
dists="${1:-}"

# TAR_OPTIONS silences GNU tar's warning on the com.apple.provenance pax header
# some CPAN tarballs carry (cosmetic).
export TAR_OPTIONS="${TAR_OPTIONS:---warning=no-unknown-keyword}"
[ "$(uname -s)" = Darwin ] && unset TAR_OPTIONS    # bsdtar does not know it

# ALIEN_INSTALL_TYPE=share is for what ends up in the binary, not for build
# tools: Alien::cmake3 must use the installed cmake, so it goes first, without
# it. Everything installed under share builds from source -- libgit2, and the
# libffi that FFI::Platypus links, which would otherwise be a runtime library
# the target has to have.
cpanm --notest Alien::cmake3 Alien::Build

if [ -n "$dists" ]; then
  tarball() {
    local found=("$dists/$1"-[0-9]*.tar.gz)
    [ -f "${found[0]}" ] || { echo "ERROR: no $1 tarball in $dists" >&2; exit 1; }
    printf '%s' "${found[0]}"
  }
  alien=$(tarball Alien-Libgit2); lib=$(tarball Git-Libgit2)
  native=$(tarball Git-Native); cmd=$(tarball MooX-Cmd)
  ALIEN_INSTALL_TYPE=share cpanm --notest "$alien"
  ALIEN_INSTALL_TYPE=share cpanm --notest "$lib"
  cpanm --notest "$native" "$cmd"
else
  ALIEN_INSTALL_TYPE=share cpanm --notest Alien::Libgit2 Git::Libgit2 Git::Native
fi

cpanm --notest --installdeps .
cpanm --notest PAR::Packer
# The CA bundle the Windows and macOS programs carry.
case "$(uname -s)" in MINGW*|MSYS*|Darwin) cpanm --notest Mozilla::CA ;; esac
