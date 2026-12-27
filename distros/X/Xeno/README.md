# NAME

Xeno - Cross-ecosystem C/C++ package resolver, sandboxed builder, and FFI/XS metadata engine

# SYNOPSIS

```perl
use v5.40;
use Xeno ':dsl';

# Quick scripts and one-liners (uses the shared default instance)
my $receipt = install('zlib@^1.3');
say $receipt->cflags_string;
say $receipt->libs_string;

# Plug native libraries straight into ExtUtils::MakeMaker or Module::Build
my %mm_args = xs_args('raylib');
my %mb_args = mb_args('libsdl3');

# Or pull requirements directly from x_xeno in META.json / MYMETA.json
my %meta_mm = xs_args_from_meta();

# Grab shared library paths for Affix or even FFI::Platypus
my @shared = ffi_libs('sqlite3');

# Or spin up an isolated session with your own store, xenofiles, or cross-ABI target
my $xeno = Xeno->new( target_abi => Xeno::ABI->parse('linux-a64-gnu-libstdcxx-static'), xeno_dirs => ['./xenofiles'], no_system => true );
my $r    = $xeno->install('zlib@^1.3');
$xeno->lock( 'zlib@^1.3', file => 'xeno.lock' );
```

# DESCRIPTION

`Xeno` is the pure perl front door to your system's package managers.

It finds, builds, and tracks libraries, headers, and tools across local xenofiles, cached store slots, your host OS,
and external ecosystems (`xrepo`, `vcpkg`, `conan`, `conda`, `github`, `nuget`, `cargo`, `go`, `uv`, `npm`,
`nix`, `scoop`, `alien`, and OS managers like `apt`, `brew`, `dnf`, `pacman`, `apk`, `zypper`, `pkg`, and
`winget`). When something needs to be built, the work is done in an isolated sandbox and gives you back a
[Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt) with all the include dirs, linker flags, shared libraries, and environment tweaks already sorted out.

I've included a cli wrapper in `xeno` but there are two ways to call into `Xeno` from your own code:

- **Object-oriented** from your own code

    Make your own session with `Xeno->new(...)` when you want a separate [Xeno::Store](https://metacpan.org/pod/Xeno%3A%3AStore), a different target ABI,
    custom xenofile directories, or a mocked `cmd_runner` for tests.

    Call `Xeno->install(...)`, `Xeno->resolve(...)`, and friends directly. They automatically delegate to the
    lazy singleton returned by `Xeno->default`.

- **Exported DSL**

    Pull in `:dsl` (or individual names) to drop the `Xeno->` prefix in `Makefile.PL`, `Build.PL`, or quick
    scripts. Nothing is exported by default (except if you run a one-liner like `perl -MXeno -e '...'`, in which case
    `:dsl` is imported automatically for package `main` under `-e` or `-`).

    The `:dsl` export tag gives you:

    ```
    install  resolve  receipt
    xs_args  xs_args_from_meta
    mb_args  mb_args_from_meta
    env      activate_env
    ```

    All the other public methods work as class methods on `Xeno` or instance methods on a `Xeno` object.

## Xeno in the Terminal

Xeno ships the `xeno` command-line tool (see [Xeno::CLI](https://metacpan.org/pod/Xeno%3A%3ACLI)) with an interactive TUI:

```python
xeno install libsdl3@^3.4 --menu      # Interactive feature selection & live task monitor
xeno info curl                        # Read-only metadata, options, and install status
xeno info --depgraph --format dot curl
xeno fetch --cflags --libs fmt        # Compiler & linker flags
xeno search xrepo::ffmpeg             # Search xenofiles and external providers
xeno exec ninja -- --version          # Run inside package environment
xeno env --shell pwsh libsdl3         # Print shell environment delta
xeno lock -f xeno.lock zlib fmt       # Generate cross-target lockfile
xeno install --locked --lock xeno.lock
xeno list -v                          # List installed store slots
xeno scan                             # Verify store integrity
xeno export -o fmt.tar.gz fmt         # Portable store slot export/import
xeno import -i fmt.tar.gz
xeno gc --dry-run                     # Mark-and-sweep unreferenced store slots
xeno providers --all                  # List available package providers
xeno doctor                           # Diagnose compilers, tools, FFI, and store health
xeno new mylib --github owner/mylib   # Scaffold a new xenofile
```

Once installed, just type `xeno help` for more.

# PACKAGE SPECS & VERSIONS

Xeno manages packes using a single compact string format parsed by [Xeno::Spec](https://metacpan.org/pod/Xeno%3A%3ASpec):

```
[provider::]name[/comp1,comp2][@version][options]
```

Everything except `name` is optional, so you can be as relaxed or as strict as you like:

```
zlib
zlib@^1.3
libsdl3@^3.4[+wayland,-x11]
boost/filesystem,system@^1.85
fmt@">=10.0, <12.0"[+shared,build_type=Release]
xrepo::ffmpeg@7.0
github::BurntSushi/ripgrep@^14.0
@scope/tool@^2.0
```

- **Provider prefix** (`provider::`)

    Pins lookup to a specific ecosystem. You can force Xeno's own sources with `xeno::` or `dist::`, probe the host
    without installing anything via `pkgconfig::`, `cmake::`, `alien::`, or `system::`, install into the sandbox via
    `xrepo::`, `vcpkg::`, `conan::`, `conda::`, `github::`, `nuget::`, `cargo::`, `go::`, `uv::`, `npm::`,
    `nix::`, or `scoop::`, or opt in to a host package manager like `apt::`, `brew::`, `dnf::`, `yum::`, `pacman::`,
    `apk::`, `zypper::`, `pkg::`, or `winget::`.

- **Package name & components** (`name/comp1,comp2`)

    Plain names can contain letters, digits, underscores, dots, plus signs, colons, and hyphens. Scoped names like
    `@scope/pkg` work as-is. For providers where `owner/repo` is part of the name (`github`, `git`, `clib`, `go`, and
    `conan`), or when the prefix contains a dot, the slash stays part of the name. Everywhere else, a slash selects
    components—either comma- or plus-separated (`pkg/core,net` or `pkg/core+net`). You can also pass
    `components=core,net` inside the option brackets.

- **Version constraints** (`@version`)

    Handled by [Xeno::Version](https://metacpan.org/pod/Xeno%3A%3AVersion) and [Xeno::Version::Constraint](https://metacpan.org/pod/Xeno%3A%3AVersion%3A%3AConstraint), with SemVer ordering and distro normalization (epochs
    like `1:`, `+dfsg`/`+ds`/`+repack` suffixes, and Debian/RPM/Alpine revisions are stripped when matching system
    packages):

    ```
    1.3.1  or  =1.3.1     Exact version
    !=1.2.0               Exclude a version
    >=1.2  <2.0           Range (comma or space means AND)
    ^1.3                  Caret: >=1.3, <2.0.0  (^0.2.3 means >=0.2.3, <0.3.0)
    ~1.3.2                Tilde: >=1.3.2, <1.4.0
    1.*  or  1.2.x        Wildcards (also *, x, or latest)
    ^1.3 || ^2.0          OR branches
    #main  or  #v1.2.3    Git ref / branch / tag / commit
    ```

    Prereleases (like `2.0.0-rc1`) are skipped unless your constraint explicitly includes a prerelease version.

- **Options** (`[+flag,-flag,key=val]`)

    Comma-separated tokens inside square brackets. Prefix with `+` to turn a boolean on, `-` to turn it off, or use
    `key=val` for strings, enums, paths, and tristates (`on`, `off`, `auto`). Quote values with single or double quotes
    if they contain spaces, commas, or brackets—for example `[prefix="C:/Program Files/Foo"]`.

# HOW THE PIECES FIT TOGETHER

Here's the short tour of what happens behind the scenes when you call `install()` or `resolve()`. Each piece has its
own module if you ever want the full story:

- **Resolution & Conflicts** ([Xeno::Resolver](https://metacpan.org/pod/Xeno%3A%3AResolver))

    When you ask for a package without naming a provider, Xeno checks local and synced xenofiles first (still reusing a
    matching system package or store slot when allowed, unless `no_system` is set or you asked for `xeno::`/`dist::`).
    If there's no xenofile, it checks your store, then probes the host system, and finally tries `fallback_providers`
    (which defaults to `['xrepo']`). Build-time tools (`requires_tool`) always resolve for `host_abi`, even when you're
    cross-compiling libraries for `target_abi`, and Xeno can auto-bootstrap missing tools like `cmake`, `ninja`, `uv`,
    `micromamba`, or `xmake` if needed.

    If two packages in the dependency graph ask for the same library, their version constraints are intersected and their
    explicit options are checked. Incompatible constraints, clashing providers, conflicting feature flags, dependency
    cycles, or declared `conflicts` die with a clear message—and when multiple xenofile versions exist, the resolver
    backtracks to find a combination that actually works.

- **ABIs** ([Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI))

    Every build is tagged with an ABI key like `linux-x64-gnu-libstdcxx-shared` (or `windows-x64-msvc-msvc-shared`,
    `macosx-a64-apple-libcxx-shared`, etc.). Header-only packages use `noarch`, and binaries/tools use `os-arch-libc`.
    For XS builds, `xs_args()` and `mb_args()` default to `Xeno->perl_abi` so the native library matches the Perl
    that's actually going to load it.

- **Recipes & Repos** ([Xeno::Recipe](https://metacpan.org/pod/Xeno%3A%3ARecipe), [Xeno::Repo](https://metacpan.org/pod/Xeno%3A%3ARepo))

    Recipes are small Perl DSL files (typically `xenofile.pl`) describing sources, checksums, patches, options,
    dependencies, components, build steps, and optional `on_test` checks. [Xeno::Repo](https://metacpan.org/pod/Xeno%3A%3ARepo) finds them in your local
    `xeno_dirs` (and `$ENV{XENO_FILES}` / `./xenofiles`) first, then cached raw downloads, then shallow-cloned Git
    repositories.

- **Probing** ([Xeno::Probe](https://metacpan.org/pod/Xeno%3A%3AProbe))

    Before compiling anything from scratch, Xeno checks whether a compatible library or binary is already sitting on the
    machine by inspecting `.pc` files (`pkg-config`), `*Config.cmake` files, installed `Alien::*` modules, and standard
    header/library/PATH directories. When cross-compiling without a `sysroot`, host system probes are skipped so you don't
    accidentally link against the wrong architecture.

- **Sandboxed Builds & the Store** ([Xeno::Build](https://metacpan.org/pod/Xeno%3A%3ABuild), [Xeno::Store](https://metacpan.org/pod/Xeno%3A%3AStore))

    Every build runs in a fresh `.work/` staging directory and gets promoted atomically into a content-addressed slot
    under the store (keyed by package name, version, ABI, and a SHA-256 digest of the xenofile hash, options, and
    dependency digests). Stored receipts rewrite their install prefix to `${prefix}`, which makes slots relocatable for
    `export_package()`, `import_package()`, and binary caches. Roots installed with `install()` get pinned in `.roots/`
    so `xeno gc` keeps them and everything they depend on while sweeping orphaned builds.

- **Receipts** ([Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt))

    A receipt is the snapshot of everything needed to use a package: include dirs, lib dirs, bin dirs, defines, cflags,
    ldflags, frameworks, library names, shared/static archive paths, components, and runtime env vars. When you resolve
    multiple specs or a package with transitive dependencies, receipts are merged in dependent-first linker order and
    projected into compiler flags, `ExtUtils::MakeMaker` / `Module::Build` arguments, or shell environments.

- **Lockfiles & Metadata** ([Xeno::Lockfile](https://metacpan.org/pod/Xeno%3A%3ALockfile), [Xeno::Meta](https://metacpan.org/pod/Xeno%3A%3AMeta))

    [Xeno::Lockfile](https://metacpan.org/pod/Xeno%3A%3ALockfile) captures exact versions, digests, xenofile hashes, and dependency edges in `xeno.lock` so CI and
    teammates get reproducible installs (even across multiple target ABIs using `merge`). For CPAN distributions,
    [Xeno::Meta](https://metacpan.org/pod/Xeno%3A%3AMeta) reads the `x_xeno` section of `META.json` or `MYMETA.json`, including platform-conditional `when`
    rules.

# ENVIRONMENT VARIABLES

A few environment variables come in handy for controlling Xeno without touching your code:

- `XENO_NO_SYSTEM` - Set this to a true value to skip probing host OS packages and build/resolve everything
inside the sandbox (same as passing `no_system => true`).
- `XENO_OFFLINE` - Disables remote downloads and Git clones/pulls so Xeno sticks strictly to cached files, local
sources, and already-synced repositories.
- `XENO_ABI` - Overrides the detected host ABI (for example `linux-x64-musl-libstdcxx-shared`).
- `XENO_DATA_HOME` - Moves the store root to `$XENO_DATA_HOME/store` (otherwise Xeno follows XDG/AppData
defaults).
- `XENO_CACHE` - Changes where downloaded archives, raw xenofiles, and cloned xenofile repos are cached.
- `XENO_RECIPES` - A `:` (or `;` on Windows) separated list of local xenofile directories to check first.
- `XENO_REPO_URL`, `XENO_REPO_BRANCH`, `XENO_REPO_REV`, `XENO_RAW_URL` - Point the default xenofile repository
at your own fork, branch, pinned revision, or raw mirror.
- `XENO_BINARY_CACHE` - A comma- or semicolon-separated list of local directories or HTTP/file URLs checked for
prebuilt store bundles before compiling from source.
- `XENO_JOBS` - Number of parallel compile jobs per package build.
- `XENO_PARALLEL_PACKAGES` - How many independent dependency branches to build concurrently on POSIX systems.
- `XENO_DIST_DIR` - Default distribution directory searched when resolving `dist::` xenofiles.
- `XENO_ASCII`, `XENO_NONINTERACTIVE`, `NO_COLOR`, `FORCE_COLOR` - Tweak terminal UI output, colors, and
interactive prompts.
- `GITHUB_TOKEN` / `GH_TOKEN` - Optional token for higher GitHub API rate limits when using `github::`.

# METHODS

Most action methods let you mix specs and options freely:

- Package specs can be strings (like `'zlib@^1.3[+pic]'`), [Xeno::Spec](https://metacpan.org/pod/Xeno%3A%3ASpec) objects, or arrayrefs of specs.
- Options can be flat `key => value` pairs or hashrefs (if the same key shows up twice, the later one
wins).
- Receipt-returning methods give you one [Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt) per root spec in list context, or a single combined
receipt in scalar context.

When parsing mixed argument lists, these named keys are treated as options instead of package specs: `abi`,
`target_abi`, `host_abi`, `target`, `plat`, `arch`, `linkage`, `sysroot`, `no_system`, `dist_dirs`,
`dist_xeno_dirs`, `xeno_dirs`, `repo_dir`, `pin_roots`, `with`, `without`, `opts`, `version`, `provider`,
`components`, `msvc`, `external`, `static`, `rpath`, `os`, `locked`, `strict`, `lockfile`, `force`,
`skip_test`, and `base_env`.

## `new( %params )`

```perl
my $xeno = Xeno->new(
    store       => $store,
    target_abi  => $abi,
    host_abi    => $host_abi,
    no_system   => false,
    dist_dirs   => ['./'],
    xeno_dirs => ['./xenofiles'],
    repo_dir    => $repo_dir,
    repo        => $repo,
    probe_opts  => \%probe_opts,
    cmd_runner  => $runner
);
```

Creates a fresh, isolated `Xeno` session. Every parameter is optional—calling `Xeno->new` with no arguments
gives you sensible host defaults.

Expected parameters:

- `store` - An optional [Xeno::Store](https://metacpan.org/pod/Xeno%3A%3AStore) instance used for build slots, caching, and root pinning. If you leave it
out, Xeno creates a default store with `Xeno::Store->new`.
- `target_abi` - Optionally, a [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI) describing what you're building for. Defaults to whatever `host_abi`
is.
- `host_abi` - A [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI) describing the machine running compilers and build tools. This is optional and
defaults to `Xeno::ABI->host_abi`.
- `no_system` - A boolean flag to skip probing and reusing host OS packages. Optional; defaults to true when
`$ENV{XENO_NO_SYSTEM}` is set, and false otherwise.
- `dist_dirs` - An optional arrayref of distribution root paths searched for bundled `xenofiles/` and
`share/xenofiles/` directories.
- `xeno_dirs` - An optional arrayref of local xenofile directory paths checked ahead of remote repositories.
- `repo_dir` - A string path to a xenofile repository directory. Optional; pass an empty string (`''`) if you
want to turn off default repository lookup completely.
- `repo` - You can pass your own [Xeno::Repo](https://metacpan.org/pod/Xeno%3A%3ARepo) instance here if you want to manage it directly. Otherwise it's
optional and `repo()` builds one lazily.
- `probe_opts` - An optional hashref of extra options forwarded to [Xeno::Probe](https://metacpan.org/pod/Xeno%3A%3AProbe) when checking system packages.
Defaults to `{}`.
- `cmd_runner` - An optional coderef hook that intercepts external build and provider commands (great for unit
tests). When you supply one, resolver preflight capability checks also default to false unless you explicitly override
`preflight`.

## `store()`

```perl
my $store = $xeno->store;
```

Read-only accessor that returns the session's [Xeno::Store](https://metacpan.org/pod/Xeno%3A%3AStore) instance. Takes no parameters.

## `target_abi()`

```perl
my $abi = $xeno->target_abi;
```

Read-only accessor returning the session's target [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI). Takes no parameters.

## `host_abi()`

```perl
my $abi = $xeno->host_abi;
```

Read-only accessor returning the session's host [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI). Takes no parameters.

## `no_system()`

```perl
my $bool = $xeno->no_system;
```

Read-only accessor indicating whether host system probing is turned off for this session. Takes no parameters.

## `dist_dirs()`

```perl
my $dirs = $xeno->dist_dirs;
```

Read-only accessor returning the configured `dist_dirs` arrayref, or `undef` if none was set. Takes no parameters.

## `xeno_dirs()`

```perl
my $dirs = $xeno->xeno_dirs;
```

Read-only accessor returning the configured `xeno_dirs` arrayref, or `undef`. Takes no parameters.

## `repo_dir()`

```perl
my $dir = $xeno->repo_dir;
```

Read-only accessor returning the configured `repo_dir` string, or `undef`. Takes no parameters.

## `probe_opts()`

```perl
my $opts = $xeno->probe_opts;
```

Read-only accessor returning the hashref of options passed along to [Xeno::Probe](https://metacpan.org/pod/Xeno%3A%3AProbe). Takes no parameters.

## `cmd_runner()`

```perl
my $cb = $xeno->cmd_runner;
```

Read-only accessor returning the custom command runner coderef, or `undef`. Takes no parameters.

## `repo()`

```perl
my $repo = $xeno->repo;
```

Returns the session's [Xeno::Repo](https://metacpan.org/pod/Xeno%3A%3ARepo). If you didn't hand one to `new()`, this lazily creates and caches it (passing `local_dirs => $xeno_dirs` if `$xeno_dirs` was defined). Takes no parameters.

## `default()`

```perl
my $xeno = Xeno->default;
```

Class method returning the shared default `Xeno` singleton, lazily created via `Xeno->new`. Takes no parameters.

## `import( @args )`

```perl
use Xeno ':dsl';
use Xeno qw[install xs_args];
```

Exports functions from `@EXPORT_OK` or the `:dsl` tag. If you call `use Xeno;` with no arguments from `main` in a
`-e` one-liner or reading from stdin (`-`), it helpfully turns on `:dsl` automatically.

Expected parameters:

- `@args` - Optional list of function names or export tags (like `':dsl'`).

## `perl_abi( %overrides )`

```perl
my $abi = Xeno->perl_abi;
my $abi = Xeno->perl_abi( linkage => 'static' );
```

Returns the [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI) matching the running Perl build—handy whenever you're compiling XS extensions—by
delegating to `Xeno::ABI->perl_abi(%overrides)`.

Expected parameters:

- `%overrides` - Optional key/value overrides forwarded to `Xeno::ABI->perl_abi` (such as `os`, `arch`,
`libc`, `cxx_stdlib`, `linkage`, `compiler`, or `sysroot`).

## `providers( %opts )`

```perl
my @for_target = $xeno->providers;
my @all        = Xeno->providers( all => true );
my @win        = Xeno->providers( abi => Xeno::ABI->parse('windows-x64') );
```

Returns a list of provider metadata hashrefs from `Xeno::Provider->registry`. By default it only returns providers
that make sense for your session's `target_abi` (or the host ABI if called as a class method).

Expected parameters:

- `all` - Set this optional boolean to true if you want every registered provider, even ones for other operating
systems. Defaults to false.
- `abi` - Optionally pass a [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI) to filter by a different OS when `all` is false. Defaults to
`$self->target_abi` (or `Xeno::ABI->host_abi` for class calls).

## `install( @specs, %opts )`

```perl
my $combined       = $xeno->install( 'zlib@^1.3', 'fmt@^11.0' );
my ( $zlib, $fmt ) = $xeno->install( 'zlib@^1.3', 'fmt@^11.0' );
my $r              = $xeno->install( 'libsdl3', with => ['wayland'], without => ['x11'] );
my @from_lock      = $xeno->install( locked => true, lockfile => 'xeno.lock' );
```

Plans, builds (or reuses from your store or host system), and by default pins the requested root packages. Each
returned receipt has its non-private transitive target dependencies merged in linker order and any requested or default
components applied.

You'll get one [Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt) per root in list context, or a single combined receipt in scalar context. It dies if
you don't pass any specs and `locked` isn't true. Works as an instance method, class method, or exported `:dsl`
function.

Expected parameters:

- `@specs` - One or more package specs (strings, [Xeno::Spec](https://metacpan.org/pod/Xeno%3A%3ASpec) objects, or arrayrefs of specs). Required unless
you're running with `locked => true`.
- `abi` / `target_abi` - Optional [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI) override for planning and building.
- `host_abi` - Optional [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI) override for resolving host build tools.
- `no_system` - Optional boolean override to skip (or allow) host system probing just for this call.
- `dist_dirs` - An optional arrayref of distribution directories to search for `dist::` xenofiles.
- `dist_xeno_dirs` - An optional arrayref of distribution-scoped xenofile directories.
- `xeno_dirs` - An optional arrayref of local xenofile directories checked before repositories.
- `repo_dir` - Optional string path overriding the session's xenofile repository directory.
- `repo` - You can pass a [Xeno::Repo](https://metacpan.org/pod/Xeno%3A%3ARepo) override via an option hashref if needed (optional).
- `probe_opts` - Optional hashref of [Xeno::Probe](https://metacpan.org/pod/Xeno%3A%3AProbe) options (passed via an option hashref).
- `fallback_providers` - Optional arrayref of fallback provider IDs to try when no xenofile or system package
matches (passed via an option hashref). Defaults to `['xrepo']`.
- `preflight` - Optional boolean turning resolver host-capability checks on or off (passed via an option
hashref).
- `prune_reused_tools` - Optional boolean controlling whether build-time tools are dropped for packages already
satisfied by the store or host (passed via an option hashref).
- `cmd_runner` - Optional coderef override for intercepting external commands (passed via an option hashref).
- `with` - Optionally enable feature flag(s) on every requested spec, as a comma-separated string or arrayref.
- `without` - Same idea as `with`, but disables feature flag(s) on every requested spec (optional).
- `opts` - Optional hashref of arbitrary option overrides merged onto every requested spec.
- `version` - Optional version constraint string or [Xeno::Version::Constraint](https://metacpan.org/pod/Xeno%3A%3AVersion%3A%3AConstraint) intersected with each spec's
version requirement.
- `provider` - Optional provider name string to override on each requested spec.
- `components` - Optional component name(s) (string or arrayref) to select on each requested spec.
- `locked` - Set this optional boolean to true to execute the plan from `lockfile` instead of resolving fresh.
Defaults to false.
- `lockfile` - Optional path string to the lockfile used when `locked` is true. Defaults to `'xeno.lock'`.
- `strict` - Optional boolean forwarded to ["to\_plan" in Xeno::Lockfile](https://metacpan.org/pod/Xeno%3A%3ALockfile#to_plan) to enforce `xeno_hash` verification.
Defaults to true.
- `pin_roots` - Optional boolean controlling whether built sandbox roots get pinned in `.roots/` so garbage
collection leaves them alone. Defaults to true.
- `force` - Optional boolean to rebuild even when a matching store slot is already sitting there. Defaults to
false.
- `skip_test` - Set this optional boolean to true if you want to skip running xenofile `on_test` hooks. Defaults
to false.

## `resolve( @specs, %opts )`

```perl
my $r              = $xeno->resolve('zlib@^1.3');
my ( $zlib, $fmt ) = resolve( 'zlib', 'fmt' );
```

Exactly like `install()`, except it sets `pin_roots => false` so temporary dependencies for a build script don't
clutter your pinned roots list. Works as an instance method, class method, or exported `:dsl` function.

Expected parameters:

- `@specs` - One or more package specs (strings, [Xeno::Spec](https://metacpan.org/pod/Xeno%3A%3ASpec) objects, or arrayrefs). Required unless
`locked` is true.
- `%opts` - Any of the optional arguments accepted by `install()` (though `pin_roots` is always forced to
false).

## `receipt( @specs, %opts )`

```perl
my $r = $xeno->receipt( 'zlib@^1.3', 'fmt' );
```

Calls `resolve()` in scalar context so you always get back a single (combined, if you passed multiple specs)
[Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt). Works as an instance method, class method, or exported `:dsl` function.

Expected parameters:

- `@specs` - One or more package specs. Required unless `locked` is true.
- `%opts` - Optional arguments forwarded straight to `resolve()`.

## `ensure( @specs, %opts )`

```perl
my $r = $xeno->ensure('zlib@^1.3');
```

A friendly alias for `install()`. Returns one receipt per root in list context, or a combined receipt in scalar
context.

Expected parameters:

- `@specs` - One or more package specs. Required unless `locked` is true.
- `%opts` - Optional arguments forwarded to `install()`.

## `info( @specs, %opts )`

```perl
my $r = $xeno->info('zlib');
```

Calls `receipt()` in scalar context and hands back the resulting [Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt). Note that unlike
["info" in Xeno::Resolver](https://metacpan.org/pod/Xeno%3A%3AResolver#info) (which does a read-only metadata lookup and returns a hashref), this method actually resolves
the package.

Expected parameters:

- `@specs` - One or more package specs. Required unless `locked` is true.
- `%opts` - Optional arguments forwarded to `receipt()`.

## `test( @specs, %opts )`

```perl
my $r        = $xeno->test('zlib');
my @receipts = $xeno->test( 'zlib', 'fmt' );
```

Forces a fresh rebuild of xenofile-backed nodes in the resolved plan and runs their `on_test` hooks strictly (`strict_test => true`, `force => true`, and `prune_reused_tools => false`). Returns one [Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt) per
root in list context, or a combined receipt in scalar context.

Expected parameters:

- `@specs` - This required parameter is one or more package specs (strings, [Xeno::Spec](https://metacpan.org/pod/Xeno%3A%3ASpec) objects, or arrayrefs).
- `%opts` - Optional spec, resolver, and build options (same keys as `install()`). Note that `force` is
always true and `prune_reused_tools` is always false; `pin_roots` defaults to true.

## `cflags( @specs, %opts )`

```perl
my $flags = $xeno->cflags('zlib');
my $msvc  = $xeno->cflags( 'zlib', msvc => true, external => true );
```

Resolves your spec(s) via `receipt()` and returns the formatted compiler flag string from `$receipt->cflags_string(%opts)`.

Expected parameters:

- `@specs` - One or more required package specs.
- `%opts` - Optional arguments for `receipt()` plus ["cflags\_string" in Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt#cflags_string) formatting flags like
`msvc` and `external` (both booleans).

## `libs( @specs, %opts )`

```perl
my $flags = $xeno->libs('zlib');
my $stat  = $xeno->libs( 'zlib', static => true );
```

Resolves your spec(s) via `receipt()` and returns the formatted linker flag string from `$receipt->libs_string(%opts)`.

Expected parameters:

- `@specs` - One or more required package specs.
- `%opts` - Optional arguments for `receipt()` plus ["libs\_string" in Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt#libs_string) flags such as `msvc`,
`static`, `rpath` (booleans), and `os` (string).

## `ffi_libs( @specs, %opts )`

```perl
my @paths   = $xeno->ffi_libs('sqlite3');
my $primary = $xeno->ffi_libs('sqlite3');
```

Resolves your spec(s) via `receipt()` and gives you all discovered shared library paths in list context, or just the
primary shared library path (or `undef`) in scalar context.

Expected parameters:

- `@specs` - One or more required package specs.
- `%opts` - Optional arguments passed through to `receipt()`.

## `env_for( @specs, %opts )`

```perl
my ( $receipt, $merged_env, $delta_env ) = $xeno->env_for( 'cmake', 'ninja' );
my ( $r, $merged, $delta ) = $xeno->env_for( 'zlib', base_env => \%custom_env );
```

Resolves your specs via `resolve()` and returns a 3-element list: the combined [Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt), the full merged
environment hashref, and a delta hashref containing only the keys that were added or changed compared to `base_env`.

Expected parameters:

- `@specs` - This required parameter is one or more package specs.
- `base_env` - An optional hashref to diff and merge against instead of the current process environment. Defaults
to `\%ENV`.
- `%opts` - Optional resolver/spec options and ["build\_env" in Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt#build_env) options (like `os` and `path_sep`).

## `fetch_info( @specs, %opts )`

```perl
my $info = $xeno->fetch_info('fmt');
# { includedirs => [...], linkdirs => [...], links => [...], defines => [...] }
```

Resolves your spec(s) via `receipt()` and returns a compact hashref holding arrayrefs for `includedirs`, `linkdirs`,
`links`, and `defines`.

Expected parameters:

- `@specs` - One or more required package specs.
- `%opts` - Optional arguments passed to `receipt()`.

## `xs_args( @specs, %opts )`

```perl
use ExtUtils::MakeMaker;
use Xeno ':dsl';

WriteMakefile(
    NAME => 'My::XS',
    xs_args('zlib@^1.3'),
);
```

Resolves libraries against Perl's own ABI (via `perl_abi()`, unless you override `abi` or `target_abi`) and returns
[ExtUtils::MakeMaker](https://metacpan.org/pod/ExtUtils%3A%3AMakeMaker)-ready key/value pairs from ["xs\_args" in Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt#xs_args) (`INC`, `LIBS`, and optional
`dynamic_lib`). Works as an instance method, class method, or exported `:dsl` function.

Expected parameters:

- `@specs` - One or more required package specs.
- `abi` / `target_abi` - Optionally override which [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI) to resolve for. Defaults to
`Xeno->perl_abi`.
- `msvc` - Optional boolean controlling MSVC flag syntax. Defaults to true on non-MinGW Windows, and false
everywhere else.
- `external` - Optional boolean; when true, emits `-isystem` or `/external:I` for include directories.
- `static` - Optional boolean to prefer static archives when linking.
- `rpath` - Optional boolean controlling whether rpath flags are included.
- `os` - Optional OS name string for linker flag projection.
- `%opts` - Any other optional arguments accepted by `resolve()`.

## `xs_args_from_meta( $meta_path, %opts )`

```perl
WriteMakefile(
    NAME => 'My::XS',
    xs_args_from_meta(),
);

my %args = $xeno->xs_args_from_meta( 'path/to/META.json', static => true );
```

Reads the `x_xeno` section from `META.json` or `MYMETA.json` using [Xeno::Meta](https://metacpan.org/pod/Xeno%3A%3AMeta), resolves any `requires_tool`
entries for `host_abi`, and returns `xs_args()` for any `requires` entries targeting Perl's ABI. If there are no
matching library requirements, it returns an empty list `()`. It dies if no metadata file exists or if the file has no
`x_xeno` section.

Works as an instance method, class method, or exported `:dsl` function.

Expected parameters:

- `$meta_path` - Optionally give a path string to a `META.json` or `MYMETA.json` file. If you skip it (or pass
a hashref / even key-value list first), Xeno looks in the current directory via `Xeno::Meta->find_meta('.')`.
- `abi` / `target_abi` - Optional [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI) override for library specs. Defaults to `Xeno->perl_abi`.
- `%opts` - Optional key/value pairs (or a trailing hashref) forwarded to `resolve()` and `xs_args()`. The
metadata's base directory is automatically prepended to `dist_dirs`, and its `xeno_dir` (if set) is prepended
to `dist_xeno_dirs` and `xeno_dirs`.

## `mb_args( @specs, %opts )`

```perl
use Module::Build;
use Xeno ':dsl';

my $build = Module::Build->new(
    module_name => 'My::XS',
    mb_args('fmt@^11.0'),
);
```

Just like `xs_args()`, except it returns [Module::Build](https://metacpan.org/pod/Module%3A%3ABuild)-style arguments from ["mb\_args" in Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt#mb_args)
(`include_dirs`, `extra_compiler_flags`, and `extra_linker_flags`). Works as an instance method, class method, or
exported `:dsl` function.

Expected parameters:

- `@specs` - One or more required package specs.
- `abi` / `target_abi` - Optional [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI) override. Defaults to `Xeno->perl_abi`.
- `msvc` - Optional boolean for MSVC flag syntax; defaults to true on non-MinGW Windows and false otherwise.
- `external` - Optional boolean to emit `-isystem` / `/external:I`.
- `static` - Optional boolean preferring static linking.
- `rpath` - Optional boolean controlling rpath flags.
- `os` - Optional OS name string for linker projection.
- `%opts` - Any other optional arguments accepted by `resolve()`.

## `mb_args_from_meta( $meta_path, %opts )`

```perl
my $build = Module::Build->new(
    module_name => 'My::XS',
    mb_args_from_meta(),
);
```

The [Module::Build](https://metacpan.org/pod/Module%3A%3ABuild) counterpart to `xs_args_from_meta()`. Reads `x_xeno` from `META.json` or `MYMETA.json`,
resolves `requires_tool` for `host_abi`, and returns `mb_args()` for `requires` targeting Perl's ABI (or `()` if
there are no library specs). Works as an instance method, class method, or exported `:dsl` function.

Expected parameters:

- `$meta_path` - Optional path string to a `META.json` or `MYMETA.json` file. Defaults to searching `'.'`.
- `abi` / `target_abi` - Optional [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI) override for library specs. Defaults to `Xeno->perl_abi`.
- `%opts` - Optional key/value pairs (or a trailing hashref) forwarded to `resolve()` and `mb_args()`.

## `env( @specs, %opts )`

```perl
my $merged_env = $xeno->env( 'cmake', 'ninja' );
```

Resolves your spec(s) via `receipt()` and returns a fresh hashref built by layering the package runtime variables and
paths onto `\%ENV`, leaving the real `%ENV` untouched. Works as an instance method, class method, or exported `:dsl`
function.

Expected parameters:

- `@specs` - One or more required package specs.
- `%opts` - Optional arguments forwarded to `receipt()`.

## `activate_env( $target, %opts )`

```perl
my $merged = $xeno->activate_env('ninja');
my $merged = activate_env($receipt);
```

Like `env()`, except it updates `%ENV` in place for the running process (and calls `Cygwin::sync_winenv()` on Cygwin
when available). Returns the merged environment hashref. Works as an instance method, class method, or exported `:dsl`
function.

Expected parameters:

- `$target` - Required. Either an already-resolved [Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt) or a single package spec string /
[Xeno::Spec](https://metacpan.org/pod/Xeno%3A%3ASpec).
- `%opts` - Optional key/value pairs passed to `receipt()` (when `$target` isn't already a receipt) and to
["build\_env" in Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt#build_env) (for example `os` or `path_sep`).

## `lock( @specs, %opts )`

```perl
my $lock   = $xeno->lock( 'zlib@^1.3', 'fmt@^11.0', file => 'xeno.lock' );
my $merged = $xeno->lock( 'zlib@^1.3', abi => $arm_abi, file => 'xeno.lock', merge => true );
my $in_mem = $xeno->lock( 'zlib', no_write => true );
```

Plans your specs without building them, turns the plan into a [Xeno::Lockfile](https://metacpan.org/pod/Xeno%3A%3ALockfile), optionally merges it into an existing
lockfile, and writes it to disk unless you ask it not to. Returns the [Xeno::Lockfile](https://metacpan.org/pod/Xeno%3A%3ALockfile) object.

Expected parameters:

- `@specs` - This required parameter is one or more package specs.
- `file` / `lockfile` - Optional path string for the lockfile. Defaults to `'xeno.lock'`.
- `merge` - Optionally set this boolean to true to merge into an existing lockfile at `file` (overwriting
matching entries). Great for building multi-platform lockfiles. Defaults to false.
- `no_write` - Optional boolean; if true, hands back the [Xeno::Lockfile](https://metacpan.org/pod/Xeno%3A%3ALockfile) without writing anything to disk.
Defaults to false.
- `%opts` - Any other optional resolver options (like `abi`, `target_abi`, `host_abi`, `no_system`, or
`xeno_dirs`).

## `install_locked( $file, %opts )`

```perl
my @receipts = $xeno->install_locked('xeno.lock');
my $combined = $xeno->install_locked( 'xeno.lock', strict => false );
```

Shortcut for `$self->install(%opts, locked => true, lockfile => $file)`.

Expected parameters:

- `$file` - Optionally pass the lockfile path string here. Defaults to `$opts{lockfile}` or `'xeno.lock'`.
- `%opts` - Optional arguments forwarded straight to `install()` (such as `strict`, `force`, `skip_test`,
`pin_roots`, or `abi`).

## `list( $name, %opts )`

```perl
my @all   = $xeno->list;
my @zlibs = $xeno->list('zlib');
my @exact = $xeno->list( name => 'zlib', version => '1.3.1', abi_key => $ak );
```

Returns a list of [Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt) objects currently sitting in the session's store, optionally narrowed down by name,
version, or ABI key.

Expected parameters:

- `$name` - Optionally pass a package name string positionally (works when there's an odd number of arguments
and the first one isn't a reference).
- `name` - Optional package name string filter (wins if you also passed a positional `$name`).
- `version` - Optional exact version string filter.
- `abi_key` - Optional exact ABI key string filter.

## `export_package( $target, $dest, %opts )`

```perl
my $path = $xeno->export_package( 'fmt', 'fmt-11.0.2.tar.gz' );
my $dir  = $xeno->export_package( $receipt, './bundle-dir' );
my $tgz  = $xeno->export_package( 'deadbeef', './out.tar.gz' );
```

Exports an installed store slot into a relocatable archive (`.tar.gz` / `.tgz`) or directory using
["export\_slot" in Xeno::Store](https://metacpan.org/pod/Xeno%3A%3AStore#export_slot). Dies if either `$target` or `$dest` isn't provided.

Expected parameters:

- `$target` - Required. Can be a [Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt), a full SHA-256 digest, a unique 6+ hex-character digest
prefix, or a package spec string (resolved via `receipt()` if it doesn't match a stored digest directly).
- `$dest` - Required destination path string—either an archive path ending in `.tar.gz`/`.tgz` or a directory.
- `%opts` - Optional arguments forwarded to `receipt()` when `$target` has to be resolved as a spec.

## `import_package( $src, %opts )`

```perl
my $receipt = $xeno->import_package('fmt-11.0.2.tar.gz');
my $receipt = $xeno->import_package( './bundle-dir', force => true, pin => false );
```

Imports a previously exported store bundle (`.tar.gz`, `.tgz`, `.zip`, `.tar`, or directory) into the session's
store via ["import\_slot" in Xeno::Store](https://metacpan.org/pod/Xeno%3A%3AStore#import_slot) and returns the resulting [Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt).

Expected parameters:

- `$src` - Required path string pointing to the bundle archive or directory to import.
- `%opts` - Optional arguments forwarded to ["import\_slot" in Xeno::Store](https://metacpan.org/pod/Xeno%3A%3AStore#import_slot) (such as `pin`, `force`, and
`expected_digest`).

## `update( %opts )`

```perl
my @synced_dirs = $xeno->update;
```

Syncs configured remote xenofile repositories by delegating to `$self->repo->update(%opts)`.

Expected parameters:

- `%opts` - Optional arguments forwarded straight to ["update" in Xeno::Repo](https://metacpan.org/pod/Xeno%3A%3ARepo#update).

## `search( $pattern, %opts )`

```perl
my @names = $xeno->search('sdl*');
my @all   = $xeno->search;
```

Searches xenofiles in the session's [Xeno::Repo](https://metacpan.org/pod/Xeno%3A%3ARepo) and returns matching package names.

Expected parameters:

- `$pattern` - Optional substring, glob wildcard (`*`/`?`), or `Regexp`. If you leave it off (or pass
`undef`), it defaults to `''` and lists everything.
- `%opts` - Optional arguments forwarded to ["search" in Xeno::Repo](https://metacpan.org/pod/Xeno%3A%3ARepo#search).

## `clone_with( %overrides )`

```perl
my $cross = $xeno->clone_with(
    target_abi => Xeno::ABI->parse('linux-a64-gnu'),
    no_system  => true,
);
```

Returns a new `Xeno` session that copies everything from the current one except the keys you supply in `%overrides`.
Handier than re-specifying the same store, repo, and xenofile dirs over and over.

Expected parameters:

- `%overrides` - Optional subset of constructor parameters: `store`, `target_abi`, `host_abi`, `no_system`,
`dist_dirs`, `xeno_dirs`, `repo_dir`, `repo`, `probe_opts`, and `cmd_runner`.

# WHERE TO GO NEXT

- Want practical examples and copy-paste workflows? Head to [Xeno::Cookbook](https://metacpan.org/pod/Xeno%3A%3ACookbook).
- Writing or customizing xenofiles? Check out [Xeno::Recipe](https://metacpan.org/pod/Xeno%3A%3ARecipe) and [Xeno::Recipe::Context](https://metacpan.org/pod/Xeno%3A%3ARecipe%3A%3AContext).
- Wiring `Xeno` into CPAN builds? See [Dist::Build::Xeno](https://metacpan.org/pod/Dist%3A%3ABuild%3A%3AXeno), [Xeno::Meta](https://metacpan.org/pod/Xeno%3A%3AMeta), and [Xeno::Alien](https://metacpan.org/pod/Xeno%3A%3AAlien).
- Curious about flags, link order, or env merging? See [Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt).
- Digging into store layout, GC, or binary caches? See [Xeno::Store](https://metacpan.org/pod/Xeno%3A%3AStore).
- Using the CLI directly? Run `xeno help` or read [Xeno::CLI](https://metacpan.org/pod/Xeno%3A%3ACLI).

# SEE ALSO

- [Xeno::Recipe](https://metacpan.org/pod/Xeno%3A%3ARecipe), [Xeno::Provider](https://metacpan.org/pod/Xeno%3A%3AProvider), [Xeno::Alien](https://metacpan.org/pod/Xeno%3A%3AAlien), [Xeno::Resolver](https://metacpan.org/pod/Xeno%3A%3AResolver), [Xeno::Build](https://metacpan.org/pod/Xeno%3A%3ABuild), [Xeno::Store](https://metacpan.org/pod/Xeno%3A%3AStore),
[Xeno::Repo](https://metacpan.org/pod/Xeno%3A%3ARepo), [Xeno::Patch](https://metacpan.org/pod/Xeno%3A%3APatch), [Xeno::Lockfile](https://metacpan.org/pod/Xeno%3A%3ALockfile), [Xeno::Meta](https://metacpan.org/pod/Xeno%3A%3AMeta), [Xeno::Receipt](https://metacpan.org/pod/Xeno%3A%3AReceipt), [Xeno::ABI](https://metacpan.org/pod/Xeno%3A%3AABI), [Xeno::CLI](https://metacpan.org/pod/Xeno%3A%3ACLI),
[Xeno::UX](https://metacpan.org/pod/Xeno%3A%3AUX), [Dist::Build::Xeno](https://metacpan.org/pod/Dist%3A%3ABuild%3A%3AXeno), [Xeno::Cookbook](https://metacpan.org/pod/Xeno%3A%3ACookbook)
- [Alien::Base](https://metacpan.org/pod/Alien%3A%3ABase), [alienfile](https://metacpan.org/pod/alienfile)
- [https://xrepo.xmake.io/](https://xrepo.xmake.io/), [https://packages.xmake.io/](https://packages.xmake.io/)

# AUTHOR

Sanko Robinson - [https://github.com/sanko](https://github.com/sanko)

# COPYRIGHT

Copyright (C) 2026 by Sanko Robinson.

This library is free software; you can redistribute it and/or modify it under the terms of the Artistic License 2.0.
