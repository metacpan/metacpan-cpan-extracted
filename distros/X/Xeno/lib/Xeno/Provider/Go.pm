use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Go v0.0.3 : isa(Xeno::Provider) {
    use Config qw[%Config];
    use Cwd;
    use File::Basename qw[dirname];
    use File::Path     qw[make_path];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Provider;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Version;
    #
    field $_last_error = undef;
    #
    method id ()             {'go'}
    method supports_cross () {true}
    method available ()      { defined $self->find_bin('go') }
    #
    my sub go_env_for ($abi) {
        return () unless defined $abi;
        my %os_map   = ( linux => 'linux', windows => 'windows', macosx => 'darwin', freebsd => 'freebsd' );
        my %arch_map = ( x64   => 'amd64', a64     => 'arm64',   x86    => '386',    a32     => 'arm' );
        my %env;
        $env{GOOS}   = $os_map{ $abi->os }     // $abi->os;
        $env{GOARCH} = $arch_map{ $abi->arch } // $abi->arch;
        return %env;
    }
    my sub _looks_like_goroot ($dir) {
        return false unless defined $dir && $dir ne '' && -d $dir;
        return -d File::Spec->catdir( $dir, 'pkg', 'tool' ) && -f File::Spec->catfile( $dir, 'src', 'fmt', 'print.go' );
    }

    method _with_go_env ( $bin, $extra_env = {} ) {
        my %env      = ( %ENV, %$extra_env );
        my $orig_dir = dirname($bin);
        my $real_bin = eval { Cwd::realpath($bin) } // $bin;
        my $goroot   = dirname( dirname($real_bin) );
        if ( !defined( $env{GOROOT} ) && _looks_like_goroot($goroot) ) {
            $env{GOROOT} = $goroot;
        }
        my $eff_goroot = $env{GOROOT} // ( _looks_like_goroot($goroot) ? $goroot : undef );
        if ( defined($eff_goroot) && !-f File::Spec->catfile( $eff_goroot, 'go.env' ) ) {
            $env{GOPROXY} = 'https://proxy.golang.org,direct' if !defined( $env{GOPROXY} ) || $env{GOPROXY} !~ /\S/;
            $env{GOSUMDB} = 'sum.golang.org'                  if !defined( $env{GOSUMDB} ) || $env{GOSUMDB} !~ /\S/;
        }
        my $sep = Xeno::Util::is_windows_os($^O)            ? ';'                             : $Config{path_sep};
        my @cur = defined( $env{PATH} ) && $env{PATH} ne '' ? split( /\Q$sep\E/, $env{PATH} ) : ();
        $env{PATH} = join( $sep, Xeno::Util::dedup_first( $orig_dir, @cur ) );
        return \%env;
    }

    method _capture_go ( $bin, @args ) {
        $_last_error = undef;
        if ( ref( $self->cmd_runner ) eq 'CODE' ) {
            return $self->capture( $bin, @args );
        }
        local %ENV = $self->_with_go_env($bin)->%*;
        state $seq = 0;
        my $tmp_log = File::Spec->catfile( File::Spec->tmpdir, "xeno_go_$$." . ( ++$seq ) . ".log" );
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

    method info ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $bin = $self->find_bin('go') // return undef;
        my $mod = $spec->name;
        my $abi = $self->normalize_abi( $opts{abi} );
        if ( $spec->has_version && $spec->version->is_ref ) {
            return Xeno::Receipt->new(
                name     => $mod,
                version  => $spec->version->git_ref,
                kind     => 'binary',
                source   => 'sandbox',
                provider => $self->id,
                abi_key  => $abi->abi_key('binary'),
                homepage => "https://$mod",
                metadata => { go_tag => $spec->version->git_ref }
            );
        }
        my ( $out, $rc ) = $self->_capture_go( $bin, 'list', '-m', '-versions', $mod );
        return undef if $rc != 0 || $out !~ /\S/;
        my ( undef, @tags ) = split /\s+/, trim($out);
        if ( !@tags ) {
            my ( $lout, $lrc ) = $self->_capture_go( $bin, 'list', '-m', $mod . '@latest' );
            return undef if $lrc != 0;
            if ( $lout =~ /\A\S+\s+(\S+)/ ) {
                push @tags, $1;
            }
        }
        return undef unless @tags;
        my %raw_for_clean;
        for my $tag (@tags) {
            ( my $clean = $tag ) =~ s/\A[vV](?=\d)//;
            $raw_for_clean{$clean} //= $tag;
        }
        my $best_clean = $self->select_best_version( $spec, keys %raw_for_clean ) // return undef;
        return Xeno::Receipt->new(
            name     => $mod,
            version  => $best_clean,
            kind     => 'binary',
            source   => 'sandbox',
            provider => $self->id,
            abi_key  => $abi->abi_key('binary'),
            homepage => "https://$mod",
            metadata => { go_tag => $raw_for_clean{$best_clean} }
        );
    }

    method install ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $bin  = $self->find_bin('go') // die "Provider 'go' is not available\n";
        my $abi  = $self->normalize_abi( $opts{abi} );
        my $host = Xeno::ABI->host_abi;
        my $info = $self->info( $spec, %opts, abi => $abi )
            // die "Go module '" . $spec->to_string . "' not found" . ( defined($_last_error) && $_last_error ne '' ? ": $_last_error" : '' ) . "\n";
        my $tag = $info->metadata->{go_tag} // $info->env->{XENO_GO_TAG} // ( 'v' . $info->version );
        return $self->install_staged(
            name      => $spec->name,
            version   => $info->version,
            kind      => 'binary',
            abi       => $abi,
            options   => $spec->options,
            xeno_hash => "go:$tag",
            homepage  => $info->homepage,
            metadata  => { go_tag => $tag },
            builder   => sub ($work) {
                my $stage_dir = $work->{stage};
                my $bin_dir   = File::Spec->catdir( $stage_dir, 'bin' );
                make_path($bin_dir);
                my %extra = ( GOBIN => $bin_dir );
                if ( $abi->is_cross($host) ) {
                    %extra = ( %extra, go_env_for($abi) );
                }
                local %ENV = $self->_with_go_env( $bin, \%extra )->%*;
                $self->run_cmd( $bin, 'install', $spec->name . '@' . $tag ) or die "go install failed for '" . $spec->to_string . "'\n";
                return { bin_dirs => [$bin_dir] };
            }
        );
    }
};
#
1;
