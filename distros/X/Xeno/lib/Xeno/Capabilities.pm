use v5.40;
use experimental qw[class builtin];
#
class Xeno::Capabilities v0.0.3 {
    use Config qw[%Config];
    use File::Basename qw[dirname];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Util qw[find_in_env_path];
    #
    field $host_abi     : param : reader = undef;
    field $env          : param = undef;
    field $cache_probes : param = true;
    field %_cache;
    #
    ADJUST {
        $host_abi //= Xeno::ABI->host_abi;
        $env      //= \%ENV;
        die "Capabilities 'host_abi' must be a Xeno::ABI\n" unless $host_abi isa Xeno::ABI;
        die "Capabilities 'env' must be a HASH ref\n"       unless ref($env) eq 'HASH';
    }
    my sub _resolve_env_compiler ( $raw, $self ) {
        return undef unless defined $raw && $raw =~ /\S/;
        my $trimmed = trim($raw);
        return $trimmed if -f $trimmed && ( -x $trimmed || $self->host_abi->is_windows );
        my ($first) = $trimmed =~ /\A"([^"]+)"/ ? ($1) : split /\s+/, $trimmed, 2;
        return undef unless defined $first && $first ne '';
        return $trimmed if -f $first && ( -x $first || $self->host_abi->is_windows );
        return defined( $self->find_tool($first) ) ? $trimmed : undef;
    }

    method _memo ( $key, $cb ) {
        return $_cache{$key} if $cache_probes && exists $_cache{$key};
        my $val = $cb->();
        $_cache{$key} = $val if $cache_probes;
        return $val;
    }

    method clear_cache () {
        %_cache = ();
        return $self;
    }

    method find_tool ($name) {
        return $self->_memo( "bin:$name", sub { find_in_env_path( $name, $env, $host_abi ) } );
    }

    method find_first (@names) {
        for my $n ( grep { defined && length } @names ) {
            ;
            my $hit = $self->find_tool($n);
            return wantarray ? ( $hit, $n ) : $hit if defined $hit;
        }
        return wantarray ? () : undef;
    }

    method _cbuilder_probe ($want_cxx) {
        return false unless eval { require ExtUtils::CBuilder; 1 };
        local %ENV = $env->%*;
        my $cb = eval { ExtUtils::CBuilder->new( quiet => 1 ) } // return false;
        open my $old_err, '>&', \*STDERR;
        open STDERR,      '>',  File::Spec->devnull;
        my $ok = eval { $want_cxx ? $cb->have_cplusplus : $cb->have_compiler };
        open STDERR, '>&', $old_err if $old_err;
        close $old_err if $old_err;
        return $ok ? true : false;
    }

    method c_compiler () {
        return $self->_memo(
            'c_compiler',
            sub {
                if ( defined( my $cc_val = _resolve_env_compiler( $env->{CC}, $self ) ) ) {
                    return { available => true, tool => $cc_val, via => 'env:CC' };
                }
                if ( $self->_cbuilder_probe(false) ) {
                    my $cc = $Config{cc} // 'cc';
                    return { available => true, tool => $cc, via => 'cbuilder' };
                }
                my @cands = $host_abi->is_windows ? qw[cl clang gcc cc zig] : qw[cc gcc clang zig];
                my ( $hit, $name ) = $self->find_first(@cands);
                if ( defined $hit ) {
                    return { available => true, tool => $hit, via => ( $name eq 'zig' ? 'zig-cc' : 'path' ) };
                }
                return { available => false, tool => undef, via => undef };
            }
        );
    }

    method cxx_compiler () {
        return $self->_memo(
            'cxx_compiler',
            sub {
                if ( defined( my $cxx_val = _resolve_env_compiler( $env->{CXX}, $self ) ) ) {
                    return { available => true, tool => $cxx_val, via => 'env:CXX' };
                }
                if ( $self->_cbuilder_probe(true) ) {
                    return { available => true, tool => ( $Config{cc} // 'c++' ), via => 'cbuilder' };
                }
                my @cands = $host_abi->is_windows ? qw[cl clang++ g++ c++ zig] : qw[c++ g++ clang++ zig];
                my ( $hit, $name ) = $self->find_first(@cands);
                if ( defined $hit ) {
                    return { available => true, tool => $hit, via => ( $name eq 'zig' ? 'zig-c++' : 'path' ) };
                }
                return { available => false, tool => undef, via => undef };
            }
        );
    }

    method _has_visual_studio () {
        return false unless $host_abi->is_windows;
        return true if defined( $env->{VSINSTALLDIR} ) || defined( $env->{VisualStudioVersion} ) || defined( $env->{VCToolsInstallDir} );
        return defined( $self->vs_install_path ) ? true : false;
    }

    method has_cmake_backend () {
        return true if $self->has_ninja || $self->has_make;
        return true if $host_abi->is_windows && $host_abi->libc eq 'msvc' && $self->_has_visual_studio;
        return false;
    }
    method has_c_compiler ()   { $self->c_compiler->{available}   ? true : false }
    method has_cxx_compiler () { $self->cxx_compiler->{available} ? true : false }

    method make_bin () {
        return $self->_memo(
            'make_bin',
            sub {
                my @cands
                    = ( $host_abi->is_windows && $host_abi->libc eq 'msvc' ) ? qw[nmake make gmake mingw32-make] :
                    $host_abi->is_windows                                    ? qw[mingw32-make make gmake nmake] :
                    $host_abi->is_bsd                                        ? qw[gmake make] :
                    qw[make gmake];
                return scalar $self->find_first(@cands);
            }
        );
    }

    method sh_bin () {
        return $self->_memo(
            'sh_bin',
            sub {
                my $sh = $self->find_tool('sh');
                return $sh if defined $sh;
                if ( $host_abi->is_windows ) {
                    if ( my $git = $self->git_bin ) {
                        my $groot = dirname( dirname($git) );
                        for my $sub ( [ 'usr', 'bin', 'sh.exe' ], [ 'bin', 'sh.exe' ] ) {
                            my $cand = File::Spec->catfile( $groot, @$sub );
                            return $cand if -f $cand;
                        }
                    }
                    for my $pf ( grep {defined} $env->{ProgramFiles}, $env->{'ProgramFiles(x86)'} ) {
                        my $cand = File::Spec->catfile( $pf, 'Git', 'usr', 'bin', 'sh.exe' );
                        return $cand if -f $cand;
                    }
                }
                return undef;
            }
        );
    }
    method cmake_bin ()    { $self->find_tool('cmake') }
    method ninja_bin ()    { $self->find_tool('ninja') }
    method meson_bin ()    { $self->find_tool('meson') }
    method cargo_bin ()    { $self->find_tool('cargo') }
    method zig_bin ()      { $self->find_tool('zig') }
    method git_bin ()      { $self->find_tool('git') }
    method tar_bin ()      { $self->find_tool('tar') }
    method sevenz_bin ()   { scalar $self->find_first(qw[7z 7za]) }
    method xmake_bin ()    { $self->find_tool('xmake') }
    method msbuild_bin ()  { $self->find_tool('msbuild') }
    method download_bin () { scalar $self->find_first( $host_abi->is_windows ? qw[curl wget powershell] : qw[curl wget fetch] ) }
    method has_make ()     { defined $self->make_bin                                     ? true : false }
    method has_sh ()       { defined $self->sh_bin                                       ? true : false }
    method has_cmake ()    { defined $self->cmake_bin                                    ? true : false }
    method has_ninja ()    { defined $self->ninja_bin                                    ? true : false }
    method has_meson ()    { defined $self->meson_bin                                    ? true : false }
    method has_cargo ()    { defined $self->cargo_bin                                    ? true : false }
    method has_zig ()      { defined $self->zig_bin                                      ? true : false }
    method has_git ()      { defined $self->git_bin                                      ? true : false }
    method has_tar ()      { defined $self->tar_bin                                      ? true : false }
    method has_7z ()       { defined $self->sevenz_bin                                   ? true : false }
    method has_xmake ()    { defined $self->xmake_bin                                    ? true : false }
    method has_msbuild ()  { ( defined $self->msbuild_bin || $self->_has_visual_studio ) ? true : false }
    method has_download () { defined $self->download_bin                                 ? true : false }

    method has_ssl () {
        $self->_memo(
            'mod:ssl',
            sub {
                eval { require IO::Socket::SSL; 1 } ? true : false;
            }
        );
    }

    method has_bunzip2 () {
        $self->_memo(
            'mod:bz2',
            sub {
                eval { require IO::Uncompress::Bunzip2; 1 } ? true : false;
            }
        );
    }

    method has_unxz () {
        $self->_memo(
            'mod:unxz',
            sub {
                eval { require IO::Uncompress::UnXz; 1 } ? true : false;
            }
        );
    }

    method has_zlib () {
        $self->_memo(
            'mod:zlib',
            sub {
                eval { require IO::Zlib; 1 } ? true : false;
            }
        );
    }

    method remediation_for (@items) {
        my %need = map { $_ => true } @items;
        my @hints;
        if ( $host_abi->is_windows ) {
            push @hints, 'Install MSYS2 UCRT64 toolchain (gcc/make/cmake) or Visual Studio Build Tools'
                if $need{c_compiler} || $need{cxx_compiler} || $need{make};
            push @hints, 'Install CMake via: winget install Kitware.CMake (or scoop install cmake)'     if $need{cmake};
            push @hints, 'Install Ninja via: winget install Ninja-build.Ninja (or scoop install ninja)' if $need{ninja};
            push @hints, 'Install Git for Windows (provides git and sh): winget install Git.Git'        if $need{git} || $need{sh};
        }
        elsif ( $host_abi->is_apple ) {
            push @hints, 'Install Xcode Command Line Tools: xcode-select --install'
                if $need{c_compiler} || $need{cxx_compiler} || $need{make} || $need{git};
            push @hints, 'Install build tools via Homebrew: brew install cmake ninja' if $need{cmake} || $need{ninja};
        }
        elsif ( $host_abi->os eq 'linux' ) {
            if ( $self->find_tool('apt-get') ) {
                push @hints, 'Debian/Ubuntu: sudo apt-get install -y build-essential cmake ninja-build git';
            }
            elsif ( $self->find_tool('dnf') ) {
                push @hints, 'Fedora/RHEL: sudo dnf install -y @development-tools cmake ninja-build git';
            }
            elsif ( $self->find_tool('apk') ) {
                push @hints, 'Alpine: apk add build-base cmake samurai git';
            }
            elsif ( $self->find_tool('pacman') ) {
                push @hints, 'Arch: sudo pacman -S base-devel cmake ninja git';
            }
            else {
                push @hints, 'Install a C/C++ toolchain (gcc/clang, make, cmake, ninja) via your system package manager';
            }
        }
        else {
            push @hints, 'Install missing build tools (' . join( ', ', sort keys %need ) . ') via your system package manager';
        }
        return @hints;
    }

    method can_run_driver ( $driver, %opts ) {
        my $d           = lc( $driver     // 'custom' );
        my $kind        = lc( $opts{kind} // 'library' );
        my $header_only = ( $kind eq 'header_only' || $kind eq 'meta' );
        my %tools       = map { $_ => true } ( $opts{available_tools} // [] )->@*;
        my @missing;
        if ( $d eq 'archive' || $d eq 'binary' || $d eq 'header_only' ) {
            return { ok => true, missing => [], hints => [] };
        }
        elsif ( $d eq 'autotools' ) {
            push @missing, 'sh'         unless $self->has_sh;
            push @missing, 'make'       unless $self->has_make || $tools{make};
            push @missing, 'c_compiler' unless $header_only    || $self->has_c_compiler || $tools{zig};
        }
        elsif ( $d eq 'cargo' ) {
            push @missing, 'cargo' unless $self->has_cargo || $tools{cargo};
        }
        elsif ( $d eq 'cmake' ) {
            push @missing, 'cmake'      unless $self->has_cmake         || $tools{cmake};
            push @missing, 'make'       unless $self->has_cmake_backend || $tools{ninja}         || $tools{make};
            push @missing, 'c_compiler' unless $header_only             || $self->has_c_compiler || $tools{zig};
        }
        elsif ( $d eq 'make' ) {
            push @missing, 'make' unless $self->has_make || $tools{make};
            push @missing, 'c_compiler' unless $header_only || $self->has_c_compiler || $tools{zig};
        }
        elsif ( $d eq 'meson' ) {
            push @missing, 'meson'      unless $self->has_meson || $tools{meson};
            push @missing, 'ninja'      unless $self->has_ninja || $tools{ninja};
            push @missing, 'c_compiler' unless $header_only     || $self->has_c_compiler || $tools{zig};
        }
        elsif ( $d eq 'msbuild' ) {
            push @missing, 'msbuild' unless $self->has_msbuild || $tools{msbuild};
        }
        elsif ( $d eq 'ninja' ) {
            push @missing, 'ninja' unless $self->has_ninja || $tools{ninja};
            push @missing, 'c_compiler' unless $header_only || $self->has_c_compiler || $tools{zig};
        }
        elsif ( $d eq 'xmake' ) {
            push @missing, 'xmake' unless $self->has_xmake || $tools{xmake};
            push @missing, 'c_compiler' unless $header_only || $self->has_c_compiler || $tools{zig};
        }
        elsif ( $d eq 'zig' ) {
            push @missing, 'zig' unless $self->has_zig || $tools{zig};
        }
        return { ok => @missing ? false : true, missing => \@missing, hints => ( @missing ? [ $self->remediation_for(@missing) ] : [] ) };
    }

    method report () {
        my $cc  = $self->c_compiler;
        my $cxx = $self->cxx_compiler;
        return {
            host_abi  => $host_abi->abi_key,
            compilers => { c => $cc, cxx => $cxx },
            tools     => {
                cmake     => $self->cmake_bin,
                ninja     => $self->ninja_bin,
                make      => $self->make_bin,
                meson     => $self->meson_bin,
                sh        => $self->sh_bin,
                cargo     => $self->cargo_bin,
                zig       => $self->zig_bin,
                git       => $self->git_bin,
                tar       => $self->tar_bin,
                '7z'      => $self->sevenz_bin,
                cpanm     => $self->find_tool('cpanm'),
                xrepo     => $self->find_tool('xrepo'),
                xmake     => $self->find_tool('xmake'),
                pkgconfig => scalar $self->find_first(qw[pkg-config pkgconf])
            },
            network => { ssl => $self->has_ssl, fallback => $self->download_bin },
            archive =>
                { tar => $self->tar_bin, '7z' => $self->sevenz_bin, bunzip2 => $self->has_bunzip2, unxz => $self->has_unxz, zlib => $self->has_zlib }
        };
    }

    method vs_install_path () {
        return undef unless $host_abi->is_windows;
        return $self->_memo(
            'vs_path',
            sub {
                return $env->{VSINSTALLDIR} if defined( $env->{VSINSTALLDIR} ) && -d $env->{VSINSTALLDIR};
                for my $pf ( grep { defined && $_ ne '' } $env->{'ProgramFiles(x86)'}, $env->{ProgramFiles} ) {
                    my $vswhere = File::Spec->catfile( $pf, 'Microsoft Visual Studio', 'Installer', 'vswhere.exe' );
                    next unless -f $vswhere;
                    for my $extra ( [ '-requires', 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64' ], [] ) {
                        my ( $out, $rc ) = Xeno::Util::capture_cmd( $vswhere, '-latest', '-products', '*', @$extra, '-property', 'installationPath' );
                        if ( $rc == 0 && defined($out) && $out =~ /\S/ ) {
                            my ($first) = grep {/\S/} split /\r?\n/, $out;
                            return trim($first) if defined $first && -d trim($first);
                        }
                    }
                }
                return undef;
            }
        );
    }

    method msvc_env ( $target_abi = $host_abi ) {
        return {} unless $host_abi->is_windows;
        return {} if defined( $env->{VSINSTALLDIR} ) || defined( $env->{VCToolsInstallDir} );
        my $vs     = $self->vs_install_path // return {};
        my $vcvars = File::Spec->catfile( $vs, 'VC', 'Auxiliary', 'Build', 'vcvarsall.bat' );
        return {} unless -f $vcvars;
        my $tarch = $target_abi->arch;
        my $harch = $host_abi->arch;
        my $vc_arch
            = ( $harch eq 'x64' && $tarch eq 'x64' ) ? 'amd64' :
            ( $harch eq 'x64' && $tarch eq 'x86' )   ? 'amd64_x86' :
            ( $harch eq 'x64' && $tarch eq 'a64' )   ? 'amd64_arm64' :
            ( $harch eq 'x64' && $tarch eq 'a32' )   ? 'amd64_arm' :
            ( $tarch eq 'a64' )                      ? 'arm64' :
            ( $tarch eq 'x86' )                      ? 'x86' :
            'amd64';
        return $self->_memo(
            "msvc_env:$vc_arch",
            sub {
                my ( $out, $rc ) = Xeno::Util::capture_cmd( 'cmd', '/c', qq{"$vcvars" $vc_arch >NUL 2>&1 && set} );
                return {} unless $rc == 0 && defined($out) && $out =~ /\S/;
                my %delta;
                for my $line ( split /\r?\n/, $out ) {
                    next unless $line =~ /\A([^=]+)=(.*)\z/;
                    my ( $k, $v ) = ( $1, $2 );
                    next if exists $env->{$k} && defined( $env->{$k} ) && $env->{$k} eq $v;
                    $delta{$k} = $v;
                }
                return \%delta;
            }
        );
    }
};
#
1;
