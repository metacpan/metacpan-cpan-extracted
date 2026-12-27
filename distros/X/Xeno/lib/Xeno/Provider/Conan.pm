use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Conan v0.0.3 : isa(Xeno::Provider) {
    use Config qw[%Config];
    use File::Basename qw[dirname];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Provider;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Util;
    use Xeno::Version;
    #
    field $_last_error = undef;
    #
    method id ()             {'conan'}
    method supports_cross () {true}
    method available ()      { defined $self->find_bin('conan') }
    my sub conan_settings_for ($abi) {
        return () unless defined $abi;
        my @s;
        if ( $abi->os ) {
            my %os_map = ( linux => 'Linux', windows => 'Windows', macosx => 'Macos', freebsd => 'FreeBSD' );
            push @s, '-s:h', 'os=' . ( $os_map{ $abi->os } // ucfirst( $abi->os ) );
        }
        if ( $abi->arch ) {
            my %arch_map = ( x64 => 'x86_64', a64 => 'armv8', x86 => 'x86', a32 => 'armv7' );
            push @s, '-s:h', 'arch=' . ( $arch_map{ $abi->arch } // $abi->arch );
        }
        return @s;
    }

    method _capture_conan ( $bin, @args ) {
        $_last_error = undef;
        if ( ref( $self->cmd_runner ) eq 'CODE' ) {
            return $self->capture( $bin, @args );
        }
        state $seq = 0;
        my $tmp_log = File::Spec->catfile( File::Spec->tmpdir, "xeno_conan_$$." . ( ++$seq ) . ".log" );
        open my $old_err, '>&', \*STDERR;
        open STDERR,      '>',  $tmp_log;
        my $ok = open my $fh, '-|', $bin, @args;
        open STDERR, '>&', $old_err if $old_err;
        close $old_err if $old_err;

        if ( !$ok ) {
            my $err = -f $tmp_log ? eval { Xeno::Util::read_text($tmp_log) } // '' : '';
            unlink $tmp_log if -f $tmp_log;
            $_last_error = trim($err) || $!;
            return ( '', -1 );
        }
        local $/;
        my $out = <$fh> // '';
        close $fh;
        my $rc  = $? >> 8;
        my $err = -f $tmp_log ? eval { Xeno::Util::read_text($tmp_log) } // '' : '';
        unlink $tmp_log           if -f $tmp_log;
        $_last_error = trim($err) if $rc != 0 && $err =~ /\S/;
        return ( $out, $rc );
    }

    method _ensure_conan_ready ($bin) {
        state %initialized;
        return if $initialized{$bin}++;

        # Ensure default profile exists
        eval { $self->run_cmd( $bin, 'profile', 'detect', '--exist-ok' ) };

        # Ensure conancenter remote exists (Conan 2 default remote)
        my ( $remotes_out, $rrc ) = $self->capture( $bin, 'remote', 'list' );
        if ( $rrc == 0 && $remotes_out !~ /conancenter/i ) {
            eval { $self->run_cmd( $bin, 'remote', 'add', 'conancenter', 'https://center2.conan.io', '--index', '0' ) };
        }
    }

    method info ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $bin  = $self->find_bin('conan') // return undef;
        my $bdir = dirname($bin);
        my $sep  = Xeno::Util::is_windows_os($^O)            ? ';'                             : $Config{path_sep};
        my @cur  = defined( $ENV{PATH} ) && $ENV{PATH} ne '' ? split( /\Q$sep\E/, $ENV{PATH} ) : ();
        local %ENV = ( %ENV, PATH => join( $sep, Xeno::Util::dedup_first( $bdir, @cur ) ) );
        $self->_ensure_conan_ready($bin);
        my $pkg = $spec->name;

        # Try Conan 2 search/list patterns across remotes and local cache
        my @attempts = (
            [ 'list',   '--format=json', '-r=*', $pkg ],
            [ 'list',   '--format=json', '-r=*', "$pkg/*" ],
            [ 'search', '--format=json', $pkg ],
            [ 'list',   '--format=json', $pkg ],
            [ 'list',   '--format=json', "$pkg/*" ]
        );
        my ( $out, $rc ) = ( '', -1 );
        for my $att (@attempts) {
            ( $out, $rc ) = $self->_capture_conan( $bin, @$att );
            last if $rc == 0 && $out =~ /\A\s*[\{\[]/;
        }
        my @found_vers;
        if ( $rc == 0 && $out =~ /\A\s*[\{\[]/ ) {
            my $data;
            try { $data = Xeno::Util::decode_json( $out, utf8 => false ) } catch ($e) {
                $data = undef;
            };
            if ( ref($data) eq 'HASH' ) {
                for my $remote ( values %$data ) {
                    next unless ref($remote) eq 'HASH';
                    for my $ref_str ( keys %$remote ) {
                        if ( $ref_str =~ m{\A\Q$pkg\E/([^#@]+)}i ) {
                            push @found_vers, $1;
                        }
                    }
                }
            }
        }
        if ( !@found_vers ) {
            for my $att ( [ 'search', $pkg ], [ 'search', '-r=*', $pkg ], [ 'search', '--raw', $pkg ] ) {
                ( $out, $rc ) = $self->_capture_conan( $bin, @$att );
                if ( $rc == 0 ) {
                    while ( $out =~ m{\b\Q$pkg\E/([0-9A-Za-z._+-]+)}g ) {
                        push @found_vers, $1;
                    }
                    last if @found_vers;
                }
            }
        }
        return undef unless @found_vers;
        my %uniq = map { $_ => true } @found_vers;
        my $best = $self->select_best_version( $spec, keys %uniq ) // return undef;
        my $abi  = $self->normalize_abi( $opts{abi} );
        return Xeno::Receipt->new(
            name     => $pkg,
            version  => $best,
            kind     => 'library',
            source   => 'sandbox',
            provider => $self->id,
            abi_key  => $abi->abi_key('library')
        );
    }

    method install ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $bin         = $self->find_bin('conan') // die "Provider 'conan' is not available\n";
        my $abi         = $self->normalize_abi( $opts{abi} );
        my $bdir        = dirname($bin);
        my @dirs_to_add = ($bdir);
        if ( Xeno::Util::is_windows_os($^O) ) {
            my $root = dirname($bdir);
            push @dirs_to_add, File::Spec->catdir( $root, 'Library', 'bin' ) if -d File::Spec->catdir( $root, 'Library', 'bin' );
            push @dirs_to_add, $root                                         if -d $root;
        }
        my $sep = Xeno::Util::is_windows_os($^O)            ? ';'                             : $Config{path_sep};
        my @cur = defined( $ENV{PATH} ) && $ENV{PATH} ne '' ? split( /\Q$sep\E/, $ENV{PATH} ) : ();
        local %ENV = ( %ENV, PATH => join( $sep, Xeno::Util::dedup_first( @dirs_to_add, @cur ) ) );
        $self->_ensure_conan_ready($bin);
        my $info = $self->info( $spec, %opts, abi => $abi );
        my $ver  = defined($info) ? $info->version : $spec->version_string;
        die "Cannot resolve version for conan package '" .
            $spec->to_string . "'" .
            ( defined($_last_error) && $_last_error ne '' ? ": $_last_error" : '' ) . "\n"
            unless defined $ver;
        return $self->install_staged(
            name    => $spec->name,
            version => $ver,
            ( defined($info) && defined( $info->description ) ? ( description => $info->description ) : () ),
            ( defined($info) && defined( $info->homepage )    ? ( homepage    => $info->homepage )    : () ),
            ( defined($info) && defined( $info->license )     ? ( license     => $info->license )     : () ),
            kind      => 'library',
            abi       => $abi,
            options   => $spec->options,
            xeno_hash => "conan:$ver",
            builder   => sub ($work) {
                my $stage_dir = $work->{stage};
                my @cmd = ( $bin, 'install', '--requires=' . $spec->name . "/$ver", '-g', 'PkgConfigDeps', '-of=' . $stage_dir, '--build=missing' );
                push @cmd, conan_settings_for($abi);
                $self->run_cmd(@cmd) or die "conan install failed for '" . $spec->to_string . "'\n";
                my %fields = ( pkgconfig_dirs => [$stage_dir] );
                require Xeno::Probe;
                my $probe = Xeno::Probe->new( target_abi => $abi, pkgconfig_dirs => [$stage_dir] );
                my $pc    = eval { $probe->probe_pkgconfig( $spec->name ) };

                if ( !defined $pc && opendir( my $dh, $stage_dir ) ) {
                    my @pcs = sort grep { /\.pc\z/i && -f File::Spec->catfile( $stage_dir, $_ ) } readdir($dh);
                    closedir($dh);
                    if (@pcs) {
                        my @parsed = grep {defined} map {
                            ( my $m = $_ ) =~ s/\.pc\z//i;
                            eval { $probe->probe_pkgconfig($m) };
                        } @pcs;
                        $pc = @parsed > 1 ? $parsed[0]->combine( @parsed[ 1 .. $#parsed ] ) : $parsed[0] if @parsed;
                    }
                }
                if ( defined $pc ) {
                    $fields{include_dirs} = [ $pc->include_dirs ];
                    $fields{lib_dirs}     = [ $pc->lib_dirs ];
                    $fields{defines}      = [ $pc->defines ];
                    $fields{cflags}       = [ $pc->cflags ];
                    $fields{ldflags}      = [ $pc->ldflags ];
                    $fields{frameworks}   = [ $pc->frameworks ];
                    $fields{libs}         = [ $pc->libs ];
                    $fields{shared_libs}  = [ $pc->shared_libs ];
                    $fields{static_libs}  = [ $pc->static_libs ];
                }
                return \%fields;
            }
        );
    }
};
#
1;
