use v5.40;
use experimental qw[class builtin];
#
class Xeno::Probe v0.0.3 {
    use File::Basename qw[basename dirname];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Util;
    use Xeno::Version;
    use Xeno::Version::Constraint;
    #
    field $target_abi        : param : reader = undef;
    field $host_abi          : param : reader = undef;
    field $pkgconfig_dirs    : param = undef;
    field $cmake_dirs        : param = undef;
    field $include_dirs      : param = undef;
    field $lib_dirs          : param = undef;
    field $bin_dirs          : param = undef;
    field $run_version_probe : param = true;
    #
    ADJUST {
        $host_abi   //= Xeno::ABI->host_abi;
        $target_abi //= $host_abi;
        die "Probe 'target_abi' must be a Xeno::ABI\n" unless $target_abi isa Xeno::ABI;
        die "Probe 'host_abi' must be a Xeno::ABI\n"   unless $host_abi isa Xeno::ABI;
    }
    #
    my sub can_probe_target ( $abi, $host ) {
        return true if defined $abi->sysroot && $abi->sysroot ne '';
        return !$abi->is_cross($host);
    }
    my sub split_shell_words ($str) {
        return () unless defined $str && $str =~ /\S/;
        my @tokens;
        my $cur   = '';
        my $quote = undef;
        my $has   = false;
        my $len   = length($str);
        for ( my $i = 0; $i < $len; $i++ ) {
            my $ch = substr( $str, $i, 1 );
            if ( defined $quote ) {
                if ( $ch eq '\\' && $quote eq '"' && $i + 1 < $len ) {
                    $cur .= substr( $str, ++$i, 1 );
                    $has = true;
                    next;
                }
                if ( $ch eq $quote ) {
                    $quote = undef;
                    next;
                }
                $cur .= $ch;
                $has = true;
            }
            elsif ( $ch eq '"' || $ch eq "'" ) {
                $quote = $ch;
                $has   = true;
            }
            elsif ( $ch eq '\\' && $i + 1 < $len && substr( $str, $i + 1, 1 ) =~ /[\s"'\\#]/ ) {
                $cur .= substr( $str, ++$i, 1 );
                $has = true;
            }
            elsif ( $ch =~ /\s/ ) {
                if ($has) {
                    push @tokens, $cur;
                    $cur = '';
                    $has = false;
                }
            }
            else {
                $cur .= $ch;
                $has = true;
            }
        }
        push @tokens, $cur if $has;
        return @tokens;
    }
    my sub apply_sysroot ( $path, $sysroot ) {
        return $path unless defined $sysroot && $sysroot ne '' && defined $path && $path ne '';
        return $path unless $path =~ m{\A/};
        ( my $sr = $sysroot ) =~ s{[\\/]+\z}{};
        return $path if $path eq $sr || $path =~ m{\A\Q$sr\E[\\/]};
        return $sr . $path;
    }

    method _default_root () {
        return $target_abi->sysroot       if defined $target_abi->sysroot && $target_abi->sysroot ne '';
        return $target_abi->termux_prefix if $target_abi->is_termux;
        return '';
    }

    method _linux_multiarch_tuples () {
        return () unless $target_abi->os eq 'linux';
        my $gnu_arch = ( split /-/, $target_abi->gnu_triple )[0];
        my @tuples   = ( "$gnu_arch-linux-" . $target_abi->libc );
        push @tuples, 'arm-linux-gnueabihf', 'arm-linux-gnueabi' if $target_abi->arch eq 'a32' && $target_abi->libc eq 'gnu';
        return Xeno::Util::dedup_first(@tuples);
    }

    method _pkgconfig_search_dirs () {
        return $pkgconfig_dirs->@* if defined $pkgconfig_dirs;
        my @dirs;
        my $is_cross = $target_abi->is_cross($host_abi);
        my $sysroot  = $target_abi->sysroot;
        if ( !$is_cross ) {
            my $sep = $target_abi->is_windows ? ';' : ':';
            for my $env_var (qw[PKG_CONFIG_PATH PKG_CONFIG_LIBDIR]) {
                next unless defined $ENV{$env_var} && $ENV{$env_var} ne '';
                push @dirs, grep { $_ ne '' } split /\Q$sep\E/, $ENV{$env_var};
            }
        }
        if ( $target_abi->is_termux && !$is_cross ) {
            my $tp = $target_abi->termux_prefix;
            push @dirs, File::Spec->catdir( $tp, 'lib', 'pkgconfig' ), File::Spec->catdir( $tp, 'share', 'pkgconfig' );
        }
        elsif ( $target_abi->is_apple && !$is_cross ) {
            push @dirs, '/opt/homebrew/lib/pkgconfig', '/opt/homebrew/share/pkgconfig', '/usr/local/lib/pkgconfig', '/usr/local/share/pkgconfig';
        }
        elsif ( !$target_abi->is_windows || defined $sysroot ) {
            my $root     = $self->_default_root;
            my $gnu_arch = ( split /-/, $target_abi->gnu_triple )[0];
            my @multis   = $self->_linux_multiarch_tuples;
            push @dirs, ( map {"$root/usr/local/lib/$_/pkgconfig"} @multis ), "$root/usr/local/lib/pkgconfig", "$root/usr/local/share/pkgconfig",
                ( map {"$root/usr/lib/$_/pkgconfig"} @multis ), "$root/usr/lib64/pkgconfig", "$root/usr/lib/pkgconfig", "$root/usr/share/pkgconfig";
            push @dirs, "$root/usr/X11R7/lib/pkgconfig",    "$root/usr/X11R7/share/pkgconfig" if $target_abi->os eq 'netbsd';
            push @dirs, "$root/usr/X11R6/lib/pkgconfig",    "$root/usr/X11R6/share/pkgconfig" if $target_abi->os eq 'openbsd';
            push @dirs, "$root/usr/local/lib/64/pkgconfig", "$root/usr/lib/64/pkgconfig"      if $target_abi->is_sunos;
        }
        elsif ( $target_abi->is_mingw && defined $ENV{MINGW_PREFIX} && $ENV{MINGW_PREFIX} ne '' ) {
            push @dirs, File::Spec->catdir( $ENV{MINGW_PREFIX}, 'lib', 'pkgconfig' ), File::Spec->catdir( $ENV{MINGW_PREFIX}, 'share', 'pkgconfig' );
        }
        return Xeno::Util::dedup_first(@dirs);
    }

    method _include_search_dirs () {
        return $include_dirs->@* if defined $include_dirs;
        my @dirs;
        if ( $target_abi->is_termux && !$target_abi->is_cross($host_abi) ) {
            push @dirs, File::Spec->catdir( $target_abi->termux_prefix, 'include' );
        }
        elsif ( !$target_abi->is_windows || defined $target_abi->sysroot ) {
            my $root = $self->_default_root;
            push @dirs, "$root/usr/local/include", "$root/usr/include";
            push @dirs, "$root/usr/X11R7/include" if $target_abi->os eq 'netbsd';
            push @dirs, "$root/usr/X11R6/include" if $target_abi->os eq 'openbsd';
            push @dirs, '/opt/homebrew/include'   if $target_abi->is_apple && !$target_abi->is_cross($host_abi);
        }
        elsif ( $target_abi->is_mingw && defined $ENV{MINGW_PREFIX} && $ENV{MINGW_PREFIX} ne '' ) {
            push @dirs, File::Spec->catdir( $ENV{MINGW_PREFIX}, 'include' );
        }
        return Xeno::Util::dedup_first(@dirs);
    }

    method _lib_search_dirs () {
        return $lib_dirs->@* if defined $lib_dirs;
        my @dirs;
        if ( $target_abi->is_termux && !$target_abi->is_cross($host_abi) ) {
            push @dirs, File::Spec->catdir( $target_abi->termux_prefix, 'lib' );
        }
        elsif ( !$target_abi->is_windows || defined $target_abi->sysroot ) {
            my $root     = $self->_default_root;
            my $gnu_arch = ( split /-/, $target_abi->gnu_triple )[0];
            my @multis   = $self->_linux_multiarch_tuples;
            push @dirs, ( map {"$root/usr/local/lib/$_"} @multis ), "$root/usr/local/lib", ( map {"$root/usr/lib/$_"} @multis ), "$root/usr/lib64",
                "$root/usr/lib";
            push @dirs, "$root/usr/X11R7/lib" if $target_abi->os eq 'netbsd';
            push @dirs, "$root/usr/X11R6/lib" if $target_abi->os eq 'openbsd';
            push @dirs, '/opt/homebrew/lib'   if $target_abi->is_apple && !$target_abi->is_cross($host_abi);
        }
        elsif ( $target_abi->is_mingw && defined $ENV{MINGW_PREFIX} && $ENV{MINGW_PREFIX} ne '' ) {
            push @dirs, File::Spec->catdir( $ENV{MINGW_PREFIX}, 'lib' );
        }
        return Xeno::Util::dedup_first(@dirs);
    }

    method _bin_search_dirs () {
        return $bin_dirs->@* if defined $bin_dirs;
        my @dirs;
        if ( defined $target_abi->sysroot && $target_abi->sysroot ne '' ) {
            my $root = $target_abi->sysroot;
            $root =~ s{[\\/]+\z}{};
            push @dirs, "$root/usr/local/bin", "$root/usr/bin", "$root/bin";
            return Xeno::Util::dedup_first(@dirs);
        }
        my $sep = $host_abi->is_windows ? ';' : ':';
        push @dirs, grep { $_ ne '' } split /\Q$sep\E/, ( $ENV{PATH} // '' );
        if ( $target_abi->is_termux ) {
            push @dirs, File::Spec->catdir( $target_abi->termux_prefix, 'bin' );
        }
        return Xeno::Util::dedup_first(@dirs);
    }

    method _cmake_search_dirs () {
        return $cmake_dirs->@* if defined $cmake_dirs;
        my @dirs;
        if ( !$target_abi->is_cross($host_abi) && defined $ENV{CMAKE_PREFIX_PATH} && $ENV{CMAKE_PREFIX_PATH} ne '' ) {
            my $sep = $target_abi->is_windows ? ';' : ':';
            push @dirs, grep { $_ ne '' } split /\Q$sep\E/, $ENV{CMAKE_PREFIX_PATH};
        }
        for my $ldir ( $self->_lib_search_dirs ) {
            push @dirs, File::Spec->catdir( $ldir, 'cmake' );
        }
        my $root = $self->_default_root;
        if ( !$target_abi->is_windows || defined $target_abi->sysroot ) {
            push @dirs, "$root/usr/local/share/cmake", "$root/usr/share/cmake";
        }
        return Xeno::Util::dedup_first(@dirs);
    }

    method _discover_lib_files ( $lib_names, $dirs ) {
        my ( @shared, @static );
        my @names = map { my $n = $_; $n =~ s/\A-l//; $n } @$lib_names;
        for my $name (@names) {
            next if $name =~ m{[\\/]} || $name =~ /\A-/;
            my ( $found_shared, $found_static );
            for my $d (@$dirs) {
                next unless -d $d;
                if ( !$found_shared ) {
                    my $is_cyg = ( $target_abi->os eq 'cygwin' || $target_abi->os eq 'msys' );
                    my @cand_shared
                        = $target_abi->is_windows ? ( "$name.dll", "lib$name.dll", "lib$name.dll.a" ) :
                        $is_cyg                   ? ( "cyg$name.dll", "lib$name.dll", "lib$name.dll.a" ) :
                        $target_abi->is_apple     ? ("lib$name.dylib") :
                        ("lib$name.so");
                    for my $f (@cand_shared) {
                        my $p = File::Spec->catfile( $d, $f );
                        if ( -f $p ) {
                            $found_shared = $p;
                            last;
                        }
                    }
                    if ( !$found_shared && !$target_abi->is_windows && opendir( my $dh, $d ) ) {
                        my $pat
                            = $is_cyg             ? qr/\A(?:cyg|lib)\Q$name\E-\d+\.dll\z/i :
                            $target_abi->is_apple ? qr/\Alib\Q$name\E\..*\.dylib\z/ :
                            qr/\Alib\Q$name\E\.so\.\d/;
                        my ($ver_hit) = sort grep { /$pat/ && -e File::Spec->catfile( $d, $_ ) } readdir($dh);
                        closedir($dh);
                        $found_shared = File::Spec->catfile( $d, $ver_hit ) if defined $ver_hit;
                    }
                }
                if ( !$found_static ) {
                    my @cand_static = $target_abi->is_windows ? ( "$name.lib", "lib$name.a" ) : ("lib$name.a");
                    for my $f (@cand_static) {
                        my $p = File::Spec->catfile( $d, $f );
                        if ( -f $p ) {
                            $found_static = $p;
                            last;
                        }
                    }
                }
                last if $found_shared && $found_static;
            }
            push @shared, $found_shared if defined $found_shared;
            push @static, $found_static if defined $found_static;
        }
        return ( [ Xeno::Util::dedup_first(@shared) ], [ Xeno::Util::dedup_first(@static) ] );
    }

    method _find_pc_file ($name) {
        my $fname = $name =~ /\.pc\z/i ? $name : "$name.pc";
        for my $dir ( $self->_pkgconfig_search_dirs ) {
            my $p = File::Spec->catfile( $dir, $fname );
            return $p if -f $p;
        }
        return undef;
    }

    method parse_pc_file ( $pc_path, %opts ) {
        die "pkg-config file '$pc_path' does not exist\n" unless defined $pc_path && -f $pc_path;
        my $raw = Xeno::Util::read_text($pc_path);
        $raw =~ s/\\\r?\n//g;
        my $sysroot = $opts{sysroot} // $target_abi->sysroot;
        my %vars    = ( pcfiledir => dirname($pc_path) );
        my %raw_fields;
        for my $line ( split /\r?\n/, $raw ) {
            $line =~ s/\A\s+//;
            next if $line eq '' || $line =~ /\A#/;
            if ( $line =~ /\A([A-Za-z0-9_]+)\s*=\s*(.*)\z/ ) {
                $vars{$1} = trim($2);
            }
            elsif ( $line =~ /\A([A-Za-z0-9_.]+)\s*:\s*(.*)\z/ ) {
                $raw_fields{ lc($1) } = trim($2);
            }
        }
        my $expand;
        $expand = sub ( $val, $seen = {} ) {
            return '' unless defined $val;
            return $val =~ s/(\$\$|\$\{([A-Za-z0-9_]+)\})/
                     my ( $tok, $k ) = ( $1, $2 );
                     if ( $tok eq '$$' ) {
                         '$';
                     }
                     elsif ( !$seen->{$k} && exists $vars{$k} ) {
                         local $seen->{$k} = 1;
                         $expand->( $vars{$k}, $seen );
                     }
                     else {
                         '';
                     }
                 /ger;
        };
        my %fields        = map { $_ => $expand->( $raw_fields{$_} ) } keys %raw_fields;
        my @cflags_tokens = split_shell_words( $fields{cflags} );
        my @libs_tokens   = split_shell_words( $fields{libs} );
        push @libs_tokens, split_shell_words( $fields{'libs.private'} ) if $opts{static} && defined $fields{'libs.private'};
        my ( @inc_dirs, @defines, @cflags );
        for ( my $i = 0; $i < @cflags_tokens; $i++ ) {
            my $tok = $cflags_tokens[$i];
            if ( $tok eq '-I' && $i + 1 < @cflags_tokens ) {
                push @inc_dirs, apply_sysroot( $cflags_tokens[ ++$i ], $sysroot );
            }
            elsif ( $tok =~ /\A-I(.+)\z/ ) {
                push @inc_dirs, apply_sysroot( $1, $sysroot );
            }
            elsif ( $tok eq '-isystem' && $i + 1 < @cflags_tokens ) {
                push @inc_dirs, apply_sysroot( $cflags_tokens[ ++$i ], $sysroot );
            }
            elsif ( $tok =~ /\A-isystem(.+)\z/ ) {
                push @inc_dirs, apply_sysroot( $1, $sysroot );
            }
            elsif ( $tok eq '-D' && $i + 1 < @cflags_tokens ) {
                push @defines, $cflags_tokens[ ++$i ];
            }
            elsif ( $tok =~ /\A-D(.+)\z/ ) {
                push @defines, $1;
            }
            else {
                push @cflags, $tok;
            }
        }
        my ( @lib_dirs, @libs, @frameworks, @ldflags );
        for ( my $i = 0; $i < @libs_tokens; $i++ ) {
            my $tok = $libs_tokens[$i];
            if ( $tok eq '-L' && $i + 1 < @libs_tokens ) {
                push @lib_dirs, apply_sysroot( $libs_tokens[ ++$i ], $sysroot );
            }
            elsif ( $tok =~ /\A-L(.+)\z/ ) {
                push @lib_dirs, apply_sysroot( $1, $sysroot );
            }
            elsif ( $tok eq '-l' && $i + 1 < @libs_tokens ) {
                push @libs, $libs_tokens[ ++$i ];
            }
            elsif ( $tok =~ /\A-l(.+)\z/ ) {
                push @libs, $1;
            }
            elsif ( $tok eq '-framework' && $i + 1 < @libs_tokens ) {
                push @frameworks, $libs_tokens[ ++$i ];
            }
            else {
                push @ldflags, $tok;
            }
        }
        my $parse_reqs = sub ($str) {
            return [] unless defined $str && $str =~ /\S/;
            my @reqs;
            my @parts = grep { $_ ne '' } split /[\s,]+/, $str;
            for ( my $i = 0; $i < @parts; $i++ ) {
                my $pkg = $parts[$i];
                if ( $i + 2 < @parts && $parts[ $i + 1 ] =~ /\A(?:=|!=|>=|<=|>|<)\z/ ) {
                    push @reqs, { name => $pkg, version => "$parts[$i+1]$parts[$i+2]" };
                    $i += 2;
                }
                elsif ( $i + 1 < @parts && $parts[ $i + 1 ] =~ /\A(?:=|!=|>=|<=|>|<).+/ ) {
                    push @reqs, { name => $pkg, version => $parts[ $i + 1 ] };
                    $i += 1;
                }
                else {
                    push @reqs, { name => $pkg, version => undef };
                }
            }
            return \@reqs;
        };
        my @requires = $parse_reqs->( $fields{requires} )->@*;
        push @requires, $parse_reqs->( $fields{'requires.private'} )->@* if $opts{static} && defined $fields{'requires.private'};
        my $prefix = defined $vars{prefix} ? apply_sysroot( $expand->( $vars{prefix} ), $sysroot ) : undef;
        my $url    = $fields{url};
        my $desc   = $fields{description};
        return {
            pc_path       => $pc_path,
            name          => $fields{name},
            description   => $desc,
            url           => $url,
            version       => $fields{version},
            prefix        => $prefix,
            include_dirs  => [ Xeno::Util::dedup_first(@inc_dirs) ],
            lib_dirs      => [ Xeno::Util::dedup_first(@lib_dirs) ],
            defines       => [ Xeno::Util::dedup_first(@defines) ],
            cflags        => [ Xeno::Util::dedup_first(@cflags) ],
            ldflags       => [ Xeno::Util::dedup_first(@ldflags) ],
            frameworks    => [ Xeno::Util::dedup_first(@frameworks) ],
            libs          => [ Xeno::Util::dedup_last(@libs) ],
            requires      => \@requires,
            pkgconfig_dir => dirname($pc_path)
        };
    }

    method probe_pkgconfig ( $name, %opts ) {
        return undef unless can_probe_target( $target_abi, $host_abi );
        my $static = $opts{static} // $target_abi->is_static;
        my %visited;
        my $resolve_pc;
        $resolve_pc = sub ($mod_name) {
            return () if $visited{$mod_name}++;
            my $pc_path = $self->_find_pc_file($mod_name) // return ();
            my $parsed  = $self->parse_pc_file( $pc_path, static => $static );
            my @chain   = ($parsed);
            for my $req ( $parsed->{requires}->@* ) {
                if ( my @sub = $resolve_pc->( $req->{name} ) ) {
                    if ( defined $req->{version} && defined $sub[0]{version} ) {
                        my $norm = Xeno::Version->normalize_distro( $sub[0]{version} );
                        my $c    = eval { Xeno::Version::Constraint->parse( $req->{version} ) };
                        die "pkg-config dependency '$req->{name}' version '$sub[0]{version}' does not satisfy '$req->{version}'\n"
                            if $c && defined $norm && !$c->satisfies($norm);
                    }
                    push @chain, @sub;
                }
            }
            return @chain;
        };
        my @chain = eval { $resolve_pc->($name) };
        return undef if $@ || !@chain;
        my $root_pc = $chain[0];
        my @inc     = Xeno::Util::dedup_first( map { $_->{include_dirs}->@* } @chain );
        my @ldirs   = Xeno::Util::dedup_first( map { $_->{lib_dirs}->@* } @chain );
        my @defs    = Xeno::Util::dedup_first( map { $_->{defines}->@* } @chain );
        my @cf      = Xeno::Util::dedup_first( map { $_->{cflags}->@* } @chain );
        my @ldf     = Xeno::Util::dedup_first( map { $_->{ldflags}->@* } @chain );
        my @fws     = Xeno::Util::dedup_first( map { $_->{frameworks}->@* } @chain );
        my @libs    = Xeno::Util::dedup_last( map { $_->{libs}->@* } @chain );
        my @pcdirs  = Xeno::Util::dedup_first( map { $_->{pkgconfig_dir} } @chain );
        my ( $shared, $stat ) = $self->_discover_lib_files( \@libs, \@ldirs );
        my $kind = ( !@libs && !@$shared && !@$stat && @inc ) ? 'header_only' : 'library';
        return Xeno::Receipt->new(
            name           => $opts{receipt_name} // $name,
            version        => $root_pc->{version},
            kind           => $kind,
            source         => 'system',
            provider       => 'pkgconfig',
            abi_key        => $target_abi->abi_key($kind),
            prefix         => $root_pc->{prefix},
            description    => $root_pc->{description},
            homepage       => $root_pc->{url},
            include_dirs   => \@inc,
            lib_dirs       => \@ldirs,
            pkgconfig_dirs => \@pcdirs,
            defines        => \@defs,
            cflags         => \@cf,
            ldflags        => \@ldf,
            frameworks     => \@fws,
            libs           => \@libs,
            shared_libs    => $shared,
            static_libs    => $stat
        );
    }

    method probe_cmake ( $name, %opts ) {
        return undef unless can_probe_target( $target_abi, $host_abi );
        my $lname    = lc($name);
        my $gnu_arch = ( split /-/, $target_abi->gnu_triple )[0];
        my @lib_subs = ( 'lib', 'lib64', 'share' );
        push @lib_subs, map { File::Spec->catdir( 'lib', $_ ) } $self->_linux_multiarch_tuples;
        my ( $found_cfg, $found_ver_file, $prefix_dir );
        for my $base ( $self->_cmake_search_dirs ) {
            next unless -d $base;
            my @cands = ( $base, File::Spec->catdir( $base, $name ), File::Spec->catdir( $base, $lname ), File::Spec->catdir( $base, 'cmake' ) );
            for my $ls (@lib_subs) {
                push @cands, File::Spec->catdir( $base, $ls, 'cmake', $name ), File::Spec->catdir( $base, $ls, 'cmake', $lname ),
                    File::Spec->catdir( $base, $ls, $name, 'cmake' ), File::Spec->catdir( $base, $ls, $lname, 'cmake' );
            }
            for my $cand_dir ( Xeno::Util::dedup_first(@cands) ) {
                next unless -d $cand_dir;
                opendir( my $dh, $cand_dir ) or next;
                my @files = sort readdir($dh);
                closedir($dh);
                for my $f (@files) {
                    if ( $f =~ /\A\Q$name\E(?:Config|-config)\.cmake\z/i ) {
                        $found_cfg = File::Spec->catfile( $cand_dir, $f );
                    }
                    elsif ( $f =~ /\A\Q$name\E(?:ConfigVersion|-config-version)\.cmake\z/i ) {
                        $found_ver_file = File::Spec->catfile( $cand_dir, $f );
                    }
                }
                if ( defined $found_cfg ) {
                    $prefix_dir = dirname($cand_dir);
                    $prefix_dir = dirname($prefix_dir) if basename($prefix_dir) =~ /\A(?:cmake|lib|lib64|share)\z/i;
                    $prefix_dir = dirname($prefix_dir) if basename($prefix_dir) =~ /\A(?:cmake|lib|lib64|share)\z/i;
                    if ( basename( dirname($prefix_dir) ) =~ /\Alib(?:64)?\z/i && basename($prefix_dir) =~ /\A[A-Za-z0-9_]+-[A-Za-z0-9_-]+\z/ ) {
                        $prefix_dir = dirname( dirname($prefix_dir) );
                    }
                    last;
                }
            }
            last if defined $found_cfg;
        }
        if ( defined $found_cfg ) {
            my $ver;
            if ( defined $found_ver_file && -f $found_ver_file ) {
                my $txt = eval { Xeno::Util::read_text($found_ver_file) } // '';
                $ver = $1 if $txt =~ /set\s*\(\s*PACKAGE_VERSION\s+"?([^"\s\)]+)"?\s*\)/i;
            }
            my @inc   = grep { -d $_ } ( ( defined $prefix_dir ? File::Spec->catdir( $prefix_dir, 'include' ) : () ), $self->_include_search_dirs );
            my @ldirs = grep { -d $_ } ( ( defined $prefix_dir ? File::Spec->catdir( $prefix_dir, 'lib' )     : () ), $self->_lib_search_dirs );
            return Xeno::Receipt->new(
                name              => $opts{receipt_name} // $name,
                version           => $ver,
                kind              => 'library',
                source            => 'system',
                provider          => 'cmake',
                abi_key           => $target_abi->abi_key('library'),
                prefix            => $prefix_dir,
                include_dirs      => [ Xeno::Util::dedup_first(@inc) ],
                lib_dirs          => [ Xeno::Util::dedup_first(@ldirs) ],
                cmake_prefix_dirs => [ dirname($found_cfg) ]
            );
        }

        # Optional cmake --find-package CLI probe when unpinned and on host
        if ( !defined($cmake_dirs) &&
            !defined( $target_abi->sysroot )  &&
            !$target_abi->is_cross($host_abi) &&
            ( $opts{use_cmake_cli} // true )  &&
            !$opts{has_version} ) {
            if ( my $cmake = Xeno::Util::find_in_env_path( 'cmake', \%ENV, $host_abi ) ) {
                my $cid  = $target_abi->is_apple ? 'Clang' : ( $target_abi->is_windows && !$target_abi->is_mingw ) ? 'MSVC' : 'GNU';
                my $lang = $opts{language} // 'CXX';
                my ( $cout, $crc )
                    = Xeno::Util::capture_cmd( $cmake, '--find-package', "-DNAME=$name", "-DCOMPILER_ID=$cid", "-DLANGUAGE=$lang", '-DMODE=COMPILE' );
                my ( $lout, $lrc )
                    = Xeno::Util::capture_cmd( $cmake, '--find-package', "-DNAME=$name", "-DCOMPILER_ID=$cid", "-DLANGUAGE=$lang", '-DMODE=LINK' );
                if ( $crc == 0 && $lrc == 0 ) {
                    my ( @inc, @def, @cflags, @ldirs, @libs, @ldflags );
                    for my $tok ( split_shell_words("$cout $lout") ) {
                        if    ( $tok =~ /\A-I(.+)\z/ ) { push @inc,    File::Spec->canonpath($1) }
                        elsif ( $tok =~ /\A-D(.+)\z/ ) { push @def,    $1 }
                        elsif ( $tok =~ /\A-L(.+)\z/ ) { push @ldirs,  File::Spec->canonpath($1) }
                        elsif ( $tok =~ /\A-l(.+)\z/ ) { push @libs,   $1 }
                        elsif ( $tok =~ /\A-/ )        { push @cflags, $tok }
                        elsif ( $tok =~ /\.(?:so(?:\..*)?|dylib|dll|a|lib)\z/i && -f $tok ) {
                            push @ldirs,   dirname($tok);
                            push @ldflags, $tok;
                        }
                    }
                    return Xeno::Receipt->new(
                        name         => $opts{receipt_name} // $name,
                        kind         => ( @libs || @ldflags ) ? 'library' : 'header_only',
                        source       => 'system',
                        provider     => 'cmake',
                        abi_key      => $target_abi->abi_key('library'),
                        include_dirs => [ Xeno::Util::dedup_first(@inc) ],
                        defines      => [ Xeno::Util::dedup_first(@def) ],
                        cflags       => [ Xeno::Util::dedup_first(@cflags) ],
                        lib_dirs     => [ Xeno::Util::dedup_first(@ldirs) ],
                        libs         => [ Xeno::Util::dedup_last(@libs) ],
                        ldflags      => [ Xeno::Util::dedup_first(@ldflags) ]
                    );
                }
            }
        }
        return undef;
    }

    method probe_alien ( $name, %opts ) {
        return undef if $target_abi->is_cross($host_abi) || ( defined $target_abi->sysroot && $target_abi->sysroot ne '' );
        my @candidates = $name =~ /\AAlien::/ ? ($name) : ("Alien::$name");
        push @candidates, 'Alien::' . ucfirst($name) if $name !~ /::/ && $name =~ /\A[a-z]/;
        my $mod;
        for my $cand (@candidates) {
            if ( ( $cand->can('cflags') && $cand->can('libs') ) ||
                ( eval { builtin::load_module($cand); 1 } && $cand->can('cflags') && $cand->can('libs') ) ) {
                $mod = $cand;
                last;
            }
        }
        return undef unless defined $mod;
        my $inv = $mod;
        my $ver = eval { $inv->version };
        if ( !defined $ver && $mod->can('new') ) {
            my $obj = eval { $mod->new };
            if ( defined $obj ) {
                $inv = $obj;
                $ver = eval { $inv->version };
            }
        }
        my $cf_raw = ( $opts{static} && $inv->can('cflags_static') ) ? eval { $inv->cflags_static } : eval { $inv->cflags };
        my $lf_raw = ( $opts{static} && $inv->can('libs_static') )   ? eval { $inv->libs_static }   : eval { $inv->libs };
        my @cf     = split_shell_words($cf_raw);
        my @lf     = split_shell_words($lf_raw);
        my @dyn    = $inv->can('dynamic_libs') ? eval                              { $inv->dynamic_libs } : ();
        my @bin    = $inv->can('bin_dir')      ? grep { defined && $_ ne '' } eval { $inv->bin_dir }      : ();
        my ( @inc, @defs, @other_cf );

        for my $tok (@cf) {
            if    ( $tok =~ /\A-I(.+)\z/ ) { push @inc,      $1 }
            elsif ( $tok =~ /\A-D(.+)\z/ ) { push @defs,     $1 }
            else                           { push @other_cf, $tok }
        }
        my ( @ldirs, @libs, @other_lf );
        for my $tok (@lf) {
            if    ( $tok =~ /\A-L(.+)\z/ ) { push @ldirs,    $1 }
            elsif ( $tok =~ /\A-l(.+)\z/ ) { push @libs,     $1 }
            else                           { push @other_lf, $tok }
        }
        return Xeno::Receipt->new(
            name         => $opts{receipt_name} // $name,
            version      => defined($ver) ? "$ver" : undef,
            kind         => 'library',
            source       => 'system',
            provider     => 'alien',
            abi_key      => $target_abi->abi_key('library'),
            bin_dirs     => \@bin,
            include_dirs => [ Xeno::Util::dedup_first(@inc) ],
            lib_dirs     => [ Xeno::Util::dedup_first(@ldirs) ],
            defines      => [ Xeno::Util::dedup_first(@defs) ],
            cflags       => [ Xeno::Util::dedup_first(@other_cf) ],
            ldflags      => [ Xeno::Util::dedup_first(@other_lf) ],
            libs         => [ Xeno::Util::dedup_last(@libs) ],
            shared_libs  => \@dyn
        );
    }

    method probe_binary ( $name, %opts ) {
        return undef unless can_probe_target( $target_abi, $host_abi );
        my $is_win    = $target_abi->is_windows;
        my $is_exe_os = $is_win || $target_abi->os eq 'cygwin' || $target_abi->os eq 'msys';
        my @exts      = ('');
        if ( $is_exe_os && $name !~ /\.[A-Za-z0-9]+\z/ ) {
            my $pathext = $ENV{PATHEXT} // '.COM;.EXE;.BAT;.CMD';
            @exts = ( '', map { lc($_) } split /;/, $pathext );
        }
        my $exe;
        for my $dir ( $self->_bin_search_dirs ) {
            next unless defined $dir && -d $dir;
            for my $ext (@exts) {
                my $cand = File::Spec->catfile( $dir, "$name$ext" );
                if ( -f $cand && !-d $cand && ( -x $cand || ( $is_exe_os && $ext ne '' ) ) ) {
                    $exe = $cand;
                    last;
                }
            }
            last if defined $exe;
        }
        return undef unless defined $exe;
        my $ver = $opts{version};
        if ( !defined $ver && $run_version_probe ) {
            if ( ref($run_version_probe) eq 'CODE' ) {
                $ver = $run_version_probe->($exe);
            }
            elsif ( !$target_abi->is_cross($host_abi) ) {
                my $out = '';
                open my $old_in,  '<&', \*STDIN;
                open my $old_err, '>&', \*STDERR;
                open STDIN,       '<',  File::Spec->devnull;
                open STDERR,      '>&', \*STDOUT;
                if ( open my $fh, '-|', $exe, '--version' ) {
                    local $/;
                    $out = <$fh> // '';
                    close $fh;
                }
                open STDIN,  '<&', $old_in  if $old_in;
                open STDERR, '>&', $old_err if $old_err;
                close $old_in  if $old_in;
                close $old_err if $old_err;
                if ( $out =~ /(\d+(?:\.\d+)+(?:-[A-Za-z0-9._-]+)?)/ ) {
                    $ver = $1;
                }
            }
        }
        return Xeno::Receipt->new(
            name     => $opts{receipt_name} // $name,
            version  => $ver,
            kind     => 'binary',
            source   => 'system',
            provider => 'system',
            abi_key  => $target_abi->abi_key('binary'),
            bin_dirs => [ dirname($exe) ]
        );
    }

    method probe_system ( $name, %opts ) {
        return undef unless can_probe_target( $target_abi, $host_abi );
        my @includes = $opts{includes} ? ( ref( $opts{includes} ) eq 'ARRAY' ? $opts{includes}->@* : ( $opts{includes} ) ) : ();
        my @links    = $opts{links}    ? ( ref( $opts{links} ) eq 'ARRAY'    ? $opts{links}->@*    : ( $opts{links} ) )    : ();
        return undef unless @includes || @links;
        my @inc_dirs = $self->_include_search_dirs;
        my @lib_dirs = $self->_lib_search_dirs;
        my @matched_inc;
        for my $h (@includes) {
            my $found;
            for my $d (@inc_dirs) {
                if ( -f File::Spec->catfile( $d, $h ) ) {
                    $found = $d;
                    last;
                }
            }
            return undef unless defined $found;
            push @matched_inc, $found;
        }
        my ( $shared, $static ) = $self->_discover_lib_files( \@links, \@lib_dirs );
        return undef if @links && !@$shared && !@$static;
        my @matched_lib_dirs = Xeno::Util::dedup_first( map { dirname($_) } ( @$shared, @$static ) );
        my $kind             = ( !@links && @matched_inc ) ? 'header_only' : 'library';
        return Xeno::Receipt->new(
            name         => $opts{receipt_name} // $name,
            version      => $opts{version},
            kind         => $kind,
            source       => 'system',
            provider     => 'system',
            abi_key      => $target_abi->abi_key($kind),
            include_dirs => [ Xeno::Util::dedup_first(@matched_inc) ],
            lib_dirs     => \@matched_lib_dirs,
            libs         => \@links,
            shared_libs  => $shared,
            static_libs  => $static
        );
    }

    method _receipt_satisfies ( $receipt, $spec, %opts ) {
        return false unless defined $receipt;
        if ( $spec->has_version ) {
            return false unless defined $receipt->version && $receipt->version ne '';
            my $norm = Xeno::Version->normalize_distro( $receipt->version ) // $receipt->version;
            my $ok   = eval { $spec->matches_version($norm) };
            return false unless $ok;
        }
        my $want_static = $target_abi->is_static || ( defined $spec->option('shared') && !$spec->option('shared') );
        if ( $want_static && $receipt->kind eq 'library' && !( $receipt->static_libs ) ) {
            return false;
        }
        if ( !$opts{allow_unverified_options} && $spec->has_options ) {
            my $sopts = $spec->options;
            for my $k ( keys %$sopts ) {
                next if $k eq 'shared' || $k eq 'system';
                return false;
            }
        }
        return true;
    }

    method probe ( $spec_or_str, %opts ) {
        return undef unless can_probe_target( $target_abi, $host_abi );
        my $spec       = $spec_or_str isa Xeno::Spec ? $spec_or_str : Xeno::Spec->parse($spec_or_str);
        my $prov       = $spec->provider;
        my $kind       = lc( $opts{kind} // 'library' );
        my $name       = $spec->name;
        my %probe_opts = (
            receipt_name => $name,
            static       => $target_abi->is_static || ( defined $spec->option('shared') && !$spec->option('shared') ),
            has_version  => $spec->has_version,
            includes     => $opts{includes},
            links        => $opts{links}
        );
        my @candidates;
        if ( defined $prov ) {
            return undef unless $prov =~ /\A(?:pkgconfig|cmake|alien|system)\z/;
            if ( $prov eq 'pkgconfig' ) {
                push @candidates, $self->probe_pkgconfig( $name, %probe_opts );
            }
            elsif ( $prov eq 'cmake' ) {
                push @candidates, $self->probe_cmake( $name, %probe_opts );
            }
            elsif ( $prov eq 'alien' ) {
                push @candidates, $self->probe_alien( $name, %probe_opts );
            }
            elsif ( $prov eq 'system' ) {
                push @candidates,
                    ( $kind eq 'binary' || $kind eq 'toolchain' ) ? $self->probe_binary( $name, %probe_opts ) :
                    ( $self->probe_pkgconfig( $name, %probe_opts ), $self->probe_system( $name, %probe_opts ) );
            }
        }
        else {
            if ( $kind eq 'binary' || $kind eq 'toolchain' ) {
                push @candidates, $self->probe_binary( $name, %probe_opts );
            }
            else {
                push @candidates, $self->probe_pkgconfig( $name, %probe_opts ), $self->probe_cmake( $name, %probe_opts ),
                    $self->probe_system( $name, %probe_opts );
            }
        }
        my $allow_unverified = $opts{allow_unverified_options} // ( defined($prov) ? true : false );
        for my $r (@candidates) {
            next unless defined $r;
            return $r if $self->_receipt_satisfies( $r, $spec, allow_unverified_options => $allow_unverified );
        }
        return undef;
    }
};
#
1;
