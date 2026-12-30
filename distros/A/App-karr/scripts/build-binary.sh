#!/usr/bin/env bash
# Build a standalone `karr` binary with PAR::Packer (pp).
# Run from the checkout root. Requires perl, a share-build Alien::Libgit2 +
# Git::Native, and PAR::Packer on PATH/PERL5LIB. Output: $KARR_BIN_OUT
# (default ./karr, on Windows ./karr.exe and, beside it, $KARR_BIN_GUI_OUT,
# default ./karrw.exe). On macOS the binary is ad-hoc signed. Reference:
# .claude/skills/karr-single-binary/references/pp-recipe.md
#
# Windows: run from Git Bash or MSYS2 bash with Strawberry Perl first on PATH
# (perl, pp and Strawberry's c\bin, which carries objdump). Two programs come
# out, as with perl and wperl: karr.exe is a console program, for shells;
# karrw.exe is a GUI-subsystem program (pp --gui), for agent hooks, which opens
# no console window.
set -euo pipefail

windows=
[ "$(perl -e 'print $^O')" = MSWin32 ] && windows=1

OUT="${KARR_BIN_OUT:-./karr${windows:+.exe}}"

# Alien::Libgit2 must be a share build, or dynamic_libs resolves to host paths
# that are absent on the target and FFI dlopen fails at runtime.
install_type=$(perl -MAlien::Libgit2 -e 'print Alien::Libgit2->install_type')
if [ "$install_type" != "share" ]; then
  echo "ERROR: Alien::Libgit2 install_type='$install_type', need 'share'." >&2
  echo "Reinstall with ALIEN_INSTALL_TYPE=share before building." >&2
  exit 1
fi

DISTDIR=$(perl -MAlien::Libgit2 -e 'print Alien::Libgit2->dist_dir')

# -M only the JSON XS backend that is actually installed: -M on an absent
# module aborts pp. JSON::MaybeXS chooses one at runtime; bundle what is present.
json_mods=()
for m in Cpanel::JSON::XS JSON::XS JSON::PP; do
  perl -M"$m" -e1 >/dev/null 2>&1 && json_mods+=("-M" "$m")
done

# -I lib: put the checkout's lib/ on @INC so the -M 'App::karr::**' glob (and
# bin/karr's own `use App::karr::*`) resolve even when karr itself is not
# installed -- e.g. a fresh CI container that only installed the deps. Without
# it the glob finds nothing and the packed binary dies at startup on the first
# missing App::karr::* module.
#
# -a share: karr's own share/ (the skills `karr skill` and `karr init
# --claude-skill` install) goes where an installed dist's share lands,
# auto/share/dist/App-karr below an @INC dir -- $PAR_TEMP/inc/lib at runtime,
# the same place Alien-Libgit2's goes -- so File::ShareDir::dist_dir finds it.
# pp packs no share tree on its own, and SkillFile's other lookup, share/ next
# to the lib/ it was loaded from, has no checkout to find inside the binary.
# Missing it, the binary builds and passes every --help, then every `karr
# skill` action dies with "Could not find .../SKILL.md" (k308). pp only warns
# about an -a path that is not there and still exits 0, so it is
# verify-binary.sh's trap 3 that fails a binary without it.
pp_args=(
  -I lib
  -M 'App::karr::**' -M 'App::karr::Cmd::**'
  -M YAML::XS
  -M JSON::MaybeXS "${json_mods[@]}"
  -M Module::Runtime
  -M MooX::Cmd -M 'MooX::Cmd::**'
  -M MooX::Options -M 'MooX::Options::**'
  -M Git::Native -M 'Git::Native::**'
  -M Git::Libgit2 -M 'Git::Libgit2::**'
  -M Alien::Libgit2
  -M FFI::Platypus -M 'FFI::Platypus::**' -M FFI::CheckLib
  -a "$DISTDIR;lib/auto/share/dist/Alien-Libgit2"
  -a "share;lib/auto/share/dist/App-karr"
)

# libgit2 finds no CA store on Windows, nor on a Mac without Homebrew: carry
# Mozilla's, where karr looks for it (App::karr::Git). Mozilla::CA is needed to
# build, not to run karr. Linux uses the system's store.
if [ -n "$windows" ] || [ "$(uname -s)" = Darwin ]; then
  ca=$(perl -MMozilla::CA -e 'print Mozilla::CA::SSL_ca_file()' | tr -d '\r')
  pp_args+=(-a "$ca;lib/karr-cacert.pem")
fi

if [ -z "$windows" ]; then
  PAR_VERBATIM=1 pp -o "$OUT" "${pp_args[@]}" bin/karr
  if [ "$(uname -s)" = Darwin ]; then
    # pp appends its archive behind the Mach-O image, which leaves the
    # signature invalid; Apple Silicon kills unsigned code. Make the image
    # cover the archive, then sign it ad hoc.
    perl scripts/macos/codesign-fix.pl "$OUT"
    codesign --force --sign - "$OUT"
    codesign --verify --strict --verbose=2 "$OUT"
  fi
else
  # The DLLs that libgit2.dll and the XS modules import are Strawberry's own
  # builds in its c\bin (libcrypto-3-x64__.dll, libssh2-1__.dll, zlib1__.dll,
  # libffi-8__.dll, ...): nothing a Windows target has, and nothing pp packs
  # by itself. pp's loader carries only perl5xx.dll and the toolchain runtime
  # next to it in perl\bin (libgcc_s_seh-1, libstdc++-6, libwinpthread-1). Each
  # missing one surfaces only when its DLL is loaded: libgit2's at the first
  # git access, Compress::Raw::Lzma's never in a test run. So the list comes
  # from what pp actually packs: a quick uncompressed scan pass (-p -z 0, about
  # a minute) writes the archive, windows/dll-deps.pl walks the imports of
  # every DLL in it, and the real build packs each c\bin hit with -l.
  # Test the result with a PATH without Strawberry, MSYS2's /ucrt64/bin or
  # /mingw64/bin: those carry same-named libgcc/libstdc++ DLLs that hide a
  # missing one.
  GUI_OUT="${KARR_BIN_GUI_OUT:-./karrw.exe}"
  pp_args+=(-M Win32)
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  scan=$(cygpath -m "$work/scan.par")
  PAR_VERBATIM=1 pp -p -z 0 -o "$scan" "${pp_args[@]}" bin/karr
  # tr: Windows perl ends its lines in CRLF, and pp takes a path with the CR
  # left on it for a missing file.
  dlls=$(perl scripts/windows/dll-deps.pl --bundle "$scan" | tr -d '\r')
  lib_args=()
  while IFS= read -r dll; do
    if [ -n "$dll" ]; then lib_args+=(-l "$dll"); fi
  done <<< "$dlls"
  echo "Bundling: ${dlls//$'\n'/ }"
  PAR_VERBATIM=1 pp -o "$OUT" "${pp_args[@]}" "${lib_args[@]}" bin/karr
  PAR_VERBATIM=1 pp --gui -o "$GUI_OUT" "${pp_args[@]}" "${lib_args[@]}" bin/karr
  chmod +x "$GUI_OUT"
  echo "Built $GUI_OUT ($(du -h "$GUI_OUT" | cut -f1))"
fi

chmod +x "$OUT"
echo "Built $OUT ($(du -h "$OUT" | cut -f1))"
