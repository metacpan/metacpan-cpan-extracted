#!/usr/bin/env bash
# Build the Windows installer around the karr.exe and karrw.exe that
# build-binary.sh made.
# Run from the checkout root in Git Bash or MSYS2 bash. Output:
# karr-<version>-windows-x64-setup.exe in $KARR_INSTALLER_DIR (default .).
#
#   KARR_BIN_OUT      the console exe to package (default ./karr.exe)
#   KARR_BIN_GUI_OUT  the hook exe to package (default ./karrw.exe)
#   ISCC          Inno Setup's command-line compiler, 6.3 or later; default:
#                 iscc on PATH, else Inno Setup 6's or 7's default folder
#
# The version is lib/App/karr.pm's $VERSION, the one the exe reports.
set -euo pipefail

exe="${KARR_BIN_OUT:-./karr.exe}"
guiexe="${KARR_BIN_GUI_OUT:-./karrw.exe}"
outdir="${KARR_INSTALLER_DIR:-.}"
for f in "$exe" "$guiexe"; do
  [ -f "$f" ] || { echo "ERROR: no $f -- run scripts/build-binary.sh first" >&2; exit 1; }
done

version=$(sed -n "s/^our \$VERSION = '\([^']*\)';.*/\1/p" lib/App/karr.pm)
[ -n "$version" ] || { echo "ERROR: no \$VERSION in lib/App/karr.pm" >&2; exit 1; }

iscc="${ISCC:-}"
if [ -z "$iscc" ]; then
  for c in "$(command -v iscc || true)" \
           "/c/Program Files (x86)/Inno Setup 6/ISCC.exe" \
           "/c/Program Files/Inno Setup 7/ISCC.exe"; do
    if [ -n "$c" ] && [ -f "$c" ]; then iscc=$c; break; fi
  done
fi
[ -n "$iscc" ] || { echo "ERROR: no ISCC found; set ISCC=/path/to/ISCC.exe" >&2; exit 1; }

# -D/-O, not /D and /O: MSYS2 and Git Bash rewrite an argument that starts
# with / into a Windows path before a native program sees it.
"$iscc" -q \
  "-DAppVersion=$version" \
  "-DKarrExe=$(cygpath -w "$(realpath "$exe")")" \
  "-DKarrwExe=$(cygpath -w "$(realpath "$guiexe")")" \
  "-O$(cygpath -w "$(realpath "$outdir")")" \
  "$(cygpath -w scripts/windows/karr.iss)"
echo "Built $outdir/karr-$version-windows-x64-setup.exe"
