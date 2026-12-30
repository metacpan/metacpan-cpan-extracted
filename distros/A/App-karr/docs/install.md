# Installing karr

karr needs git 2.4 or newer on the `PATH` in every variant: the board runs
through libgit2, the `git` command does remote transport. Linked work trees
(`git worktree`) need git 2.5.

- [From CPAN](#from-cpan)
- [Binaries](#binaries): [download and verify](#download-and-verify),
  [Linux](#linux-binary), [macOS](#macos-binary), [Windows](#windows-binary)
- [Windows from source](#windows-from-source)
- [Docker](docker.md)
- [Building a binary](#building-a-binary)

## From CPAN

```bash
cpanm App::karr
```

Perl 5.20 or newer.

## Binaries

Each [GitHub release](https://github.com/Getty/karr/releases) carries programs
that bundle their own Perl and libgit2. They start a little slower than the CPAN
install; they are for distribution convenience, not speed.

The first start unpacks the program into a per-user cache in the temporary
directory and is slow: a few seconds, on Windows 40 to 110 seconds with a virus
scanner looking at every file. Later starts are fast.

### Download and verify

`karr-<version>-checksums.txt` holds the SHA256 of every asset. Download it
beside your files and run:

On Linux:

```bash
sha256sum -c --ignore-missing karr-<version>-checksums.txt
```

On macOS:

```bash
shasum -a 256 -c --ignore-missing karr-<version>-checksums.txt
```

The flag skips the assets you did not download. The raw programs keep the
versioned name: rename them to `karr` (`karrw`), or take the archive, which
holds them under that name.

### Linux binary

`karr-<version>-linux-x86_64` and `karr-<version>-linux-aarch64`, each as a raw
executable and a `.tar.gz`. `chmod +x` it and put it on your `PATH`. They are
built against glibc 2.36 (Debian bookworm).

The target needs the system libraries `libssl`, `libcrypto`, `libssh2`, `libz`
and `libzstd`, present on any normal Linux.

### macOS binary

`karr-<version>-macos-arm64` (Apple Silicon) and `karr-<version>-macos-x86_64`,
each as a raw executable and a `.tar.gz`. Nothing from Homebrew is needed.

The signature is ad hoc, not notarized, so Gatekeeper blocks a file that a
browser downloaded until you remove the quarantine mark:

```bash
chmod +x karr
xattr -d com.apple.quarantine karr
```

Then move it to a directory on your `PATH`, for example `/usr/local/bin/karr`.

For HTTPS see [CA certificates](#ca-certificates).

### Windows binary

Two programs with the same karr, like `perl` and `wperl`:

- `karr.exe` is a console program, for PowerShell, cmd and Git Bash.
- `karrw.exe` has no console, for agent hooks: no console window pops up, also
  not when karr calls `git`. Do not use it at a shell prompt, since PowerShell
  and cmd do not wait for it.

`karr-<version>-windows-x64-setup.exe` installs both, puts them on the `PATH`
(open a new terminal afterwards) and warms the cache of the installing user. It
installs for all users, or with `/CURRENTUSER` for yourself. Running it over an
existing installation updates it and ends a karr that is still running.

`karr-<version>-windows-x64.zip` holds the two programs for unpacking by hand;
`karr-<version>-windows-x64.exe` and `karrw-<version>-windows-x64.exe` are the
same files alone. They are not code-signed, so SmartScreen may ask.

A hook starts the program by name, for example in Claude Code's settings:

```json
{ "type": "command", "command": "karrw board --compact" }
```

[Git for Windows](https://gitforwindows.org/) must be installed. Uninstalling
leaves the unpack cache, `%TEMP%\par-<user>`, which you may delete.

### CA certificates

The Windows and macOS programs carry Mozilla's CA certificates for HTTPS. To use
your own, for example behind a proxy with a private CA, set `SSL_CERT_FILE` or
`SSL_CERT_DIR`. If git names a store (`GIT_SSL_CAINFO`, `GIT_SSL_CAPATH`,
`http.sslCAInfo`, `http.sslCAPath`), karr leaves HTTPS to the `git` command,
which uses it. ssh remotes are not affected.

## Windows from source

karr runs under [Strawberry Perl](https://strawberryperl.com/) with Git for
Windows. The Perl inside Git for Windows is not an install target (no compiler,
no CPAN toolchain). From PowerShell:

```powershell
cpanm App::karr
```

`karr` then answers from PowerShell, cmd and Git Bash. In Git Bash `env perl` is
the Perl of Git for Windows; the `karr` script notices that it cannot load its
modules there and hands the run over to the Perl it was installed for.

Older Strawberry Perls have two limits; [`karr.exe`](#windows-binary) needs no
Perl and has neither:

- 5.30 to 5.34 on a CPU without BMI1 (before Intel Haswell): `karr sync`, and
  anything else that talks to a remote through libgit2, ends without a message
  (status `0xC000001D`, illegal instruction).
- 5.34: `cpanm App::karr` fails, because `multidimensional` and
  `bareword::filehandles`, required through `MooX::Options` and `strictures`,
  do not link.

What differs on Windows:

- `karr-foundation` does not run agents: a drain needs `fork`, process groups
  and `/bin/sh`. `ask`, `answer`, `chain`, `plan` and `--status` work.
- Over HTTPS, libgit2 as built by Alien::Libgit2 finds no CA store; set
  `SSL_CERT_FILE` to a CA bundle (for example
  `C:\Strawberry\perl\vendor\lib\Mozilla\CA\cacert.pem`) before starting karr.
  ssh remotes are not affected.
- karr writes LF line endings, to its file view and to stdout, like git does.

## Building a binary

From a checkout, with PAR::Packer and a share build of Alien::Libgit2
(`ALIEN_INSTALL_TYPE=share`):

```bash
./scripts/build-binary.sh             # ./karr, on Windows karr.exe and karrw.exe
./scripts/verify-binary.sh ./karr
./scripts/check-binary-libs.sh ./karr # Linux and macOS
```

On Windows run them in Git Bash with Strawberry Perl first on `PATH`;
`scripts/windows/dll-deps.pl --check` checks the DLLs and
`scripts/windows/build-installer.sh` builds the installer (Inno Setup 6.3 or
newer). On macOS the build signs the binary ad hoc. The
[release workflow](../.github/workflows/release-binaries.yml) holds the exact
steps for every platform.
