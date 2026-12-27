use v5.40;
use experimental qw[class builtin];
#
class Xeno::CLI v0.0.3 {
    use Encode;
    use Getopt::Long   qw[GetOptionsFromArray :config no_auto_abbrev no_ignore_case pass_through];
    use File::Basename qw[basename];
    use File::Spec;
    use Config qw[%Config];
    use Xeno;
    use Xeno::ABI;
    use Xeno::Fetch;
    use Xeno::Lockfile;
    use Xeno::Meta;
    use Xeno::Recipe;
    use Xeno::Repo;
    use Xeno::Spec;
    use Xeno::Store;
    use Xeno::Util qw[values_equal];
    use Xeno::UX;
    #
    field $stdout : param : reader = \*STDOUT;
    field $stderr : param : reader = \*STDERR;
    field $xeno   : param : reader //= Xeno->default;
    field $ux     : param : reader //= Xeno::UX->new( out => $stdout, err => $stderr );
    field $shell_runner : param = undef;
    #
    method _out (@msg) {
        my $s = join( '', @msg ) . "\n";
        $s = Encode::encode( 'UTF-8', $s ) if utf8::is_utf8($s) && !grep {/utf-?8/i} eval { PerlIO::get_layers($stdout) };
        print {$stdout} $s;
    }

    method _err (@msg) {
        my $s = join( '', @msg ) . "\n";
        $s = Encode::encode( 'UTF-8', $s ) if utf8::is_utf8($s) && !grep {/utf-?8/i} eval { PerlIO::get_layers($stderr) };
        print {$stderr} $s;
    }
    my sub make_parser () {
        return Getopt::Long::Parser->new( config => [qw[no_auto_abbrev no_ignore_case pass_through]] );
    }
    my sub json_encode ($data) {
        return Xeno::Util::encode_json( $data, pretty => true, utf8 => true );
    }
    my sub default_shell_type () {
        if ( defined $ENV{SHELL} && $ENV{SHELL} ne '' ) {
            return 'fish' if $ENV{SHELL} =~ /fish(?:\.exe)?\z/i;
            return 'sh';
        }
        return Xeno::Util::is_windows_os($^O) ? 'pwsh' : 'sh';
    }
    my sub format_env_line ( $shell, $key, $val ) {
        my $v = $val // '';
        if ( $shell eq 'sh' || $shell eq 'bash' || $shell eq 'zsh' ) {
            ( my $esc = $v ) =~ s/'/'\\''/g;
            return "export $key='$esc';";
        }
        if ( $shell eq 'fish' ) {
            ( my $esc = $v ) =~ s/([\\'])/\\$1/g;
            return "set -gx $key '$esc';";
        }
        if ( $shell eq 'pwsh' || $shell eq 'powershell' ) {
            ( my $esc = $v ) =~ s/'/''/g;
            return "\$env:$key = '$esc'";
        }
        return qq{set "$key=$v"} if $shell eq 'cmd';
        die "Unsupported shell '$shell'\n";
    }
    my sub parse_spec_opts ($args_ref) {
        my (
            $target, $plat,   $arch,    $sysroot, $ver, $mode, $kind,    $force, $skip_test,
            $json,   $cflags, $ldflags, $libs,    $ffi, $bin,  $verbose, $yes,   $help
        );
        my ( @with, @without, @raw_opts, @configs );
        my $parser = make_parser();
        my $ok     = $parser->getoptionsfromarray(
            $args_ref,
            'target|t=s'   => \$target,
            'plat|p=s'     => \$plat,
            'arch|a=s'     => \$arch,
            'mode|m=s'     => \$mode,
            'kind|k=s'     => \$kind,
            'configs|f=s@' => \@configs,
            'sysroot=s'    => \$sysroot,
            'version|v=s'  => \$ver,
            'with=s@'      => \@with,
            'without=s@'   => \@without,
            'opt|o=s@'     => \@raw_opts,
            'force'        => \$force,
            'skip-test'    => \$skip_test,
            'json'         => \$json,
            'cflags'       => \$cflags,
            'ldflags'      => \$ldflags,
            'libs'         => \$libs,
            'ffi'          => \$ffi,
            'bin'          => \$bin,
            'verbose'      => \$verbose,
            'y|yes'        => \$yes,
            'help|h'       => \$help
        );
        die "Invalid command-line options\n" unless $ok;
        my $linkage;
        if ( defined $kind ) {
            my $lk = lc($kind);
            if ( $lk eq 'shared' ) {
                push @with, 'shared';
                $linkage = 'shared';
            }
            elsif ( $lk eq 'static' ) {
                push @without, 'shared';
                $linkage = 'static';
            }
        }
        for my $cfg_str (@configs) {
            push @raw_opts, split( /,/, $cfg_str );
        }
        my %kv_opts;
        $kv_opts{build_type} = ucfirst( lc($mode) ) if defined $mode;
        for my $tok (@raw_opts) {
            if ( $tok =~ /\A\+(.+)\z/ ) {
                push @with, $1;
                $linkage = 'shared' if $1 eq 'shared';
            }
            elsif ( $tok =~ /\A-(.+)\z/ ) {
                push @without, $1;
                $linkage = 'static' if $1 eq 'shared';
            }
            elsif ( $tok =~ /\A([^=]+)=(.*)\z/s ) {
                my ( $k, $v ) = ( trim($1), $2 );
                $kv_opts{$k} = $v;
                if ( $k eq 'shared' ) {
                    $linkage = ( $v =~ /\A(?:0|false|no|off)\z/i ) ? 'static' : 'shared';
                }
            }
            else {
                die "Invalid option value '$tok' (expected +feat, -feat, or key=val)\n";
            }
        }
        my %spec_opts;
        $spec_opts{target}    = $target   if defined $target;
        $spec_opts{plat}      = $plat     if defined $plat;
        $spec_opts{arch}      = $arch     if defined $arch;
        $spec_opts{linkage}   = $linkage  if defined $linkage;
        $spec_opts{sysroot}   = $sysroot  if defined $sysroot;
        $spec_opts{version}   = $ver      if defined $ver;
        $spec_opts{with}      = \@with    if @with;
        $spec_opts{without}   = \@without if @without;
        $spec_opts{opts}      = \%kv_opts if %kv_opts;
        $spec_opts{force}     = true      if $force;
        $spec_opts{skip_test} = true      if $skip_test;
        return (
            spec_opts => \%spec_opts,
            flags     => {
                json      => $json      // false,
                cflags    => $cflags    // false,
                ldflags   => $ldflags   // false,
                libs      => $libs      // false,
                ffi       => $ffi       // false,
                bin       => $bin       // false,
                verbose   => $verbose   // false,
                force     => $force     // false,
                skip_test => $skip_test // false,
                yes       => $yes       // false,
                help      => $help      // false
            }
        );
    }
    my sub apply_spec_overrides ( $raw_specs, $spec_opts ) {
        my %ov = map { exists $spec_opts->{$_} ? ( $_ => $spec_opts->{$_} ) : () } qw[with without opts version provider components];
        return map {
            my $sp = $_ isa Xeno::Spec ? $_ : Xeno::Spec->parse($_);
            %ov ? $sp->with_overrides(%ov) : $sp;
        } @$raw_specs;
    }

    method _session_for ( $base_session, $spec_opts ) {
        my $has_ov
            = defined( $spec_opts->{target} ) ||
            defined( $spec_opts->{plat} )     ||
            defined( $spec_opts->{arch} )     ||
            defined( $spec_opts->{linkage} )  ||
            defined( $spec_opts->{sysroot} );
        return $base_session unless $has_ov;
        my $target_abi = $base_session->target_abi;
        if ( defined $spec_opts->{target} ) {
            $target_abi = Xeno::ABI->parse( $spec_opts->{target} );
        }
        if ( defined $spec_opts->{plat} || defined $spec_opts->{arch} || defined $spec_opts->{linkage} || defined $spec_opts->{sysroot} ) {
            $target_abi = Xeno::ABI->from_target(
                base    => $target_abi,
                plat    => $spec_opts->{plat},
                arch    => $spec_opts->{arch},
                linkage => $spec_opts->{linkage},
                sysroot => $spec_opts->{sysroot}
            );
        }
        return $base_session->clone_with( target_abi => $target_abi );
    }

    method _print_receipt_flags ( $receipt, $flags ) {
        my @parts;
        push @parts, $receipt->cflags_string if $flags->{cflags};
        push @parts, $receipt->ldflags_string( os => ( defined( $receipt->abi_key ) && $receipt->abi_key =~ /windows/ ) ? 'windows' : undef )
            if $flags->{ldflags};
        push @parts, $receipt->libs_string if $flags->{libs};
        if (@parts) {
            $self->_out( join( ' ', grep { defined && $_ ne '' } @parts ) );
            return true;
        }
        if ( $flags->{ffi} ) {
            $self->_out($_) for $receipt->ffi_libs;
            return true;
        }
        if ( $flags->{bin} ) {
            $self->_out($_) for $receipt->bin_dirs;
            return true;
        }
        return false;
    }

    method run (@argv) {
        my ( $target_abi_str, $plat_str, $arch_str, $linkage_str, $no_system, $color );
        GetOptionsFromArray(
            \@argv,
            'abi=s'      => \$target_abi_str,
            'plat=s'     => \$plat_str,
            'arch=s'     => \$arch_str,
            'linkage=s'  => \$linkage_str,
            'no-system!' => \$no_system,
            'color!'     => \$color
            ) or
            return 2;
        my $cmd = trim( shift @argv // 'help' );
        my $lc  = lc $cmd;
        if ( $lc eq 'help' || $lc eq '--help' || $lc eq '-h' ) {
            return $self->cmd_help(@argv);
        }
        if ( $lc eq 'version' || $lc eq '--version' || $cmd eq '-V' ) {
            $self->cmd_version();
            return 0;
        }
        $cmd              = $lc;
        $ENV{NO_COLOR}    = 1 if defined $color && !$color;
        $ENV{FORCE_COLOR} = 1 if defined $color && $color;
        my $target_abi = $xeno->target_abi;
        if ( defined $target_abi_str ) {
            $target_abi = Xeno::ABI->parse($target_abi_str);
        }
        if ( defined $plat_str || defined $arch_str || defined $linkage_str ) {
            $target_abi = Xeno::ABI->from_target( base => $target_abi, plat => $plat_str, arch => $arch_str, linkage => $linkage_str );
        }
        my $session
            = ( defined $target_abi_str || defined $plat_str || defined $arch_str || defined $linkage_str || defined $no_system ) ?
            $xeno->clone_with( target_abi => $target_abi, ( defined($no_system) ? ( no_system => $no_system ) : () ) ) :
            $xeno;
        my %dispatch = (
            doctor        => sub { $self->cmd_doctor( $session, @argv ) },
            new           => sub { $self->cmd_new( $session, @argv ) },
            install       => sub { $self->cmd_install( $session, @argv ) },
            info          => sub { $self->cmd_info( $session, @argv ) },
            fetch         => sub { $self->cmd_fetch( $session, @argv ) },
            exec          => sub { $self->cmd_exec( $session, @argv ) },
            run           => sub { $self->cmd_exec( $session, @argv ) },
            env           => sub { $self->cmd_env( $session, @argv ) },
            shell         => sub { $self->cmd_shell( $session, @argv ) },
            lock          => sub { $self->cmd_lock( $session, @argv ) },
            remove        => sub { $self->cmd_remove( $session, @argv ) },
            rm            => sub { $self->cmd_remove( $session, @argv ) },
            gc            => sub { $self->cmd_gc( $session, @argv ) },
            providers     => sub { $self->cmd_providers( $session, @argv ) },
            update        => sub { $self->cmd_update( $session, @argv ) },
            upgrade       => sub { $self->cmd_upgrade( $session, @argv ) },
            search        => sub { $self->cmd_search( $session, @argv ) },
            scan          => sub { $self->cmd_scan( $session, @argv ) },
            list          => sub { $self->cmd_list( $session, @argv ) },
            download      => sub { $self->cmd_download( $session, @argv ) },
            export        => sub { $self->cmd_export( $session, @argv ) },
            import        => sub { $self->cmd_import( $session, @argv ) },
            clean         => sub { $self->cmd_clean( $session, @argv ) },
            cache         => sub { $self->cmd_cache( $session, @argv ) },
            test          => sub { $self->cmd_test( $session, @argv ) },
            repo          => sub { $self->cmd_repo( $session, @argv ) },
            'add-repo'    => sub { $self->cmd_add_repo( $session, @argv ) },
            'list-repo'   => sub { $self->cmd_list_repo( $session, @argv ) },
            'rm-repo'     => sub { $self->cmd_rm_repo( $session, @argv ) },
            'update-repo' => sub { $self->cmd_update_repo( $session, @argv ) },
            help          => sub { $self->cmd_help(@argv) },
            version       => sub { $self->cmd_version(); 0 }
        );
        if ( exists $dispatch{$cmd} ) {
            for my $a (@argv) {
                last                         if $a eq '--';
                return $self->cmd_help($cmd) if $a eq '--help' || $a eq '-h';
            }
        }
        my $handler = $dispatch{$cmd} // sub {
            $self->_err("Unknown command '$cmd'. Run 'xeno --help' for usage.");
            return 2;
        };
        return eval { $handler->() } // do {
            my $err = $@ || "Command '$cmd' failed\n";
            chomp $err;
            $self->_err("Error: $err");
            return 1;
        };
    }

    method cmd_help (@args) {
        my $ver     = Xeno->VERSION // 'v0.0.1';
        my $banner  = "Xeno $ver - Cross-ecosystem C/C++ package resolver, sandboxed builder, and FFI/XS metadata engine.\n";
        my $topic   = lc( trim( shift @args // '' ) );
        my %ALIASES = (
            rm            => 'remove',
            run           => 'exec',
            'add-repo'    => 'repo',
            'list-repo'   => 'repo',
            'rm-repo'     => 'repo',
            'update-repo' => 'repo',
            update        => 'repo'
        );
        $topic = $ALIASES{$topic} // $topic if $topic ne '';
        my $COMMON_GLOBAL = <<~'END_GLOBAL';
            Common options:
                --abi=ABI               Override full target ABI key (e.g. linux-a64-gnu).
                -p, --plat=PLAT         Target platform (linux, windows, macosx, mingw, android, freebsd).
                -a, --arch=ARCH         Target architecture (x64, arm64, x86, riscv64).
                --linkage=TYPE          Target linkage (shared, static).
                --no-system             Never probe or reuse host OS packages.
                --color / --no-color    Force enable or disable colored output.
                -V, --version           Print the version number and exit.
                -h, --help              Print this help message and exit.
            END_GLOBAL
        my $SPEC_OPTS = <<~'END_SPEC';
            Spec & target options:
                -t, --target=TRIPLE     Set target triple (e.g. linux-a64, windows-x64).
                -m, --mode=MODE         Set build mode (release, debug).
                -k, --kind=KIND         Set linkage (static, shared).
                -f, --configs=CFGS      Set extra package configs (e.g. -f "shared=true").
                -v, --version=EXPR      Set version constraint expression (e.g. "^1.3", ">=3.0").
                -o, --opt=TOKEN         Set option token (+feat, -feat, key=val).
                --with=FEAT             Enable boolean feature option(s).
                --without=FEAT          Disable boolean feature option(s).
                --sysroot=DIR           Scope system probes and cross builds to sysroot.
            END_SPEC
        my %TOPICS = (
            install => {
                usage   => 'xeno install [options] [specs...]',
                summary => 'Resolve and install packages (or read x_xeno from META.json when no specs are given).',
                spec    => 1,
                body    => <<~'END'
                    Command options (install):
                        --locked                Install strictly from lockfile (xeno.lock).
                        --lock, --lockfile=FILE Path to lockfile (default: xeno.lock).
                        --strict / --no-strict  Verify xeno_hash matches lockfile (default: --strict).
                        --menu / --no-menu      Interactive feature toggle menu when TTY is attached.
                        --dry-run               Print resolution plan without building or installing.
                        -j, --parallel=N        Build independent dependency branches concurrently (POSIX).
                        --binary-cache=DIR|URL  Check local dir or HTTP/file binary cache before building.
                        --force                 Force reinstall/rebuild even when cached in store.
                        --skip-test             Skip running xenofile on_test verification hooks.
                        --cflags/--ldflags/--libs/--ffi/--bin
                                                Print projected flags or paths for installed roots.
                        --json                  Output receipt(s) as JSON.

                    Examples:
                        xeno install libsdl3@^3.4[+wayland,-x11]
                        xeno install xrepo::fmt nuget::zlib
                        xeno install --dry-run -t linux-a64 zlib
                        xeno install -j4 --binary-cache ./cache zlib fmt
                        xeno install --locked --lock xeno.lock
                    END
            },
            info => {
                usage   => 'xeno info [options] <spec>...',
                summary => 'Read-only inspection of package metadata, options, dependency graph, or installed flags.',
                spec    => 1,
                body    => <<~'END'
                    Command options (info):
                        --depgraph              Print dependency graph instead of metadata.
                        --deps                  Include transitive dependencies in output.
                        --format=FMT            Depgraph output format: plain, dot, or json.
                        --prefix                Print store prefix path of an installed package.
                        --cflags/--ldflags/--libs/--ffi/--bin
                                                Print flags/paths of an already-installed package.
                        --json                  Output metadata as JSON.

                    Examples:
                        xeno info curl
                        xeno info --depgraph --format dot libsdl3
                        xeno info --cflags --libs zlib
                    END
            },
            fetch => {
                usage   => 'xeno fetch [options] <spec>',
                summary => 'Ensure a package is resolved and print compiler/linker flags or JSON info.',
                spec    => 1,
                body    => <<~'END'
                    Command options (fetch):
                        -e, --external          Emit -isystem / /external:I instead of -I.
                        --cflags                Print compiler flags.
                        --ldflags               Print linker search/rpath flags.
                        --libs                  Print linker library flags.
                        --json                  Output { includedirs, linkdirs, links, defines } JSON.

                    Examples:
                        xeno fetch --cflags --libs fmt
                        xeno fetch --json zlib@^1.3
                    END
            },
            env => {
                usage   => 'xeno env [options] <spec>... [-- <command> [args...]]',
                summary => 'Print shell environment exports for packages, or execute a command inside that environment.',
                spec    => 1,
                body    => <<~'END'
                    Command options (env):
                        -s, --shell=SHELL       Target shell syntax: sh, bash, zsh, fish, pwsh, cmd.
                        -a, --all               Print full merged environment instead of delta only.
                        -b, --bind=SPECS        Comma-separated package specs to bind.
                        --json                  Output environment delta/map as JSON.

                    Examples:
                        xeno env --shell sh libsdl3
                        xeno env --shell pwsh cmake ninja
                        xeno env cmake -- cmake --version
                    END
            },
            exec => {
                usage   => 'xeno exec [options] <spec>... -- <command> [args...]',
                summary => 'Execute a command with the combined package runtime environment active (alias: run).',
                spec    => 1,
                body    => <<~'END'
                    Examples:
                        xeno exec ninja -- --version
                        xeno exec cmake ninja -- cmake -S . -B build
                    END
            },
            shell => {
                usage   => 'xeno shell [options] [specs...]',
                summary => 'Spawn an interactive shell with package environment variables active (reads META.json if omitted).',
                spec    => 1,
                body    => <<~'END'
                    Command options (shell):
                        -s, --shell=PATH        Explicit shell executable to spawn.
                        -b, --bind=SPECS        Comma-separated package specs to bind.

                    Examples:
                        xeno shell emscripten
                        xeno shell --shell pwsh cmake ninja
                    END
            },
            remove => {
                usage   => 'xeno remove [options] <name|pattern|digest>...',
                summary => 'Unpin root packages and sweep unreferenced store slots (alias: rm).',
                body    => <<~'END'
                    Command options (remove):
                        --all                   Remove all installed packages (or match glob patterns).
                        -f, --force             Force removal.
                        -y, --yes               Confirm prompts automatically.
                        --gc / --no-gc          Run garbage collection after unpinning (default: --gc).

                    Examples:
                        xeno remove -y zlib
                        xeno rm --no-gc 'fmt*'
                        xeno remove --all -y
                    END
            },
            clean => {
                usage   => 'xeno clean [options]',
                summary => 'Clear download/repo caches or prune unreferenced store slots and work directories.',
                body    => <<~'END'
                    Command options (clean):
                        --cache                 Purge download, raw-xenofile, and repo caches instead of store gc.
                        -n, --dry-run           Show what would be removed without deleting files.
                        --work                  Prune only stale .work/* staging directories.
                        --keep-latest           Keep the newest version of every installed package/ABI.
                        --keep-roots            Keep existing .roots/* alongside --lock files.
                        --lock=FILE             Protect digests referenced by lockfile(s).
                        --json                  Output summary as JSON.

                    Examples:
                        xeno clean --dry-run
                        xeno clean --cache
                        xeno clean --lock xeno.lock
                    END
            },
            gc => {
                usage   => 'xeno gc [options]',
                summary => 'Mark-and-sweep prune unreferenced store slots and stale .work directories.',
                body    => <<~'END'
                    Command options (gc):
                        -n, --dry-run           Show what would be removed without deleting files.
                        --work                  Prune only stale .work/* staging directories.
                        --keep-latest           Keep the newest version of every installed package/ABI.
                        --keep-roots            Keep existing .roots/* alongside --lock files.
                        --lock=FILE             Protect digests referenced by lockfile(s).
                        --json                  Output summary as JSON.

                    Examples:
                        xeno gc --dry-run
                        xeno gc --work
                        xeno gc --lock xeno.lock --keep-latest
                    END
            },
            lock => {
                usage   => 'xeno lock [options] [specs...]',
                summary => 'Generate or update a deterministic lockfile (reads existing lockfile or META.json if omitted).',
                spec    => 1,
                body    => <<~'END'
                    Command options (lock):
                        -f, --file=FILE         Output lockfile path (default: xeno.lock).
                        --merge                 Merge new target/specs into an existing lockfile.
                        --json                  Print lockfile JSON to stdout.

                    Examples:
                        xeno lock zlib fmt
                        xeno lock -t linux-a64 --merge -f xeno.lock zlib
                    END
            },
            search => {
                usage   => 'xeno search [options] [patterns...]',
                summary => 'Search xenofiles and external providers (supports wildcards and provider::query).',
                body    => <<~'END'
                    Command options (search):
                        -a, --all               Also query fallback providers even when xenofiles match.
                        --json                  Output search results as JSON.

                    Examples:
                        xeno search 'sdl*'
                        xeno search xrepo::ffmpeg
                        xeno search --all zlib
                    END
            },
            list => {
                usage   => 'xeno list [options] [name]',
                summary => 'List packages installed in the Xeno store.',
                body    => <<~'END'
                    Command options (list):
                        -v, --verbose           Show resolved build options for each slot.
                        --json                  Output installed receipts as JSON.

                    Examples:
                        xeno list
                        xeno list -v zlib
                    END
            },
            scan => {
                usage   => 'xeno scan [options] [patterns...]',
                summary => 'Scan installed store slots and verify on-disk receipt and directory integrity.',
                body    => <<~'END'
                    Command options (scan):
                        --json                  Output scan status as JSON.

                    Examples:
                        xeno scan
                        xeno scan 'lib*'
                    END
            },
            download => {
                usage   => 'xeno download [options] <spec>...',
                summary => 'Download declared source archives or clone repositories without building.',
                spec    => 1,
                body    => <<~'END'
                    Command options (download):
                        -o, --output, --outputdir=DIR
                                                Destination directory (default: packages).

                    Examples:
                        xeno download -o ./src zlib@^1.3
                    END
            },
            export => {
                usage   => 'xeno export [options] <spec>',
                summary => 'Export an installed store slot into a relocatable .tar.gz bundle or directory.',
                spec    => 1,
                body    => <<~'END'
                    Command options (export):
                        -o, --output, --outputdir=DEST
                                                Output .tar.gz path or directory.

                    Examples:
                        xeno export -o fmt-11.0.2.tar.gz fmt
                    END
            },
            import => {
                usage   => 'xeno import [options] [-i <bundle.tar.gz>]',
                summary => 'Import an exported store bundle (.tar.gz/.zip/directory) into the local store.',
                body    => <<~'END'
                    Command options (import):
                        -i, --input, --inputdir=SRC
                                                Bundle archive or directory path.
                        --force / --no-force    Overwrite existing store slot with the same digest.
                        --pin / --no-pin        Pin imported slot in .roots/ (default: --pin).

                    Examples:
                        xeno import -i fmt-11.0.2.tar.gz
                    END
            },
            cache => {
                usage   => 'xeno cache push <spec> [cache_dir]',
                summary => 'Push an installed store slot and .sha256 sidecar into a binary cache directory.',
                spec    => 1,
                body    => <<~'END'
                    Examples:
                        xeno cache push zlib ./bincache
                        XENO_BINARY_CACHE=./bincache xeno cache push fmt
                    END
            },
            test => {
                usage   => 'xeno test [options] <spec>',
                summary => 'Force a rebuild of a xenofile-backed package and strictly execute its on_test hook.',
                spec    => 1,
                body    => <<~'END'
                    Command options (test):
                        --skip-test             Force rebuild without running on_test.

                    Examples:
                        xeno test zlib
                    END
            },
            upgrade => {
                usage   => 'xeno upgrade [options] [specs...]',
                summary => 'Update repositories and upgrade pinned root packages to latest matching versions.',
                spec    => 1,
                body    => <<~'END'
                    Command options (upgrade):
                        -n, --dry-run           Show available upgrades without building.
                        --no-update             Skip syncing remote xenofile repositories first.
                        -f, --force             Force rebuild even if version is already installed.
                        --skip-test             Skip running on_test verification hooks.
                        --json                  Output upgrade results as JSON.

                    Examples:
                        xeno upgrade --dry-run
                        xeno upgrade zlib fmt
                    END
            },
            providers => {
                usage   => 'xeno providers [options]',
                summary => 'List registered package providers, host availability, sandboxing, and cross support.',
                body    => <<~'END'
                    Command options (providers):
                        -a, --all               Include providers not supported on the target OS.
                        -t, --target=TRIPLE     Filter for target triple/ABI.
                        --json                  Output provider matrix as JSON.

                    Examples:
                        xeno providers --all
                    END
            },
            repo => {
                usage   => 'xeno repo <list|add|remove|sync> [args...]',
                summary => 'Manage remote xenofile repositories (aliases: add-repo, list-repo, rm-repo, update-repo, update).',
                body    => <<~'END'
                    Subcommands & aliases:
                        xeno repo list [--json]            (alias: list-repo)
                        xeno repo add <name> <url> [br]    (alias: add-repo)
                        xeno repo remove [--all] <name>    (alias: rm-repo)
                        xeno repo sync [name]              (aliases: update-repo, update)

                    Examples:
                        xeno repo add custom https://example.org/xeno-recipes.git main
                        xeno update
                    END
            },
            doctor => {
                usage   => 'xeno doctor [--json]',
                summary => 'Diagnose Perl, host/Perl ABIs, C/C++ compilers, tools, terminal FFI, and store integrity.',
                body    => <<~'END'
                    Command options (doctor):
                        --json                  Emit diagnostic report as JSON.

                    Examples:
                        xeno doctor
                    END
            },
            new => {
                usage   => 'xeno new <pkg-name> [options]',
                summary => 'Scaffold a new xenofile template (xenofile.pl).',
                body    => <<~'END'
                    Command options (new):
                        --github=OWNER/REPO     Pre-populate GitHub archive/git URLs.
                        --kind=KIND             Package kind (library, header_only, binary, toolchain, meta).
                        --driver=DRIVER         Build driver (cmake, meson, autotools, make, xmake, custom).
                        --version=VER           Initial version string (default: 1.0.0).
                        --url=URL               Direct archive URL instead of GitHub templates.
                        --sha256=HEX            Expected archive SHA-256 digest.
                        --desc=TEXT             Short package description.
                        --license=LIC           SPDX license identifier.
                        --out=PATH              Explicit output file path.
                        --force                 Overwrite existing xenofile file.

                    Examples:
                        xeno new mylib --github owner/mylib --version 1.2.0 --license MIT
                    END
            }
        );
        if ( $topic ne '' ) {
            my $info = $TOPICS{$topic};
            if ( !defined $info ) {
                $self->_err("Unknown help topic '$topic'. Run 'xeno --help' for usage.");
                return 2;
            }
            my $text = "$banner\nUsage: $info->{usage}\n\n$info->{summary}\n\n$COMMON_GLOBAL\n";
            $text .= "$SPEC_OPTS\n" if $info->{spec};
            $text .= $info->{body};
            chomp $text;
            $self->_out($text);
            return 0;
        }
        my $text = $banner . "\n" . <<~'END_MAIN';
            Usage: xeno [action] [options] [packages...]

            Actions:
                cache          Push installed packages to a binary cache directory.
                clean          Clear all package caches and remove unreferenced packages.
                download       Only download the given package source archive files.
                env            Set environment and execute command, or print environment.
                exec           Execute command with package environment.
                export         Export the given packages to an archive or directory.
                fetch          Fetch library information of the given installed packages.
                gc             Mark-and-sweep prune unreferenced store slots and workdirs.
                import         Import the given packages from an archive or directory.
                info           Show information of the given packages.
                install        Install the given packages.
                list           List packages installed in the store.
                lock           Generate or update xeno.lock.
                providers      List available package providers.
                remove, rm     Remove the given packages.
                repo           Manage remote xenofile repositories.
                scan           Scan the given or all installed packages.
                search         Search the given packages.
                shell          Spawn an interactive shell with package environment active.
                test           Test verification for given packages.
                update         Update the local repositories from remote.
                upgrade        Upgrade pinned root packages to latest matching versions.
                add-repo       Add the given remote repository url.
                list-repo      List all remote repositories.
                rm-repo        Remove the given remote repository.
                update-repo    Update the local repositories from remote.
                doctor         Check environment, compiler, tools, and store integrity.
                new            Scaffold a new xenofile file template.

            END_MAIN
        $text
            .= $COMMON_GLOBAL . "\n" .
            $SPEC_OPTS . "\n" .
            "Run 'xeno help <action>' or 'xeno <action> --help' for command-specific options and examples.";
        $self->_out($text);
        return 0;
    }

    method cmd_version () {
        $self->_out( 'Xeno ' . ( Xeno->VERSION // 'v0.0.1' ) );
    }

    method cmd_fetch ( $session, @args ) {
        my $external = false;
        my $pre      = make_parser();
        $pre->getoptionsfromarray( \@args, 'external|e' => \$external );
        my %parsed = parse_spec_opts( \@args );
        my ( $spec_opts, $flags ) = @parsed{qw(spec_opts flags)};
        die "Usage: xeno fetch [options] <spec>\n" unless @args;
        my $spec    = shift @args;
        my $eff_ses = $self->_session_for( $session, $spec_opts );
        my $r       = $eff_ses->resolve( $spec, $spec_opts->%* );

        if ( $flags->{json} ) {
            $self->_out( json_encode( $eff_ses->fetch_info( $spec, $spec_opts->%* ) ) );
            return 0;
        }
        my @parts;
        push @parts, $r->cflags_string( external => $external )                     if $flags->{cflags};
        push @parts, $r->ldflags_string( os => $spec_opts->{target} ? undef : $^O ) if $flags->{ldflags};
        push @parts, $r->libs_string                                                if $flags->{libs};
        if ( !@parts ) {
            push @parts, $r->cflags_string( external => $external );
            push @parts, $r->libs_string;
        }
        $self->_out( join( ' ', grep { defined && $_ ne '' } @parts ) );
        return 0;
    }
    my sub _meta_overrides ( $session, $meta, $resolved ) {
        my @dist_dirs = ( $meta->base_dir, ( $session->dist_dirs ? $session->dist_dirs->@* : () ) );
        my @dist_rdirs = ( ( defined( $resolved->{xeno_dir} ) && $resolved->{xeno_dir} ne '' ? ( $resolved->{xeno_dir} ) : () ) );
        my @rdirs = ( @dist_rdirs, ( defined( $session->xeno_dirs ) ? $session->xeno_dirs->@* : () ) );
        return ( dist_dirs => \@dist_dirs, ( @dist_rdirs ? ( dist_xeno_dirs => \@dist_rdirs ) : () ), ( @rdirs ? ( xeno_dirs => \@rdirs ) : () ) );
    }

    method cmd_install ( $session, @args ) {
        my ( $locked, $lock_file, $strict, $menu, $dry_run, $parallel_packages ) = ( false, 'xeno.lock', true, false, false, undef );
        my @bin_caches;
        my $pre = make_parser();
        $pre->getoptionsfromarray(
            \@args,
            'locked'          => \$locked,
            'lockfile=s'      => \$lock_file,
            'lock=s'          => \$lock_file,
            'strict!'         => \$strict,
            'menu!'           => \$menu,
            'dry-run!'        => \$dry_run,
            'parallel|j=i'    => \$parallel_packages,
            'binary-cache=s@' => \@bin_caches
        );
        my %parsed = parse_spec_opts( \@args );
        my ( $spec_opts, $flags ) = @parsed{qw[spec_opts flags]};
        my $eff_ses   = $self->_session_for( $session, $spec_opts );
        my @raw_specs = @args;
        my @meta_tools;
        my %meta_ov;

        if ( !@raw_specs && !$locked ) {
            if ( my $mpath = Xeno::Meta->find_meta('.') ) {
                if ( my $meta = Xeno::Meta->from_file($mpath) ) {
                    my $resolved = $meta->resolve_specs( $eff_ses->target_abi, host_abi => $eff_ses->host_abi );
                    @raw_specs  = $resolved->{requires}->@*;
                    @meta_tools = $resolved->{requires_tool}->@*;
                    %meta_ov    = _meta_overrides( $eff_ses, $meta, $resolved );
                }
            }
        }
        die "Usage: xeno install [options] <spec>...\n" unless @raw_specs || @meta_tools || $locked;
        my %plan_extra = (
            ( defined($parallel_packages) ? ( parallel_packages => $parallel_packages ) : () ),
            ( @bin_caches                 ? ( binary_caches     => \@bin_caches )       : () )
        );
        my @tool_receipts;
        if (@meta_tools) {
            my $tool_ses = $eff_ses->clone_with( target_abi => $eff_ses->host_abi, %meta_ov );
            my @tspecs   = apply_spec_overrides( \@meta_tools, $spec_opts );
            my $t_res    = $tool_ses->_make_resolver( %meta_ov, $spec_opts->%* );
            my $t_plan   = $t_res->plan(@tspecs);
            if ($dry_run) {
                $self->_out( 'Plan for host ABI (tools): ' . $t_plan->{target_abi}->abi_key );
                for my $k ( $t_plan->{order}->@* ) {
                    my $n = $t_plan->{nodes}{$k};
                    $self->_out( sprintf( '  %-14s %-20s %-12s [%s]', $n->{action}, $n->{name}, $n->{version} // 'latest', $n->{abi_key} ) );
                }
            }
            else {
                my $t_bld = $tool_ses->_make_builder( %meta_ov, $spec_opts->%* );
                my $t_built
                    = $t_bld->build_plan( $t_plan, pin_roots => true, force => $flags->{force}, skip_test => $flags->{skip_test}, %plan_extra );
                @tool_receipts = map { $t_built->{receipts}{$_} } ( $t_plan->{roots} // [] )->@*;
            }
        }
        if ( !@raw_specs && !$locked ) {
            return 0 if $dry_run;
            if ( $flags->{json} ) {
                my $payload = @tool_receipts == 1 ? $tool_receipts[0]->to_hash : [ map { $_->to_hash } @tool_receipts ];
                $self->_out( json_encode($payload) );
            }
            else {
                for my $r (@tool_receipts) {
                    next if $self->_print_receipt_flags( $r, $flags );
                    $self->_out( sprintf( '[%s] %s@%s -> %s', $r->provider // 'sandbox', $r->name, $r->version // '?', $r->prefix // $r->source ) );
                }
            }
            return 0;
        }
        local $ENV{PATH} = $ENV{PATH};
        if (@tool_receipts) {
            my $sep = Xeno::Util::is_windows_os($^O) ? ';' : $Config{path_sep};
            my @tb  = map { $_->bin_dirs } @tool_receipts;
            if (@tb) {
                my @cur = defined( $ENV{PATH} ) && $ENV{PATH} ne '' ? split( /\Q$sep\E/, $ENV{PATH} ) : ();
                $ENV{PATH} = join( $sep, Xeno::Util::dedup_first( @tb, @cur ) );
            }
        }
        my @specs        = apply_spec_overrides( \@raw_specs, $spec_opts );
        my %install_opts = (
            %meta_ov, $spec_opts->%*, ( $locked ? ( locked => true ) : () ), ( defined $lock_file ? ( lockfile => $lock_file ) : () ),
            strict    => $strict,
            pin_roots => true
        );
        my $resolver = $eff_ses->_make_resolver(%install_opts);
        my $plan     = $locked ? Xeno::Lockfile->read_file($lock_file)->to_plan( $resolver, strict => $strict, target_abi => $resolver->target_abi ) :
            $resolver->plan(@specs);
        if ( $menu && $ux->is_interactive && @specs == 1 ) {
            my $root_key  = ( $plan->{roots} // [] )->[0];
            my $root_node = defined($root_key) ? $plan->{nodes}{$root_key} : undef;
            if ( defined($root_node) && defined $root_node->{xeno} && %{ $root_node->{xeno}->options_spec } ) {
                my $ospec = $root_node->{xeno}->options_spec;
                my @tree_items;
                for my $k ( sort keys %$ospec ) {
                    my $meta = $ospec->{$k};
                    next unless ( $meta->{type} // '' ) eq 'bool' || ( $meta->{type} // '' ) eq 'tristate';
                    push @tree_items, { id => $k, label => ( $meta->{description} // $k ), val => $root_node->{options}{$k} ? true : false };
                }
                if (@tree_items) {
                    my $chosen = $ux->toggle_tree( 'Configure Features for ' . $root_node->{name} . ':', \@tree_items );
                    for my ( $k, $v )( $chosen->%* ) {
                        $install_opts{opts}{$k} = $v;
                        $spec_opts->{opts}{$k} = $v;
                    }
                    @specs    = apply_spec_overrides( \@raw_specs, $spec_opts );
                    $resolver = $eff_ses->_make_resolver(%install_opts);
                    $plan     = $resolver->plan(@specs);
                }
            }
        }
        if ($dry_run) {
            $self->_out( 'Plan for target ABI: ' . $plan->{target_abi}->abi_key );
            for my $k ( $plan->{order}->@* ) {
                my $n = $plan->{nodes}{$k};
                $self->_out( sprintf( '  %-14s %-20s %-12s [%s]', $n->{action}, $n->{name}, $n->{version} // 'latest', $n->{abi_key} ) );
            }
            return 0;
        }
        my $builder = $eff_ses->_make_builder(%install_opts);
        my $built;
        if ( $ux->is_interactive && !$flags->{force} && !$flags->{json} ) {
            $ux->task_reset();
            for my $k ( $plan->{order}->@* ) {
                my $n   = $plan->{nodes}{$k};
                my $tag = ( ( $n->{role} // 'target' ) eq 'tool' ) ? ' [tool]' : '';
                $ux->task_add( $n->{key} // $n->{name}, "$n->{name}\@" . ( $n->{version} // 'latest' ) . $tag );
            }
            $built = $builder->build_plan(
                $plan,
                pin_roots => true,
                force     => $flags->{force},
                skip_test => $flags->{skip_test},
                %plan_extra,
                on_event => sub ( $event, $node, $detail = '' ) {
                    my $tid = $node->{key} // $node->{name};
                    if    ( $event eq 'start' ) { $ux->task_update( $tid, 'run',  "[$detail]" ); }
                    elsif ( $event eq 'pass' )  { $ux->task_update( $tid, 'pass', $detail ); }
                    elsif ( $event eq 'fail' ) {
                        $ux->task_pause();
                        $ux->task_update( $tid, 'fail', $detail );
                        $ux->task_render();
                        $ux->task_finish();
                        return;
                    }
                    elsif ( $event eq 'log' ) {
                        $ux->task_log($detail);
                        if ( $detail eq 'building artifacts...' ) {
                            $ux->task_render();
                            $ux->task_pause();
                            return;
                        }
                    }
                    $ux->task_render();
                }
            );
            $ux->task_finish();
        }
        else {
            $built = $builder->build_plan( $plan, pin_roots => true, force => $flags->{force}, skip_test => $flags->{skip_test}, %plan_extra );
        }
        my @receipts = map { $built->{receipts}{$_} } ( $plan->{roots} // [] )->@*;
        if ( $flags->{json} ) {
            my $payload = @receipts == 1 ? $receipts[0]->to_hash : [ map { $_->to_hash } @receipts ];
            $self->_out( json_encode($payload) );
        }
        else {
            for my $r (@receipts) {
                next if $self->_print_receipt_flags( $r, $flags );
                $self->_out( sprintf( '[%s] %s@%s -> %s', $r->provider // 'sandbox', $r->name, $r->version // '?', $r->prefix // $r->source ) );
            }
        }
        return 0;
    }

    method cmd_info ( $session, @args ) {
        my ( $depgraph, $show_deps, $format, $prefix ) = ( false, false, 'plain', false );
        my $pre = make_parser();
        $pre->getoptionsfromarray( \@args, 'depgraph' => \$depgraph, 'deps' => \$show_deps, 'format=s' => \$format, 'prefix' => \$prefix );
        my %parsed = parse_spec_opts( \@args );
        my ( $spec_opts, $flags ) = @parsed{qw(spec_opts flags)};
        die "Usage: xeno info [options] packages...\n" unless @args;
        my $eff_ses = $self->_session_for( $session, $spec_opts );
        if ($depgraph) {
            for my $spec (@args) {
                my ($eff_spec) = apply_spec_overrides( [$spec], $spec_opts );
                $self->cmd_depgraph( $eff_ses, $eff_spec, $format, $flags->{json} );
            }
            return 0;
        }
        my @targets = apply_spec_overrides( \@args, $spec_opts );
        if ($show_deps) {
            my %seen_t;
            my @expanded;
            for my $sp (@targets) {
                my $plan = $eff_ses->_make_resolver( $spec_opts->%* )->plan($sp);
                for my $k ( $plan->{order}->@* ) {
                    my $n = $plan->{nodes}{$k}{name};
                    next if $seen_t{$n}++;
                    push @expanded, $n;
                }
            }
            @targets = @expanded if @expanded;
        }
        if ( $flags->{json} || $format eq 'json' ) {
            my $resolver = $eff_ses->_make_resolver( $spec_opts->%* );
            my @all      = map {
                my $info = $resolver->info( $_, $spec_opts->%* );
                ref($info) && eval { $info->can('to_hash') } ? $info->to_hash : $info;
            } @targets;
            $self->_out( json_encode( @all == 1 ? $all[0] : \@all ) );
            return 0;
        }
        for my $spec (@targets) {
            my $info = $eff_ses->_make_resolver( $spec_opts->%* )->info( $spec, $spec_opts->%* );
            if ( $flags->{cflags} || $flags->{ldflags} || $flags->{libs} || $flags->{ffi} || $flags->{bin} || $prefix ) {
                die "Package '$spec' is not installed yet; run 'xeno install $spec' first\n" unless $info->{installed} && defined $info->{receipt};
                my $r = Xeno::Receipt->from_hash( $info->{receipt} );
                if ($prefix) {
                    $self->_out( $r->prefix // '' );
                }
                else {
                    $self->_print_receipt_flags( $r, $flags );
                }
                next;
            }
            my $r    = $info->{receipt};
            my $name = $info->{name} // ( $r ? $r->{name} : "$spec" );
            $self->_out("require($name):");
            my $desc = $info->{description} // ( $r ? $r->{description} : undef );
            $self->_out("  -> description: $desc") if defined $desc && $desc ne '';
            my @auths = ( $info->{authors} && $info->{authors}->@* ) ? $info->{authors}->@* : ( $r && $r->{authors} ? $r->{authors}->@* : () );
            $self->_out( "  -> authors:     " . join( ', ', @auths ) ) if @auths;
            my $lic = $info->{license} // ( $r ? $r->{license} : undef );
            $self->_out("  -> license:     $lic") if defined $lic && $lic ne '';
            my $hp = $info->{homepage} // ( $r ? $r->{homepage} : undef );
            $self->_out("  -> homepage:    $hp") if defined $hp && $hp ne '';
            $self->_out( "  -> version:     " . ( $info->{version}  // ( $r ? $r->{version} : '-' ) ) );
            $self->_out( "  -> provider:    " . ( $info->{provider} // '-' ) );
            $self->_out( "  -> installed:   " . ( $info->{installed} ? 'yes' : 'no' ) );
            $self->_out( "  -> driver:      " . $info->{driver} )     if defined $info->{driver};
            $self->_out( '  -> installdir:  ' . $info->{installdir} ) if defined $info->{installdir};
            $self->_out( '  -> digest:      ' . $r->{digest} )        if $r && defined $r->{digest};
            $self->_out( '  -> xenofile:    ' . $info->{file} )       if defined $info->{file};
            my $src_info = ref( $info->{source_info} ) eq 'HASH' ? $info->{source_info} : undef;

            if ( $src_info && defined $src_info->{url} ) {
                my $sha = $src_info->{sha256} ? " (sha256: $src_info->{sha256})" : '';
                $self->_out("  -> urls:        $src_info->{url}$sha");
            }
            if ( $info->{versions} && $info->{versions}->@* ) {
                $self->_out( "  -> versions:    " . join( ', ', $info->{versions}->@* ) );
            }
            if ( $info->{abi} ) {
                $self->_out(
                    sprintf(
                        '  -> target:      %s-%s (%s, %s)',
                        $info->{abi}{os},
                        $info->{abi}{arch},
                        $info->{abi}{libc}    // '-',
                        $info->{abi}{linkage} // '-'
                    )
                );
            }
            if ( $info->{components} && $info->{components}->@* ) {
                my $def_str
                    = ( $info->{default_components} && $info->{default_components}->@* ) ?
                    ' (default: ' . join( ', ', $info->{default_components}->@* ) . ')' :
                    '';
                $self->_out( "  -> components:  " . join( ', ', $info->{components}->@* ) . $def_str );
            }
            if ( $info->{option_schema} && %{ $info->{option_schema} } ) {
                $self->_out('  -> configs:');
                my $schema = $info->{option_schema};
                my $opts   = $info->{options} // {};
                for my $k ( sort keys %$schema ) {
                    my $v   = exists $opts->{$k}                    ? $opts->{$k}                     : $schema->{$k}{default};
                    my $vs  = builtin::is_bool($v)                  ? ( $v ? 'true' : 'false' )       : ( $v // 'undef' );
                    my $dsc = defined( $schema->{$k}{description} ) ? " - $schema->{$k}{description}" : '';
                    $self->_out("     -> $k: $vs$dsc");
                }
            }
            if ( $info->{requires} && $info->{requires}->@* ) {
                $self->_out( '  -> requires:    ' . join( ', ', $info->{requires}->@* ) );
            }
            if ( $info->{requires_tool} && $info->{requires_tool}->@* ) {
                $self->_out( '  -> tools:       ' . join( ', ', $info->{requires_tool}->@* ) );
            }
            if ( $info->{extsources} && $info->{extsources}->@* ) {
                $self->_out( '  -> extsources:  ' . join( ', ', $info->{extsources}->@* ) );
            }
            if ( $info->{syslinks} && $info->{syslinks}->@* ) {
                $self->_out( '  -> syslinks:    ' . join( ', ', $info->{syslinks}->@* ) );
            }
            if ( $info->{frameworks} && $info->{frameworks}->@* ) {
                $self->_out( '  -> frameworks:  ' . join( ', ', $info->{frameworks}->@* ) );
            }
            if ( $info->{policies} && $info->{policies}->%* ) {
                my $pstr = join(
                    ', ',
                    map {
                        "$_=" . ( builtin::is_bool( $info->{policies}{$_} ) ? ( $info->{policies}{$_} ? 'true' : 'false' ) : $info->{policies}{$_} )
                    } sort keys $info->{policies}->%*
                );
                $self->_out("  -> policies:    $pstr");
            }
        }
        return 0;
    }
    my sub _dot_escape ($s) {
        $s =~ s/(["\\])/\\$1/g;
        return $s;
    }

    method cmd_depgraph ( $session, $spec, $format = 'plain', $as_json = false ) {
        my $plan  = $session->_make_resolver->plan($spec);
        my %nodes = $plan->{nodes}->%*;
        my @roots = $plan->{roots}->@*;
        if ( $format eq 'json' || $as_json ) {
            my %out;
            for my $k ( sort keys %nodes ) {
                my $n = $nodes{$k};
                $out{$k} = {
                    name     => $n->{name},
                    version  => $n->{version},
                    provider => $n->{provider},
                    action   => $n->{action},
                    deps     => [ map { $_->{key} } ( $n->{edges} // [] )->@* ]
                };
            }
            $self->_out( json_encode( { roots => \@roots, nodes => \%out } ) );
            return 0;
        }
        if ( $format eq 'dot' ) {
            $self->_out('digraph G {');
            for my $k ( sort keys %nodes ) {
                my $n   = $nodes{$k};
                my $src = _dot_escape( $n->{name} );
                $self->_out(qq{  "$src";});
                for my $e ( ( $n->{edges} // [] )->@* ) {
                    my $lbl = $e->{role} eq 'tool' ? ' [style=dashed, label="host"]' : '';
                    my $dst = _dot_escape( $nodes{ $e->{key} }{name} // $e->{key} );
                    $self->_out(qq{  "$src" -> "$dst"$lbl;});
                }
            }
            $self->_out('}');
            return 0;
        }
        my %seen;
        my $print_tree;
        $print_tree = sub ( $node_k, $prefix = '' ) {
            my $node  = $nodes{$node_k} // return;
            my @edges = ( $node->{edges} // [] )->@*;
            for my $idx ( 0 .. $#edges ) {
                my $edge     = $edges[$idx];
                my $dep_k    = $edge->{key};
                my $dep_n    = $nodes{$dep_k};
                my $dep_name = $dep_n ? $dep_n->{name} : $dep_k;
                my $is_last  = ( $idx == $#edges );
                my $branch   = $is_last                ? '\-- '                      : '|-- ';
                my $sub_pfx  = $is_last                ? '    '                      : '|   ';
                my $ver_str  = $dep_n                  ? ( $dep_n->{version} // '' ) : '';
                my $tag_str  = $edge->{role} eq 'tool' ? '[host tool]'               : '';
                my $cycle    = $seen{$dep_k}++         ? ' (*)'                      : '';
                my $line     = join( ' ', grep { $_ ne '' } $dep_name, $ver_str, $tag_str, $cycle );
                $self->_out("$prefix$branch$line");

                if ( !$cycle && $dep_n && $dep_n->{edges} && $dep_n->{edges}->@* ) {
                    $print_tree->( $dep_k, "$prefix$sub_pfx" );
                }
            }
        };
        for my $rk (@roots) {
            my $rn    = $nodes{$rk};
            my $r_ver = $rn ? ( $rn->{version} // '' ) : '';
            $self->_out( join( ' ', grep { $_ ne '' } $rn->{name}, $r_ver ) );
            $print_tree->($rk);
        }
        return 0;
    }

    method cmd_clean ( $session, @args ) {
        my ( $clean_cache, $dry_run );
        my $pre = make_parser();
        $pre->getoptionsfromarray( \@args, 'cache' => \$clean_cache, 'dry-run|n' => \$dry_run );
        if ($clean_cache) {
            my $res = $session->store->clean_cache( dry_run => $dry_run // false );
            $self->_out( 'Removed ' . scalar( $res->{removed}->@* ) . ' cache director(ies) under ' . $res->{cache_dir} );
            $self->_out("Cleaned package cache ($res->{freed_bytes} bytes freed).");
            return 0;
        }
        return $self->cmd_gc( $session, @args, ( $dry_run ? ('--dry-run') : () ) );
    }

    method cmd_gc ( $session, @args ) {
        my ( $dry_run, $work_only, $keep_latest, $keep_roots, $json );
        my @lock_files;
        my $parser = make_parser();
        my $ok     = $parser->getoptionsfromarray(
            \@args,
            'dry-run|n'   => \$dry_run,
            'work'        => \$work_only,
            'keep-latest' => \$keep_latest,
            'keep-roots'  => \$keep_roots,
            'lock=s@'     => \@lock_files,
            'json'        => \$json
        );
        die "Invalid options for gc\n" unless $ok;
        my $store = $session->store;
        if ($work_only) {
            my $res = $store->prune_work( dry_run => $dry_run // false );
            if ($json) {
                $self->_out( json_encode( { work_cleaned => ( $res->{freed_bytes} > 0 ? true : false ), dry_run => ( $dry_run ? true : false ) } ) );
            }
            else {
                $self->_out( $dry_run ? 'Would clean .work directory.' : 'Cleaned .work directory.' );
            }
            return 0;
        }
        my @extra_roots;
        for my $lf (@lock_files) {
            push @extra_roots, Xeno::Lockfile->read_file($lf)->all_digests;
        }
        my $res = $store->gc(
            dry_run             => ( $dry_run     // false ),
            keep_latest         => ( $keep_latest // false ),
            extra_roots         => \@extra_roots,
            ignore_stored_roots => ( @lock_files && !$keep_roots ) ? true : false
        );
        if ($json) {
            $self->_out( json_encode($res) );
            return 0;
        }
        my $verb = $res->{dry_run} ? 'Would remove' : 'Removed';
        for my $item ( $res->{removed}->@* ) {
            $self->_out(
                sprintf(
                    '%s %s@%s (%s, %d bytes)',
                    $verb, $item->{name},
                    $item->{version} // '?',
                    substr( $item->{digest} // '', 0, 8 ),
                    $item->{bytes}
                )
            );
        }
        $self->_out( sprintf( '%s %d unused build(s), freed %d bytes.', $verb, scalar( $res->{removed}->@* ), $res->{freed_bytes} ) );
        return 0;
    }

    method cmd_remove ( $session, @args ) {
        my ( $all, $force, $yes, $gc ) = ( false, false, false, true );
        my $parser = make_parser();
        $parser->getoptionsfromarray( \@args, 'all' => \$all, 'force|f' => \$force, 'y|yes' => \$yes, 'gc!' => \$gc ) or
            die "Invalid options for remove\n";
        die "Usage: xeno remove [--all] [-y] <name|pattern>...\n" unless @args || $all;
        my $store = $session->store;
        if ( $all && !@args ) {
            my @matches = map { $_->{receipt} } $store->scan_packages;
            if ( !@matches ) {
                $self->_out("No packages installed.");
                return 0;
            }
            if ( !$yes && $ux->is_tty ) {
                my $ok = $ux->ask_bool( sprintf( "Are you sure you want to remove all %d installed package(s)?", scalar(@matches) ), false );
                return 0 unless $ok;
            }
            for my $r (@matches) {
                $store->remove( $r, gc => false );
            }
            my $gcr   = $gc ? $store->gc( dry_run => false ) : { removed => [] };
            my %swept = map { $_->{digest} => true } ( $gcr->{removed} // [] )->@*;
            for my $r (@matches) {
                my $short = substr( $r->digest // '', 0, 8 );
                if ( !$gc || $swept{ $r->digest // '' } ) {
                    $self->_out( sprintf( 'Removed %s@%s (%s)', $r->name, $r->version // '?', $short ) );
                }
                else {
                    $self->_out( sprintf( 'Unpinned %s@%s (%s)', $r->name, $r->version // '?', $short ) );
                }
            }
            return 0;
        }
        for my $target (@args) {
            my @matches;
            if ( $all || $target =~ /[*?]/ ) {
                my @scan = $store->scan_packages($target);
                @matches = map { $_->{receipt} } @scan;
            }
            else {
                @matches = map { $_->{receipt} } $store->list_installed($target);
                if ( !@matches && $target =~ /\A[0-9a-f]{6,64}\z/i ) {
                    my $by_d = $store->find_by_digest($target);
                    @matches = ($by_d) if defined $by_d;
                }
            }
            die "No installed build matching '$target'\n" unless @matches;
            if ( !$yes && $ux->is_tty ) {
                my $ok = $ux->ask_bool( "Are you sure you want to remove '$target'?", false );
                next unless $ok;
            }
            for my $r (@matches) {
                $store->remove( $r, gc => false );
            }
            my $gcr   = $gc ? $store->gc( dry_run => false ) : { removed => [] };
            my %swept = map { $_->{digest} => true } ( $gcr->{removed} // [] )->@*;
            for my $r (@matches) {
                my $short = substr( $r->digest // '', 0, 8 );
                if ( !$gc || $swept{ $r->digest // '' } ) {
                    $self->_out( sprintf( 'Removed %s@%s (%s)', $r->name, $r->version // '?', $short ) );
                }
                else {
                    $self->_out( sprintf( 'Unpinned %s@%s (%s; kept as active dependency)', $r->name, $r->version // '?', $short ) );
                }
            }
        }
        return 0;
    }

    method cmd_env ( $session, @args ) {
        my $sep_idx;
        for my $i ( 0 .. $#args ) {
            if ( $args[$i] eq '--' ) {
                $sep_idx = $i;
                last;
            }
        }
        return $self->cmd_exec( $session, @args ) if defined $sep_idx;
        my ( $shell, $all_vars, $bind_pkg );
        my $pre = make_parser();
        $pre->getoptionsfromarray( \@args, 'shell|s=s' => \$shell, 'all|a' => \$all_vars, 'bind|b=s' => \$bind_pkg, 'show' => sub { } ) or
            die "Invalid options for env\n";
        unshift @args, split( /,/, $bind_pkg ) if defined $bind_pkg;
        my %parsed    = parse_spec_opts( \@args );
        my $spec_opts = $parsed{spec_opts};
        my $json      = $parsed{flags}{json};
        die "Usage: xeno env [--shell sh|fish|pwsh|cmd] [--json] [options] <spec>...\n" unless @args;
        my $eff_ses = $self->_session_for( $session, $spec_opts );
        my ( undef, $merged, $delta ) = $eff_ses->env_for( \@args, $spec_opts->%* );
        my $chosen = $all_vars ? $merged : $delta;

        if ($json) {
            $self->_out( json_encode($chosen) );
            return 0;
        }
        my $sh = lc( $shell // default_shell_type() );
        for my $k ( sort keys $chosen->%* ) {
            $self->_out( format_env_line( $sh, $k, $chosen->{$k} ) );
        }
        return 0;
    }

    method cmd_exec ( $session, @args ) {
        my $sep_idx;
        for my $i ( 0 .. $#args ) {
            if ( $args[$i] eq '--' ) {
                $sep_idx = $i;
                last;
            }
        }
        die "Usage: xeno exec [options] <spec>... -- <command> [args...]\n" unless defined $sep_idx;
        my @left = @args[ 0 .. $sep_idx - 1 ];
        my @cmd  = @args[ $sep_idx + 1 .. $#args ];
        die "Usage: xeno exec [options] <spec>... -- <command> [args...]\n" unless @left && @cmd;
        my %parsed    = parse_spec_opts( \@left );
        my $spec_opts = $parsed{spec_opts};
        my $eff_ses   = $self->_session_for( $session, $spec_opts );
        my ( undef, $merged ) = $eff_ses->env_for( \@left, $spec_opts->%* );

        if ( $cmd[0] =~ /\A-/ && @left == 1 ) {
            unshift @cmd, Xeno::Spec->parse( $left[0] )->name;
        }
        local %ENV = $merged->%*;
        my $rc = system(@cmd);
        if ( $rc == -1 ) {
            $self->_err("Failed to execute '$cmd[0]': $!");
            return 1;
        }
        return $rc >> 8;
    }

    method cmd_search ( $session, @args ) {
        my $all = false;
        my $pre = make_parser();
        $pre->getoptionsfromarray( \@args, 'all|a' => \$all );
        my %parsed  = parse_spec_opts( \@args );
        my $flags   = $parsed{flags};
        my $eff_ses = $self->_session_for( $session, $parsed{spec_opts} );
        @args = ('*') unless @args;
        my @groups = $eff_ses->_make_resolver->search( \@args, all => $all );

        if ( $flags->{json} ) {
            $self->_out( json_encode( \@groups ) );
            return 0;
        }
        my $total = 0;
        $total += scalar( $_->{results}->@* ) for @groups;
        if ( $total == 0 ) {
            $self->_out('No packages found.');
            return 0;
        }
        $self->_out('The package names:');
        for my $g (@groups) {
            $self->_out("    $g->{query}:");
            for my $item ( $g->{results}->@* ) {
                my $nv = $item->{name} . ( defined( $item->{version} ) ? "-$item->{version}" : '' );
                my $ds = defined( $item->{description} ) && $item->{description} ne '' ? ": $item->{description}" : '';
                my $in = $item->{repo} // $item->{provider} // 'xeno';
                $self->_out("      -> $nv$ds (in $in)");
            }
        }
        return 0;
    }

    method cmd_scan ( $session, @args ) {
        my %parsed = parse_spec_opts( \@args );
        my $flags  = $parsed{flags};
        my @res    = $session->store->scan_packages(@args);
        if ( $flags->{json} ) {
            $self->_out(
                json_encode(
                    [   map { { name => $_->{receipt}->name, version => $_->{receipt}->version, status => $_->{status}, missing => $_->{missing} } }
                            @res
                    ]
                )
            );
            return 0;
        }
        if ( !@res ) {
            $self->_out("No packages installed.");
            return 0;
        }
        $self->_out("scanning packages ..");
        my %by_pkg;
        for my $item (@res) {
            my $r = $item->{receipt};
            push $by_pkg{ $r->name . '-' . ( $r->version // 'latest' ) }->@*, $item;
        }
        for my $pkg_ver ( sort keys %by_pkg ) {
            $self->_out("$pkg_ver:");
            for my $item ( $by_pkg{$pkg_ver}->@* ) {
                my $r     = $item->{receipt};
                my $short = defined( $r->digest ) ? substr( $r->digest, 0, 8 ) : 'empty';
                my $abi   = $r->abi_key // 'system';
                $abi =~ s/-/ /g;
                my $status = $item->{status} eq 'ok' ? '' : ', broken';
                $self->_out("  -> $short: $abi$status");
                if ( $r->options && $r->options->%* ) {
                    my $opts = $r->options;
                    my $ostr = join( ',', map {"$_=$opts->{$_}"} sort keys $opts->%* );
                    $self->_out("    -> {$ostr}") if $ostr ne '';
                }
                if ( $item->{status} ne 'ok' && $item->{missing}->@* ) {
                    $self->_out( "    missing: " . join( ', ', $item->{missing}->@* ) );
                }
            }
        }
        return 0;
    }

    method cmd_download ( $session, @args ) {
        my $out_dir = 'packages';
        my $pre     = make_parser();
        $pre->getoptionsfromarray( \@args, 'outputdir|output|o=s' => \$out_dir );
        my %parsed    = parse_spec_opts( \@args );
        my $spec_opts = $parsed{spec_opts};
        die "Usage: xeno download [options] packages...\n" unless @args;
        my $eff_ses  = $self->_session_for( $session, $spec_opts );
        my $fetcher  = Xeno::Fetch->new;
        my $resolver = $eff_ses->_make_resolver( $spec_opts->%* );

        for my $spec_str (@args) {
            my $info = $resolver->info( $spec_str, $spec_opts->%* );
            my $src  = $info->{source_info};
            die "Cannot download '$spec_str': no source URL defined in xenofile\n"
                unless ref($src) eq 'HASH' && ( defined( $src->{url} ) || defined( $src->{git_url} ) );
            if ( defined $src->{url} && !$fetcher->is_git_url( $src->{url} ) ) {
                ( my $clean = $src->{url} ) =~ s/[?#].*\z//;
                my $fname = basename($clean) || 'archive.bin';
                my $saved = $fetcher->download( $src->{url}, File::Spec->catfile( $out_dir, $fname ), sha256 => $src->{sha256} );
                $self->_out("Downloaded $spec_str -> $saved");
            }
            elsif ( defined $src->{git_url} || defined $src->{url} ) {
                my $gurl = $src->{git_url} // $src->{url};
                my $dest = File::Spec->catdir( $out_dir, $info->{name} );
                $fetcher->checkout_git( $gurl, $dest, ref => $src->{ref} // $info->{version} );
                $self->_out("Cloned $spec_str -> $dest");
            }
        }
        return 0;
    }

    method cmd_export ( $session, @args ) {
        my $out_dest;
        my $pre = make_parser();
        $pre->getoptionsfromarray( \@args, 'outputdir|output|o=s' => \$out_dest );
        my %parsed  = parse_spec_opts( \@args );
        my $spec    = shift @args // die "Usage: xeno export [-o dest.tar.gz] <spec>\n";
        my $eff_ses = $self->_session_for( $session, $parsed{spec_opts} );
        if ( !defined $out_dest ) {
            my $info = $eff_ses->_make_resolver( $parsed{spec_opts}->%* )->info( $spec, $parsed{spec_opts}->%* );
            my $v    = $info->{version} // 'latest';
            ( my $sname = $spec ) =~ s{[^A-Za-z0-9._+-]}{_}g;
            $out_dest = "$sname-$v.tar.gz";
        }
        my $saved = $eff_ses->export_package( $spec, $out_dest, $parsed{spec_opts}->%* );
        $self->_out("Exported $spec to $saved");
        return 0;
    }

    method cmd_import ( $session, @args ) {
        my ( $in_src, $force, $pin ) = ( undef, false, true );
        my $pre = make_parser();
        $pre->getoptionsfromarray( \@args, 'inputdir|input|i=s' => \$in_src, 'force!' => \$force, 'pin!' => \$pin );
        $in_src //= shift @args // die "Usage: xeno import -i <bundle.tar.gz>\n";
        my $r = $session->import_package( $in_src, force => $force, pin => $pin );
        $self->_out( sprintf( 'Imported %s@%s (%s) -> %s', $r->name, $r->version // '?', substr( $r->digest // '', 0, 8 ), $r->prefix ) );
        return 0;
    }

    method cmd_list ( $session, @args ) {
        my $verbose = false;
        my $pre     = make_parser();
        $pre->getoptionsfromarray( \@args, 'verbose|v' => \$verbose );
        my %parsed = parse_spec_opts( \@args );
        my $flags  = $parsed{flags};
        $flags->{verbose} ||= $verbose;
        my $name  = shift @args;
        my @items = $session->list( defined($name) ? ( name => $name ) : () );

        if ( $flags->{json} ) {
            $self->_out( json_encode( [ map { $_->to_hash } @items ] ) );
            return 0;
        }
        for my $r (@items) {
            my $short = defined( $r->digest ) ? substr( $r->digest, 0, 8 ) : '-';
            my $line  = sprintf( '%-16s %-10s %-24s %s', $r->name, $r->version // '-', $r->abi_key // '-', $short );
            if ( $flags->{verbose} ) {
                my $opts = $r->options;
                my $ostr = join(
                    ',',
                    map {
                        my $v = $opts->{$_};
                        builtin::is_bool($v) ? ( $v ? "+$_" : "-$_" ) : "$_=$v"
                    } sort keys $opts->%*
                );
                $line .= " [$ostr]" if $ostr ne '';
            }
            $self->_out($line);
        }
        return 0;
    }

    method cmd_lock ( $session, @args ) {
        my ( $file, $merge ) = ( 'xeno.lock', false );
        my $parser = make_parser();
        $parser->getoptionsfromarray( \@args, 'file|f=s' => \$file, 'merge' => \$merge );
        my %parsed  = parse_spec_opts( \@args );
        my $eff_ses = $self->_session_for( $session, $parsed{spec_opts} );
        my %meta_ov;
        if ( !@args && -f $file ) {
            my $prev = Xeno::Lockfile->read_file($file);
            @args = map { $_->{spec} } $prev->requests;
        }
        if ( !@args ) {
            if ( my $mpath = Xeno::Meta->find_meta('.') ) {
                if ( my $meta = Xeno::Meta->from_file($mpath) ) {
                    my $resolved = $meta->resolve_specs( $eff_ses->target_abi, host_abi => $eff_ses->host_abi );
                    @args    = ( $resolved->{requires}->@*, $resolved->{requires_tool}->@* );
                    %meta_ov = _meta_overrides( $eff_ses, $meta, $resolved );
                }
            }
        }
        die "Usage: xeno lock [--file xeno.lock] [--merge] <spec>...\n" unless @args;
        my @specs    = apply_spec_overrides( \@args, $parsed{spec_opts} );
        my $resolver = $eff_ses->_make_resolver(%meta_ov);
        my $plan     = $resolver->plan(@specs);
        my $new_lock = Xeno::Lockfile->from_plan($plan);
        if ( $merge && -f $file ) {
            my $existing = Xeno::Lockfile->read_file($file);
            $new_lock = $existing->merge( $new_lock, overwrite => true );
        }
        $new_lock->write_file($file);
        if ( $parsed{flags}{json} ) {
            $self->_out( $new_lock->to_json );
        }
        else {
            $self->_out( sprintf( 'Wrote %s (%d locked package(s)).', $file, scalar( keys $new_lock->entries->%* ) ) );
        }
        return 0;
    }

    method cmd_test ( $session, @args ) {
        my %parsed  = parse_spec_opts( \@args );
        my $spec    = shift @args // die "Usage: xeno test [options] <spec>\n";
        my $eff_ses = $self->_session_for( $session, $parsed{spec_opts} );
        my $r       = $eff_ses->test( $spec, $parsed{spec_opts}->%* );
        $self->_out( sprintf( '[ok] %s@%s tested', $r->name, $r->version // '?' ) );
        return 0;
    }

    method cmd_update ( $session, @args ) {
        my @synced = $session->repo->update;
        $self->_out( "Updated " . scalar(@synced) . " repository(s)." );
        return 0;
    }

    method cmd_providers ( $session, @args ) {
        my ( $all, $target, $json );
        my $parser = Getopt::Long::Parser->new( config => [qw(no_auto_abbrev no_ignore_case)] );
        $parser->getoptionsfromarray( \@args, 'all|a' => \$all, 'target|t=s' => \$target, 'json' => \$json ) or return 2;
        my $eff_ses = defined $target ? $self->_session_for( $session, { target => $target } ) : $session;
        my @list    = $eff_ses->_make_resolver->list_providers( all => ( $all ? true : false ) );
        if ($json) {
            $self->_out( json_encode( \@list ) );
            return 0;
        }
        for my $p (@list) {
            my $status = !$p->{supported_on_os} ? 'unsupported-os' : ( $p->{available} ? 'available' : 'unavailable' );
            my $flags  = join( ', ', ( $p->{system_mutating} ? 'system-mutating' : 'sandbox' ), ( $p->{supports_cross} ? 'cross' : 'host-only' ) );
            $self->_out( sprintf( '%-10s %-15s (%s)', $p->{id}, $status, $flags ) );
        }
        return 0;
    }

    method cmd_add_repo ( $session, @args ) {
        my ( $name, $url, $branch ) = @args;
        die "Usage: xeno add-repo <name> <url> [branch]\n" unless defined $name && defined $url;
        $session->repo->add_repo( name => $name, url => $url, branch => $branch );
        $session->repo->save_repos;
        $self->_out("Added repository '$name'");
        return 0;
    }

    method cmd_list_repo ( $session, @args ) {
        my $json;
        my $pre = make_parser();
        $pre->getoptionsfromarray( \@args, 'json' => \$json );
        my @repos = $session->repo->list_repos;
        if ($json) {
            $self->_out( json_encode( \@repos ) );
            return 0;
        }
        for my $r (@repos) {
            $self->_out( sprintf( '%-12s %s', $r->{name}, $r->{url} // $r->{raw_url} // '-' ) );
        }
        return 0;
    }

    method cmd_rm_repo ( $session, @args ) {
        my $all = false;
        my $pre = make_parser();
        $pre->getoptionsfromarray( \@args, 'all' => \$all );
        if ($all) {
            for my $r ( $session->repo->list_repos ) {
                $session->repo->remove_repo( $r->{name} );
            }
            $session->repo->save_repos;
            $self->_out("Removed all repositories.");
            return 0;
        }
        my $name = shift @args // die "Usage: xeno rm-repo [--all] <name>\n";
        $session->repo->remove_repo($name);
        $session->repo->save_repos;
        $self->_out("Removed repository '$name'");
        return 0;
    }

    method cmd_update_repo ( $session, @args ) {
        my $name = shift @args;
        if ( defined $name ) {
            $session->repo->sync_repo( $name, update => true );
            $self->_out("Updated repository '$name'.");
        }
        else {
            $session->repo->update;
            $self->_out("Updated repositories.");
        }
        return 0;
    }

    method cmd_repo ( $session, @args ) {
        my $sub = shift @args // 'list';
        return $self->cmd_list_repo( $session, @args )   if $sub eq 'list';
        return $self->cmd_add_repo( $session, @args )    if $sub eq 'add';
        return $self->cmd_rm_repo( $session, @args )     if $sub eq 'remove' || $sub eq 'rm';
        return $self->cmd_update_repo( $session, @args ) if $sub eq 'sync'   || $sub eq 'update';
        die "Unknown repo action '$sub'\n";
    }

    method cmd_doctor ( $session, @args ) {
        my $json = false;
        my $pre  = make_parser();
        $pre->getoptionsfromarray( \@args, 'json' => \$json );
        require Xeno::Capabilities;
        my @checks;
        my @missing_keys;
        my sub add_check ( $cat, $name, $status, $detail ) {
            push @checks, { category => $cat, name => $name, status => $status, detail => $detail };
        }
        my $host_abi = $session->host_abi;
        my $perl_abi = $session->perl_abi;
        my $caps     = Xeno::Capabilities->new( host_abi => $host_abi );
        my $rep      = $caps->report;

        # Perl & ABI
        add_check( 'Perl', 'Perl Version', 'ok', sprintf( "v%vd ($^O)", $^V ) );
        add_check( 'ABI',  'Host ABI',     'ok', $host_abi->abi_key );
        add_check( 'ABI',  'Perl ABI',     'ok', $perl_abi->abi_key );

        # Compiler Toolchain
        my $cc  = $rep->{compilers}{c};
        my $cxx = $rep->{compilers}{cxx};
        if ( $cc->{available} ) {
            add_check( 'Compiler', 'C Compiler', 'ok', "$cc->{tool} ($cc->{via})" );
        }
        else {
            add_check( 'Compiler', 'C Compiler', 'warn', 'No working C compiler found' );
            push @missing_keys, 'c_compiler';
        }
        if ( $cxx->{available} ) {
            add_check( 'Compiler', 'C++ Compiler', 'ok', "$cxx->{tool} ($cxx->{via})" );
        }
        else {
            add_check( 'Compiler', 'C++ Compiler', 'warn', 'No working C++ compiler found' );
            push @missing_keys, 'cxx_compiler';
        }

        # Build & Package Tools on PATH
        for my $tool (qw[cmake ninja make meson sh cargo zig git tar 7z cpanm xrepo xmake pkgconfig]) {
            my $bin = $rep->{tools}{$tool};
            if ( defined $bin ) {
                add_check( 'Tools', $tool, 'ok', $bin );
            }
            else {
                my $st = ( $tool eq 'git' || $tool eq 'cmake' || $tool eq 'make' ) ? 'warn' : 'info';
                add_check( 'Tools', $tool, $st, 'not found on PATH' );
                push @missing_keys, $tool if $st eq 'warn';
            }
        }

        # Terminal & UX Engine
        add_check( 'Terminal', 'Interactive TTY', ( $ux->is_tty ? 'ok' : 'info' ), ( $ux->is_tty ? 'yes' : 'no' ) );
        add_check(
            'Terminal', 'Raw Mode FFI',
            ( $ux->supports_raw              ? 'ok'                             : 'info' ),
            ( Xeno::Util::is_windows_os($^O) ? 'backend: ' . $ux->win32_backend : ( $ux->supports_raw ? 'posix: active' : 'none' ) )
        );
        add_check( 'Terminal', 'Color Output',   ( $ux->no_color   ? 'info' : 'ok' ), ( $ux->no_color   ? 'disabled'       : 'enabled' ) );
        add_check( 'Terminal', 'Unicode Glyphs', ( $ux->ascii_mode ? 'info' : 'ok' ), ( $ux->ascii_mode ? 'ASCII fallback' : 'UTF-8' ) );

        # Network & Archive Fallbacks
        add_check(
            'Network',
            'IO::Socket::SSL',
            ( $rep->{network}{ssl} ? 'ok' : 'info' ),
            (
                $rep->{network}{ssl} ? 'available' :
                    ( defined $rep->{network}{fallback} ? "absent (fallback: $rep->{network}{fallback})" : 'absent (no CLI fallback found)' )
            )
        );

        # Store Integrity
        my $store     = $session->store;
        my @installed = $store->list_installed;
        my @broken    = grep { $_->{status} ne 'ok' } $store->scan_packages;
        add_check( 'Store', 'Store Location',     'ok', $store->root_dir );
        add_check( 'Store', 'Installed Packages', 'ok', scalar(@installed) . ' slot(s)' );
        if (@broken) {
            add_check( 'Store', 'Integrity', 'fail', scalar(@broken) . ' broken slot(s) found (run: xeno scan)' );
        }
        else {
            add_check( 'Store', 'Integrity', 'ok', 'all slots intact' );
        }
        my @hints = @missing_keys ? $caps->remediation_for(@missing_keys) : ();
        if ($json) {
            $self->_out( json_encode( { checks => \@checks, capabilities => $rep, hints => \@hints } ) );
            return ( grep { $_->{status} eq 'fail' } @checks ) ? 1 : 0;
        }
        $self->_out( $ux->bold('Xeno Doctor System Report:') );
        my $cur_cat = '';
        for my $c (@checks) {
            if ( $c->{category} ne $cur_cat ) {
                $cur_cat = $c->{category};
                $self->_out( "\n" . $ux->bold("[$cur_cat]") );
            }
            my $badge
                = $c->{status} eq 'ok' ? $ux->green( $ux->sym('pass_icon') ) :
                $c->{status} eq 'warn' ? $ux->yellow('[!] ') :
                $c->{status} eq 'fail' ? $ux->red( $ux->sym('fail_icon') . ' ' ) :
                $ux->gray('[-] ');
            $self->_out( sprintf( '  %s %-22s %s', $badge, $c->{name}, $ux->dim( $c->{detail} ) ) );
        }
        if (@hints) {
            $self->_out( "\n" . $ux->bold('[Hints]') );
            $self->_out( "  " . $_ ) for @hints;
        }
        my $has_fail = grep { $_->{status} eq 'fail' } @checks;
        my $has_warn = grep { $_->{status} eq 'warn' } @checks;
        $self->_out('');
        if ($has_fail) {
            $self->_out( $ux->red('Doctor found critical issues that require attention.') );
            return 1;
        }
        if ($has_warn) {
            $self->_out( $ux->yellow('Doctor found warnings (source builds may be limited; pure-Perl/prebuilt providers remain usable).') );
            return 0;
        }
        $self->_out( $ux->green('All systems operational. Environment is ready for sandboxed builds.') );
        return 0;
    }

    method cmd_new ( $session, @args ) {
        my ( $github, $kind, $driver, $version, $url, $sha256, $desc, $license, $out_file, $force );
        my $parser = make_parser();
        $parser->getoptionsfromarray(
            \@args,
            'github=s'  => \$github,
            'kind=s'    => \$kind,
            'driver=s'  => \$driver,
            'version=s' => \$version,
            'url=s'     => \$url,
            'sha256=s'  => \$sha256,
            'desc=s'    => \$desc,
            'license=s' => \$license,
            'out=s'     => \$out_file,
            'force!'    => \$force
        );
        my $name = shift @args // die "Usage: xeno new <pkg-name> [options]\n";
        $kind    //= 'library';
        $driver  //= ( defined $github ? 'cmake' : 'custom' );
        $version //= '1.0.0';
        if ( !defined $out_file ) {
            if ( -d './xenofilexenofiles' ) {
                my $shard = Xeno::Recipe->shard_for($name);
                $out_file = File::Spec->catfile( 'xenofiles', $shard, $name, 'xenofile.pl' );
            }
            else {
                $out_file = File::Spec->catfile( '.', "$name.pl" );
            }
        }
        if ( -f $out_file && !$force ) {
            die "Recipe file '$out_file' already exists. Pass --force to overwrite.\n";
        }
        my $code = "use File::Spec ();\nuse xenofile;\n\n";
        $code .= "name '$name';\n";
        $code .= "kind '$kind';\n"                                         if $kind ne 'library';
        $code .= "description '" . ( $desc =~ s/([\\'])/\\$1/gr ) . "';\n" if defined $desc;
        $code .= "license '$license';\n"                                   if defined $license;
        $code .= "github '$github';\n"                                     if defined $github;
        $code .= "driver '$driver';\n"                                     if defined $driver && $driver ne 'custom';
        $code .= "\n";

        if ( defined $url ) {
            my $sha_val = $sha256 // '0000000000000000000000000000000000000000000000000000000000000000';
            $code .= "add_version '$version' => {\n";
            $code .= "    url              => '$url',\n";
            $code .= "    sha256           => '$sha_val',\n";
            $code .= "    strip_components => 1,\n";
            $code .= "};\n\n";
        }
        elsif ( defined $github ) {
            $code .= "add_urls(\n";
            $code .= "    archive => 'https://github.com/$github/archive/refs/tags/v\$(version).tar.gz',\n";
            $code .= "    github  => 'https://github.com/$github.git',\n";
            $code .= ");\n\n";
            $code .= "add_version 'archive:$version' => '0000000000000000000000000000000000000000000000000000000000000000';\n";
            $code .= "add_version 'github:$version'  => 'v$version';\n\n";
        }
        else {
            $code .= "add_version '$version' => {};\n\n";
        }
        if ( $driver eq 'cmake' ) {
            $code .= "add_tool_deps 'cmake\@>=3.16';\n\n";
            $code .= "on_install sub (\$ctx) {\n";
            $code .= "    my \@configs = ( '-DBUILD_SHARED_LIBS=' . ( \$ctx->is_shared ? 'ON' : 'OFF' ) );\n";
            $code .= "    \$ctx->cmake_install( \\\@configs );\n";
            $code .= "};\n\n";
        }
        elsif ( $driver eq 'custom' ) {
            $code .= "on_install sub (\$ctx) {\n";
            $code .= "    # Build commands here, e.g.:\n";
            $code .= "    # \$ctx->run('make', '-j' . \$ctx->jobs);\n";
            $code .= "};\n\n";
        }
        $code .= "on_test sub (\$ctx) {\n";
        $code .= "    # Verification tests here, e.g.:\n";
        $code .= "    # my \$hdr = File::Spec->catfile( \$ctx->stage_dir, 'include', '$name.h' );\n";
        $code .= "    # die \"Missing $name.h\\n\" unless -f \$hdr;\n";
        $code .= "};\n";
        Xeno::Util::ensure_parent_dir($out_file);
        Xeno::Util::write_text( $out_file, $code );
        $self->_out( sprintf( "Created xenofile template for '%s' -> %s", $name, $out_file ) );
        return 0;
    }

    method cmd_shell ( $session, @args ) {
        my ( $shell, $bind_pkg );
        my $pre = make_parser();
        $pre->getoptionsfromarray( \@args, 'shell|s=s' => \$shell, 'bind|b=s' => \$bind_pkg ) or die "Invalid options for shell\n";
        unshift @args, split( /,/, $bind_pkg ) if defined $bind_pkg;
        my %parsed    = parse_spec_opts( \@args );
        my $spec_opts = $parsed{spec_opts};
        my $eff_ses   = $self->_session_for( $session, $spec_opts );
        if ( !@args ) {
            if ( my $mpath = Xeno::Meta->find_meta('.') ) {
                if ( my $meta = Xeno::Meta->from_file($mpath) ) {
                    my $resolved = $meta->resolve_specs( $eff_ses->target_abi, host_abi => $eff_ses->host_abi );
                    @args = ( $resolved->{requires}->@*, $resolved->{requires_tool}->@* );
                }
            }
        }
        die "Usage: xeno shell [--shell sh|pwsh|cmd] [options] <spec>...\n" unless @args;
        my ( undef, $merged ) = $eff_ses->env_for( \@args, $spec_opts->%* );
        my $sh_bin = $shell // (
            Xeno::Util::is_windows_os($^O) ? ( Xeno::Util::find_bin( 'pwsh', $^O ) // $ENV{COMSPEC} // 'cmd.exe' ) : ( $ENV{SHELL} // '/bin/sh' ) );
        local %ENV = ( $merged->%*, XENO_SHELL_ACTIVE => 1 );
        return $shell_runner->( $sh_bin, \%ENV ) if ref($shell_runner) eq 'CODE';
        my $rc = system($sh_bin);
        if ( $rc == -1 ) {
            $self->_err("Failed to launch shell '$sh_bin': $!");
            return 1;
        }
        return $rc >> 8;
    }

    method cmd_upgrade ( $session, @args ) {
        my ( $dry_run, $no_update, $force, $skip_test, $json ) = ( false, false, false, false, false );
        my $pre = make_parser();
        $pre->getoptionsfromarray(
            \@args,
            'dry-run|n' => \$dry_run,
            'no-update' => \$no_update,
            'force|f'   => \$force,
            'skip-test' => \$skip_test,
            'json'      => \$json
            ) or
            die "Invalid options for upgrade\n";
        my %parsed    = parse_spec_opts( \@args );
        my $spec_opts = $parsed{spec_opts};
        $dry_run   ||= $parsed{flags}{dry_run}   // false;
        $force     ||= $parsed{flags}{force}     // false;
        $skip_test ||= $parsed{flags}{skip_test} // false;
        $json      ||= $parsed{flags}{json}      // false;
        my $eff_ses = $self->_session_for( $session, $spec_opts );
        eval { $eff_ses->repo->update } if !$no_update && !$eff_ses->repo->offline;
        my @targets = @args;

        if ( !@targets ) {
            my $lib_ak = $eff_ses->target_abi->abi_key('library');
            my $bin_ak = $eff_ses->target_abi->abi_key('binary');
            my %seen_spec;
            for my $rt ( $eff_ses->store->list_roots ) {
                my $rak = $rt->{abi_key};
                next if defined $rak && $rak ne '' && $rak ne 'noarch' && $rak ne $lib_ak && $rak ne $bin_ak;
                my $sp = $rt->{spec} // $rt->{name} // next;
                next if $seen_spec{$sp}++;
                push @targets, $sp;
            }
        }
        if ( !@targets ) {
            $self->_out("No pinned packages to upgrade.");
            return 0;
        }
        my @specs    = apply_spec_overrides( \@targets, $spec_opts );
        my $resolver = $eff_ses->_make_resolver( $spec_opts->%*, no_system => true );
        my $plan     = $resolver->plan(@specs);
        my @upgraded;
        if ($dry_run) {
            for my $rk ( ( $plan->{roots} // [] )->@* ) {
                my $n      = $plan->{nodes}{$rk};
                my $status = ( $n->{action} eq 'build' || $n->{action} eq 'provider_install' ) ? 'upgrade' : 'up-to-date';
                push @upgraded, { name => $n->{name}, version => $n->{version}, status => $status };
                $self->_out( sprintf( '  %-12s %-20s %s', $status, $n->{name}, $n->{version} // 'latest' ) ) unless $json;
            }
            $self->_out( json_encode( \@upgraded ) ) if $json;
            return 0;
        }
        my $builder  = $eff_ses->_make_builder( $spec_opts->%* );
        my $built    = $builder->build_plan( $plan, pin_roots => true, force => $force, skip_test => $skip_test );
        my @receipts = map { $built->{receipts}{$_} } ( $plan->{roots} // [] )->@*;
        if ($json) {
            $self->_out( json_encode( [ map { $_->to_hash } @receipts ] ) );
        }
        else {
            for my $r (@receipts) {
                $self->_out( sprintf( 'Upgraded %s@%s -> %s', $r->name, $r->version // '?', $r->prefix // $r->source ) );
            }
        }
        return 0;
    }

    method cmd_cache ( $session, @args ) {
        my $sub = shift @args // die "Usage: xeno cache push <spec> [cache_dir]\n";
        if ( $sub eq 'push' ) {
            my %parsed = parse_spec_opts( \@args );
            my $spec   = shift @args // die "Usage: xeno cache push <spec> [cache_dir]\n";
            my $dest   = shift @args;
            my $eff    = $self->_session_for( $session, $parsed{spec_opts} );
            my $r      = scalar $eff->receipt( $spec, $parsed{spec_opts}->%* );
            my $saved  = $eff->store->push_cache( $r, $dest );
            $self->_out("Pushed $spec -> $saved");
            return 0;
        }
        die "Unknown cache action '$sub'\n";
    }
};
#
1;
