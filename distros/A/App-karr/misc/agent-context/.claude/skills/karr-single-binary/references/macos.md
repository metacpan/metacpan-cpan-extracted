# macOS: the signed pp binary

The `macos` job of `.github/workflows/release-binaries.yml` builds arm64
(`macos-15`) and x86_64 (`macos-15-intel`). The how is in that job, in
`scripts/build-binary.sh` and in `scripts/macos/`; this file keeps the reasons.

## Build inputs
- **A perl of its own** (`shogo82148/actions-setup-perl`), never Homebrew's: what
  perl links, the binary links.
- **libgit2 is a share build** (`ALIEN_INSTALL_TYPE=share`).
- **OpenSSL and libssh2 static.** No Homebrew libssh2 or libgit2 on the machine
  (Alien::Libgit2 then builds its bundled libssh2 into libgit2), and
  `OPENSSL_ROOT_DIR` plus `PKG_CONFIG_PATH` pointing at a directory that holds
  only the headers, `libssl.a`, `libcrypto.a` and `.pc` files for them. Every
  Homebrew OpenSSL is unlinked and its dylibs renamed: `openssl` in the prefix
  is openssl@4, and `OPENSSL_ROOT_DIR` alone did not stop a `-lcrypto` from
  taking its dylib. Dynamic ones would load from
  `/opt/homebrew/...` by absolute path, which packing them with `pp -l` does not
  change.

## Signature
pp appends its archive behind the Mach-O image, so `codesign` rejects the file
("main executable failed strict validation", PAR-Packer issue 95), and Apple
Silicon kills unsigned code. `scripts/macos/codesign-fix.pl` stretches
`__LINKEDIT` and the string table to the end of the file, then
`codesign --force --sign -` signs ad hoc. PAR finds its archive with the
signature behind it. `unzip` does not (the signature of a binary this size is
longer than the 64 KiB it searches), hence `check-binary-libs.pl` reads the
archive with Archive::Zip.

The signature is not notarized: a downloaded file needs
`xattr -d com.apple.quarantine <file>`.

## Check
`scripts/check-binary-libs.sh <binary>` runs `check-binary-libs.pl` on macOS:
`otool -L` and the rpaths of the loader and every Mach-O file in the archive.
Allowed are `/usr/lib`, `/System/Library` and `@rpath`-style references to files
the archive carries.

## HTTPS
Not SecureTransport: Alien::Libgit2 builds with `-DUSE_HTTPS=OpenSSL` on every
system (libgit2 picks SecureTransport only when `USE_HTTPS` is unset), so the
system's trust store is not used. The static OpenSSL looks for certificates under the Homebrew prefix, which a
Mac without Homebrew lacks: the binary carries Mozilla::CA's bundle, as on
Windows (`windows.md`, `Git::_set_ca_bundle`).
