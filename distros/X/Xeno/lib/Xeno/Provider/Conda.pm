use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Conda v0.0.3 : isa(Xeno::Provider) {
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Provider;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Util;
    use Xeno::Version;
    #
    method id ()             {'conda'}
    method supports_cross () {true}
    #
    my sub conda_platform_for ($abi) {
        return undef unless defined $abi;
        my $os   = $abi->os;
        my $arch = $abi->arch;
        if ( $os eq 'linux' ) {
            return
                $arch eq 'a64'     ? 'linux-aarch64' :
                $arch eq 'a32'     ? 'linux-armv7l' :
                $arch eq 'x86'     ? 'linux-32' :
                $arch eq 'ppc64le' ? 'linux-ppc64le' :
                $arch eq 'r64'     ? 'linux-riscv64' :
                $arch eq 's390x'   ? 'linux-s390x' :
                'linux-64';
        }
        elsif ( $os eq 'windows' ) {
            return $arch eq 'a64' ? 'win-arm64' : $arch eq 'x86' ? 'win-32' : 'win-64';
        }
        elsif ( $os =~ /\A(?:macosx|darwin)\z/ ) {
            return $arch eq 'a64' ? 'osx-arm64' : 'osx-64';
        }
        return "$os-$arch";
    }

    method conda_bin () {
        return $self->bin_path if defined $self->bin_path;
        return $self->find_bin('micromamba') // $self->find_bin('mamba') // $self->find_bin('conda');
    }
    method available () { defined $self->conda_bin }

    method info ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $bin = $self->conda_bin // return undef;
        my ( $out, $rc ) = $self->capture( $bin, 'search', '--json', '-c', 'conda-forge', $spec->name );
        if ( $rc != 0 || $out !~ /\S/ ) {
            ( $out, $rc ) = $self->capture( $bin, 'repoquery', 'search', '--json', '-c', 'conda-forge', $spec->name );
        }
        return undef if $rc != 0 || $out !~ /\S/;
        my $data;
        try { $data = Xeno::Util::decode_json( $out, utf8 => ( utf8::is_utf8($out) ? false : true ) ) } catch ($e) {
            return undef
        };
        return undef unless defined $data;
        my @records;
        if ( ref($data) eq 'HASH' ) {
            if ( ref( $data->{result} ) eq 'HASH' && ref( $data->{result}{pkgs} ) eq 'ARRAY' ) {
                @records = $data->{result}{pkgs}->@*;
            }
            elsif ( ref( $data->{ $spec->name } ) eq 'ARRAY' ) {
                @records = $data->{ $spec->name }->@*;
            }
            else {
                for my $k ( keys %$data ) {
                    push @records, $data->{$k}->@* if ref( $data->{$k} ) eq 'ARRAY';
                }
            }
        }
        elsif ( ref($data) eq 'ARRAY' ) {
            @records = @$data;
        }
        my $abi  = $self->normalize_abi( $opts{abi} );
        my $plat = conda_platform_for($abi);
        my %versions;
        my %rec_by_ver;
        for my $r (@records) {
            next unless ref($r) eq 'HASH';
            if ( defined( $r->{name} ) && lc( $r->{name} ) ne lc( $spec->name ) ) {
                next;
            }
            if ( defined( $r->{subdir} ) && $r->{subdir} ne '' && defined $plat ) {
                next unless $r->{subdir} eq $plat || $r->{subdir} eq 'noarch';
            }
            my $v = $r->{version};
            next unless defined $v && $v =~ /\S/;
            $versions{$v} = true;
            $rec_by_ver{$v} //= $r;
        }
        my $best     = $self->select_best_version( $spec, keys %versions ) // return undef;
        my $best_rec = $rec_by_ver{$best}                                  // {};
        return Xeno::Receipt->new(
            name        => $spec->name,
            version     => $best,
            kind        => 'library',
            source      => 'sandbox',
            provider    => $self->id,
            abi_key     => $abi->abi_key('library'),
            description => $best_rec->{summary},
            homepage    => $best_rec->{home},
            license     => $best_rec->{license}
        );
    }

    method install ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $bin  = $self->conda_bin // die "Provider 'conda' is not available\n";
        my $abi  = $self->normalize_abi( $opts{abi} );
        my $info = $self->info( $spec, %opts, abi => $abi );
        my $ver  = defined($info) ? $info->version : $spec->version_string;
        return $self->install_staged(
            name    => $spec->name,
            version => ( $ver // 'latest' ),
            kind    => 'library',
            abi     => $abi,
            ( defined($info) && defined( $info->description ) ? ( description => $info->description ) : () ),
            ( defined($info) && defined( $info->homepage )    ? ( homepage    => $info->homepage )    : () ),
            ( defined($info) && defined( $info->license )     ? ( license     => $info->license )     : () ),
            options   => $spec->options,
            xeno_hash => "conda:" . ( $ver // 'latest' ),
            builder   => sub ($work) {
                my $stage_dir = $work->{stage};
                my @cmd       = ( $bin, 'create', '-y', '-c', 'conda-forge', '-p', $stage_dir );
                my $plat      = conda_platform_for($abi);
                push @cmd, '--platform', $plat if defined $plat;
                my $pkg_req = $spec->name . ( defined $ver ? "=$ver" : '' );
                push @cmd, $pkg_req;
                $self->run_cmd(@cmd) or die "conda create failed for '" . $spec->to_string . "'\n";
                my ( @bin_dirs, @inc_dirs, @lib_dirs, @pc_dirs );

                if ( $abi->is_windows ) {
                    for my $dir (
                        File::Spec->catdir( $stage_dir, 'Scripts' ),
                        File::Spec->catdir( $stage_dir, 'Library', 'bin' ),
                        File::Spec->catdir( $stage_dir, 'bin' ), $stage_dir
                    ) {
                        push @bin_dirs, $dir if -d $dir;
                    }
                    for my $dir ( File::Spec->catdir( $stage_dir, 'Library', 'include' ), File::Spec->catdir( $stage_dir, 'include' ) ) {
                        push @inc_dirs, $dir if -d $dir;
                    }
                    for my $dir ( File::Spec->catdir( $stage_dir, 'Library', 'lib' ), File::Spec->catdir( $stage_dir, 'lib' ) ) {
                        push @lib_dirs, $dir if -d $dir;
                        my $pc = File::Spec->catdir( $dir, 'pkgconfig' );
                        push @pc_dirs, $pc if -d $pc;
                    }
                }
                else {
                    push @bin_dirs, File::Spec->catdir( $stage_dir, 'bin' )     if -d File::Spec->catdir( $stage_dir, 'bin' );
                    push @inc_dirs, File::Spec->catdir( $stage_dir, 'include' ) if -d File::Spec->catdir( $stage_dir, 'include' );
                    for my $sub (qw[lib lib64]) {
                        my $d = File::Spec->catdir( $stage_dir, $sub );
                        if ( -d $d ) {
                            push @lib_dirs, $d;
                            my $pc = File::Spec->catdir( $d, 'pkgconfig' );
                            push @pc_dirs, $pc if -d $pc;
                        }
                    }
                }
                return { bin_dirs => \@bin_dirs, include_dirs => \@inc_dirs, lib_dirs => \@lib_dirs, pkgconfig_dirs => \@pc_dirs };
            }
        );
    }
};
#
1;
