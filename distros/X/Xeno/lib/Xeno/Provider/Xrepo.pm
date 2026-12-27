use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Xrepo v0.0.3 : isa(Xeno::Provider) {
    use File::Basename qw[basename dirname];
    use File::Spec;
    use File::Temp;
    use Xeno::ABI;
    use Xeno::Provider;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Util;
    #
    field $xrepo_bin      : param : reader = undef;
    field $capture_run    : param = undef;
    field $bootstrap_cb   : param = undef;
    field $auto_bootstrap : param = false;
    field $_xmake_bin = undef;
    #
    my sub _find_xrepo_bins () {
        my $xrepo = Xeno::Util::find_in_env_path( 'xrepo', \%ENV, $^O );
        my $xmake = Xeno::Util::find_in_env_path( 'xmake', \%ENV, $^O );
        if ( !defined $xrepo && defined $xmake ) {
            my $dir = dirname($xmake);
            $xrepo = Xeno::Util::find_in_env_path( 'xrepo', { PATH => $dir }, $^O );
        }
        return ( $xrepo, $xmake );
    }
    my sub _is_mingw_root ($dir) {
        return false unless defined $dir && $dir ne '' && -d $dir;
        return -f File::Spec->catfile( $dir, 'bin', 'gcc.exe' ) ||
            -f File::Spec->catfile( $dir, 'bin', 'x86_64-w64-mingw32-gcc.exe' ) ||
            -f File::Spec->catfile( $dir, 'bin', 'i686-w64-mingw32-gcc.exe' );
    }
    my sub _detect_mingw_sdk () {
        for my $env_dir ( grep { defined && $_ ne '' } $ENV{MINGW_PREFIX} ) {
            if ( _is_mingw_root($env_dir) ) {
                ( my $clean = $env_dir ) =~ s{\\}{/}g;
                return $clean;
            }
        }
        for my $bin (qw[x86_64-w64-mingw32-gcc i686-w64-mingw32-gcc gcc]) {
            if ( my $found = Xeno::Util::find_bin( $bin, $^O ) ) {
                my $root = dirname( dirname($found) );
                if (
                    _is_mingw_root($root) &&
                    ( -d File::Spec->catdir( $root, 'x86_64-w64-mingw32' ) ||
                        -d File::Spec->catdir( $root, 'i686-w64-mingw32' ) ||
                        $found =~ /strawberry|mingw|msys/i )
                ) {
                    ( my $clean = $root ) =~ s{\\}{/}g;
                    return $clean;
                }
            }
        }
        my $straw_c = File::Spec->catdir( dirname( dirname( dirname($^X) ) ), 'c' );
        if ( _is_mingw_root($straw_c) ) {
            ( my $clean = $straw_c ) =~ s{\\}{/}g;
            return $clean;
        }
        return undef;
    }
    my sub _mingw_path_env (@args) {
        return () unless Xeno::Util::is_windows_os($^O);
        my $has_mingw_plat = false;
        for my $i ( 0 .. $#args ) {
            if ( $args[$i] eq '-p' && $i + 1 <= $#args && $args[ $i + 1 ] eq 'mingw' ) {
                $has_mingw_plat = true;
                last;
            }
        }
        return () unless $has_mingw_plat;
        my $sdk = _detect_mingw_sdk() // return ();
        my $bin_dir;
        if ( $sdk =~ /mingw/i ) {
            $bin_dir = File::Spec->catdir( $sdk, 'bin' );
        }
        else {
            my $cache = Xeno::Util::default_cache_dir();
            Xeno::Util::ensure_dir($cache);
            my $junc = File::Spec->catdir( $cache, 'mingw64' );
            if ( !-d File::Spec->catdir( $junc, 'bin' ) ) {
                ( my $wl = $junc ) =~ s{/}{\\}g;
                ( my $wt = $sdk )  =~ s{/}{\\}g;
                system("cmd /c mklink /J \"$wl\" \"$wt\" >NUL 2>&1");
            }
            $bin_dir = -d File::Spec->catdir( $junc, 'bin' ) ? File::Spec->catdir( $junc, 'bin' ) : File::Spec->catdir( $sdk, 'bin' );
        }
        ( my $win_bin = $bin_dir ) =~ s{/}{\\}g;
        my @cur = defined( $ENV{PATH} ) && $ENV{PATH} ne '' ? split( /;/, $ENV{PATH} ) : ();
        return ( PATH => join( ';', Xeno::Util::dedup_first( $win_bin, @cur ) ) );
    }
    ADJUST {
        if ( !defined $xrepo_bin ) {
            my ( $xr, $xm ) = _find_xrepo_bins();
            $xrepo_bin  = $xr // $xm;
            $_xmake_bin = $xm;
        }
        elsif ( basename($xrepo_bin) =~ /\Axmake(?:\.exe)?\z/i ) {
            $_xmake_bin = $xrepo_bin;
        }
    }
    method id ()                 {'xrepo'}
    method supports_cross ()     {true}
    method is_system_mutating () {false}

    method available () {
        return eval { defined $self->ensure_xrepo } ? true : false;
    }

    method ensure_xrepo (%opts) {
        if ( defined $xrepo_bin && $xrepo_bin ne '' ) {
            if ( -e $xrepo_bin || ref( $self->cmd_runner ) eq 'CODE' || ref($capture_run) eq 'CODE' ) {
                if ( basename($xrepo_bin) =~ /\Axmake(?:\.exe)?\z/i ) {
                    $_xmake_bin //= $xrepo_bin;
                }
                return $xrepo_bin;
            }
        }
        my ( $xr, $xm ) = _find_xrepo_bins();
        $xrepo_bin //= $self->_find_bin_in_store('xrepo');
        my $store_xm = $self->_find_bin_in_store('xmake');
        $xrepo_bin //= $store_xm;
        $_xmake_bin //= $store_xm if defined $store_xm;
        return $xrepo_bin if defined $xrepo_bin;
        if ( ( $opts{bootstrap} // $auto_bootstrap ) && defined $bootstrap_cb ) {
            $self->_find_bin_in_store('xrepo') // $self->_find_bin_in_store('xmake');
            my $boot_receipt = $bootstrap_cb->();
            if ( $boot_receipt isa Xeno::Receipt ) {
                for my $bdir ( $boot_receipt->bin_dirs ) {
                    my $cand = Xeno::Util::find_in_env_path( 'xrepo', { PATH => $bdir }, $^O )
                        // Xeno::Util::find_in_env_path( 'xmake', { PATH => $bdir }, $^O );
                    if ( defined $cand ) {
                        $xrepo_bin  = $cand;
                        $_xmake_bin = $cand if basename($cand) =~ /\Axmake(?:\.exe)?\z/i;
                        return $xrepo_bin;
                    }
                }
            }
        }
        die "xrepo executable not found on PATH (install xmake or run 'xeno install xmake')\n";
    }

    method _xrepo_cmd (@args) {
        my $bin    = $self->ensure_xrepo;
        my $mocked = ( ref( $self->cmd_runner ) eq 'CODE' || ref($capture_run) eq 'CODE' );
        if ( !$mocked ) {
            if ( Xeno::Util::is_windows_os($^O) && @args && $args[0] eq 'install' ) {
                my ( $mingw_idx, $has_mingw_flag );
                for my $i ( 0 .. $#args ) {
                    $has_mingw_flag = true   if $args[$i] =~ /\A--mingw(?:=|\z)/;
                    $mingw_idx      = $i + 1 if $args[$i] eq '-p' && $i + 1 <= $#args && $args[ $i + 1 ] eq 'mingw';
                }
                if ( defined($mingw_idx) && !$has_mingw_flag ) {
                    if ( defined( my $sdk = _detect_mingw_sdk() ) ) {
                        splice @args, $mingw_idx + 1, 0, "--mingw=$sdk";
                    }
                }
            }
            if ( basename($bin) =~ /\Axmake(?:\.exe)?\z/i ) {
                return ( $bin, 'lua', 'private.xrepo', @args );
            }
            if ( Xeno::Util::is_windows_os($^O) && $bin =~ /\.(?:bat|cmd)\z/i && defined $_xmake_bin && -e $_xmake_bin ) {
                return ( $_xmake_bin, 'lua', 'private.xrepo', @args );
            }
        }
        return ( $bin, @args );
    }

    method format_pkg_arg ($spec) {
        my $s = $spec isa Xeno::Spec ? $spec : Xeno::Spec->parse($spec);
        return $s->name unless $s->has_version;
        return $s->name . ' ' . $s->version_string;
    }

    method build_cli_args ( $spec, $abi, %opts ) {
        my $s    = $spec isa Xeno::Spec ? $spec : Xeno::Spec->parse($spec);
        my $a    = $abi isa Xeno::ABI   ? $abi  : Xeno::ABI->parse($abi);
        my $pkg  = $self->format_pkg_arg($s);
        my $opts = $s->options;
        my $mode = lc( delete $opts->{mode} // 'release' );
        $mode = 'release' unless $mode eq 'debug' || $mode eq 'release';
        my $shared_opt = delete $opts->{shared};
        delete $opts->{system};
        my $kind_flag = ( $a->is_static || ( defined $shared_opt && !$shared_opt ) ) ? 'static' : 'shared';
        my @args      = ( '-p', $a->xrepo_plat, '-a', $a->xrepo_arch, '-m', $mode );
        push @args, ( '-k', $kind_flag ) unless $opts{omit_kind};

        if (%$opts) {
            my @pairs;
            for my $k ( sort keys %$opts ) {
                my $v = $opts->{$k};
                push @pairs, "$k=" . ( builtin::is_bool($v) ? ( $v ? 'y' : 'n' ) : "$v" );
            }
            push @args, '--configs=' . join ',', @pairs;
        }
        push @args, $pkg;
        return @args;
    }

    method _run_xrepo (@args) {
        local %ENV = ( %ENV, NO_COLOR => 1, XMAKE_COLORTERM => 'nocolor', _mingw_path_env(@args) );
        my @cmd = $self->_xrepo_cmd(@args);
        return $self->cmd_runner->( \@cmd ) if ref $self->cmd_runner eq 'CODE';
        local %ENV = ( %ENV, NO_COLOR => 1, XMAKE_COLORTERM => 'nocolor' );
        my $rc = system(@cmd);
        die "Failed to execute '$cmd[0]': $!\n" if $rc == -1;
        die "xrepo command failed (exit " . ( $rc >> 8 ) . "): @cmd\n" unless $rc == 0;
        return true;
    }
    my $XREPO_TMP_SEQ = 0;

    method _capture_xrepo (@args) {
        local %ENV = ( %ENV, NO_COLOR => 1, XMAKE_COLORTERM => 'nocolor', _mingw_path_env(@args) );
        my @cmd = $self->_xrepo_cmd(@args);
        if ( ref($capture_run) eq 'CODE' ) {
            my $out = $capture_run->( \@cmd );
            $out =~ s/\e\[[0-9;]*[A-Za-z]//g if defined $out;
            return $out;
        }
        my $tmp_log = File::Spec->catfile( File::Spec->tmpdir, "xeno_xrepo_$$.tmp." . ( ++$XREPO_TMP_SEQ ) . ".log" );
        open my $old_err, '>&', \*STDERR;
        open STDERR,      '>',  $tmp_log;
        local %ENV = ( %ENV, NO_COLOR => 1, XMAKE_COLORTERM => 'nocolor' );
        my $ok = open my $fh, '-|', @cmd;
        open STDERR, '>&', $old_err if $old_err;
        close $old_err if $old_err;

        if ( !$ok ) {
            my $err_txt = -f $tmp_log ? eval { Xeno::Util::read_text($tmp_log) } // '' : '';
            unlink $tmp_log if -f $tmp_log;
            die "Failed to spawn '@cmd': $! $err_txt\n";
        }
        local $/;
        my $out = <$fh> // '';
        close $fh;
        my $status  = $?;
        my $err_txt = -f $tmp_log ? eval { Xeno::Util::read_text($tmp_log) } // '' : '';
        unlink $tmp_log if -f $tmp_log;
        $out     =~ s/\e\[[0-9;]*[A-Za-z]//g;
        $err_txt =~ s/\e\[[0-9;]*[A-Za-z]//g;

        if ( $status != 0 ) {
            my $detail = $err_txt =~ /\S/ ? $err_txt : $out;
            chomp $detail;
            die "xrepo command failed (exit " . ( $status >> 8 ) . "): @cmd" . ( $detail ne '' ? "\n$detail" : '' ) . "\n";
        }
        return $out;
    }

    method info ( $spec, %opts ) {
        my $s   = $spec isa Xeno::Spec ? $spec : Xeno::Spec->parse($spec);
        my $abi = $opts{abi} // Xeno::ABI->host_abi;
        my $a   = $abi isa Xeno::ABI ? $abi : Xeno::ABI->parse($abi);
        my $bin = eval { $self->ensure_xrepo };
        return undef unless defined $bin;
        my $explicit_linkage = defined( $s->option('shared') ) || $a->is_static;
        my @attempts         = (
            ( $explicit_linkage ? [ $self->build_cli_args( $s, $a ) ] : () ),
            [ $self->build_cli_args( $s, $a, omit_kind => true ) ],
            [ $self->format_pkg_arg($s) ]
        );
        my ( $out, $last_err );

        for my $args_ref (@attempts) {
            my $ok = eval {
                $out = $self->_capture_xrepo( 'info', @$args_ref );
                1;
            };
            last if $ok && defined($out) && $out =~ /\S/;
            $last_err = $@;
            $out      = undef;
        }
        if ( !defined($out) || $out !~ /\S/ ) {

            # If xrepo explicitly reported the package is unsupported on this platform, do not pretend it exists
            return undef if defined($last_err) && $last_err =~ /unsupported on/i;

            # Fallback to `xrepo search` if `xrepo info` failed (e.g. missing C/C++ toolchain on host)
            my @hits = $self->search( $s->name );
            my ($exact) = grep { lc( $_->{name} ) eq lc( $s->name ) } @hits;
            if ( defined $exact ) {
                my $ver = $exact->{version};
                return undef if defined($ver) && $s->has_version && !$s->matches_version($ver);
                my $kind = $s->options->{kind} // 'library';
                return Xeno::Receipt->new(
                    name        => $s->name,
                    version     => $ver,
                    kind        => $kind,
                    source      => 'sandbox',
                    provider    => 'xrepo',
                    abi_key     => $a->abi_key($kind),
                    description => $exact->{description},
                    options     => $s->options
                );
            }
            return undef;
        }
        my ($ver)  = $out =~ /^\s*(?:->\s*)?version\s*:\s*(\S+)/mi;
        my ($url)  = $out =~ /^\s*(?:->\s*)?homepage\s*:\s*(\S+)/mi;
        my ($desc) = $out =~ /^\s*(?:->\s*)?description\s*:\s*(.+)/mi;
        my ($lic)  = $out =~ /^\s*(?:->\s*)?license\s*:\s*(\S+)/mi;
        if ( !defined $ver && $out =~ /^\s*(?:->\s*)?versions\s*:\s*(.+)/mi ) {
            my @vers = split /[\s,]+/, $1;
            my @ok   = grep {
                $_ ne '' &&
                    ( !$s->has_version || eval { $s->matches_version($_) } )
            } @vers;
            $ver = $ok[0] if @ok;
        }
        return undef unless defined $ver;
        if ( $s->has_version && !$s->matches_version($ver) ) {
            return undef;
        }
        my $kind = $s->options->{kind} // 'library';
        $kind = 'header_only' if $out =~ /headeronly\s*:\s*true/i;
        return Xeno::Receipt->new(
            name        => $s->name,
            version     => $ver,
            kind        => $kind,
            source      => 'sandbox',
            provider    => 'xrepo',
            abi_key     => $a->abi_key($kind),
            description => $desc,
            homepage    => $url,
            license     => $lic,
            options     => $s->options
        );
    }

    method search ( $query, %opts ) {
        my $bin = eval { $self->ensure_xrepo };
        return () unless defined $bin;
        ( my $q = $query // '' ) =~ s/[*?]//g;
        my $out;
        my $ok = eval {
            $out = $self->_capture_xrepo( 'search', $q );
            1;
        };
        return () if !$ok || !defined($out) || $out !~ /\S/;
        my @hits;
        for my $line ( split /\r?\n/, $out ) {
            if ( $line =~ /^\s*->\s*([^\s:]+?)-([0-9A-Za-z._+v-]+):\s*(.+?)(?:\s*\(in\s+([^)]+)\))?\s*\z/ ) {
                push @hits, { name => $1, version => $2, description => $3, provider => 'xrepo', repo => $4 // 'xmake-repo' };
            }
        }
        return @hits;
    }
    my sub as_list ($v) {
        return () unless defined $v;
        return $v->@* if ref($v) eq 'ARRAY';
        return ()     if ref($v);
        return ($v);
    }

    method parse_fetch_json ( $json_str, $spec, $abi ) {
        my $s = $spec isa Xeno::Spec ? $spec : Xeno::Spec->parse($spec);
        my $a = $abi isa Xeno::ABI   ? $abi  : Xeno::ABI->parse($abi);
        if ( defined $json_str && $json_str !~ /\A\s*[\[\{]/ ) {
            $json_str =~ s/\A.*?(?=^[ \t]*[\[\{])//ms;
        }
        my $data  = Xeno::Util::decode_json( $json_str, utf8 => false );
        my $entry = ref($data) eq 'ARRAY' ? $data->[0] : ref($data) eq 'HASH' ? $data : die "Unexpected JSON structure from xrepo fetch\n";
        die "xrepo fetch returned no package entries for '" . $s->name . "'\n" unless ref($entry) eq 'HASH';
        my @inc   = Xeno::Util::dedup_first( as_list( $entry->{includedirs} ), as_list( $entry->{sysincludedirs} ) );
        my @ldirs = Xeno::Util::dedup_first( as_list( $entry->{linkdirs} ) );
        my @libs  = Xeno::Util::dedup_last( as_list( $entry->{links} ), as_list( $entry->{syslinks} ) );
        my @cf    = Xeno::Util::dedup_first( as_list( $entry->{cflags} ),  as_list( $entry->{cxxflags} ) );
        my @ldf   = Xeno::Util::dedup_first( as_list( $entry->{ldflags} ), as_list( $entry->{shflags} ) );
        my @defs  = Xeno::Util::dedup_first( as_list( $entry->{defines} ) );
        my @fws   = Xeno::Util::dedup_first( as_list( $entry->{frameworks} ) );
        my ( @shared_runtime, @shared_implibs, @static );
        my @bin_dirs = as_list( $entry->{bindirs} );

        for my $lf ( as_list( $entry->{libfiles} ) ) {
            if ( $lf =~ /\.(?:so(?:\.\d+)*|dylib|dll)\z/i ) {
                push @shared_runtime, $lf;
            }
            elsif ( $lf =~ /\.dll\.a\z/i ) {
                push @shared_implibs, $lf;
            }
            elsif ( $lf =~ /\.(?:a|lib)\z/i ) {
                push @static, $lf;
            }
        }
        my $install_dir = $entry->{installdir} // ( ref( $entry->{artifacts} ) eq 'HASH' ? $entry->{artifacts}{installdir} : undef );
        if ( defined $install_dir && $install_dir ne '' ) {
            my $bdir = File::Spec->catdir( $install_dir, 'bin' );
            if ( -d $bdir ) {
                push @bin_dirs, $bdir;
            }
        }
        for my $bdir (@bin_dirs) {
            next unless -d $bdir && !@shared_runtime;
            if ( opendir( my $dh, $bdir ) ) {
                for my $f ( sort readdir($dh) ) {
                    next unless $f =~ /\.dll\z/i;
                    my $full = File::Spec->catfile( $bdir, $f );
                    push @shared_runtime, $full if -f $full;
                }
                closedir($dh);
            }
        }
        @bin_dirs = Xeno::Util::dedup_first(@bin_dirs);
        if ( ( !defined($install_dir) || $install_dir eq '' ) && @bin_dirs && $bin_dirs[0] =~ m{[/\\]bin\z}i ) {
            $install_dir = dirname( $bin_dirs[0] );
        }
        my @shared = @shared_runtime ? @shared_runtime : @shared_implibs;
        my $kind
            = ( !@libs && !@shared && !@static && !@inc && @bin_dirs ) ? 'binary' :
            ( !@libs && !@shared && !@static && @inc ) ? 'header_only' :
            'library';
        return Xeno::Receipt->new(
            name         => $s->name,
            version      => $entry->{version},
            kind         => $kind,
            source       => 'sandbox',
            provider     => 'xrepo',
            abi_key      => $a->abi_key($kind),
            prefix       => $install_dir,
            bin_dirs     => \@bin_dirs,
            include_dirs => \@inc,
            lib_dirs     => \@ldirs,
            cflags       => \@cf,
            defines      => \@defs,
            ldflags      => \@ldf,
            frameworks   => \@fws,
            libs         => \@libs,
            shared_libs  => [ Xeno::Util::dedup_first(@shared) ],
            static_libs  => [ Xeno::Util::dedup_last(@static) ],
            options      => $s->options
        );
    }

    method install_and_fetch ( $spec, $abi ) {
        my $a        = $abi isa Xeno::ABI ? $abi : Xeno::ABI->parse($abi);
        my @cli_args = $self->build_cli_args( $spec, $a );
        my $ok       = eval { $self->_run_xrepo( 'install', '-y', @cli_args ); 1 };
        if ( !$ok ) {
            my $err = $@;
            if ( $a->is_mingw && $err =~ /Mingw SDK|toolchain not found/i ) {
                my $info = eval { $self->info( $spec, abi => $a ) };
                if ( defined($info) && $info->kind =~ /\A(?:binary|toolchain|header_only)\z/ ) {
                    my $win_abi  = $a->with( libc => 'msvc', cxx_stdlib => 'msvc' );
                    my @win_args = $self->build_cli_args( $spec, $win_abi );
                    if ( eval { $self->_run_xrepo( 'install', '-y', @win_args ); 1 } ) {
                        my $json = $self->_capture_xrepo( 'fetch', '--json', @win_args );
                        return $self->parse_fetch_json( $json, $spec, $a );
                    }
                }
            }
            die $err;
        }
        my $json = $self->_capture_xrepo( 'fetch', '--json', @cli_args );
        return $self->parse_fetch_json( $json, $spec, $a );
    }

    method install ( $spec, %opts ) {
        my $abi = $opts{abi} // Xeno::ABI->host_abi;
        return $self->install_and_fetch( $spec, $abi );
    }
};
#
1;
