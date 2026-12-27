use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Uv v0.0.3 : isa(Xeno::Provider) {
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Provider;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Util;
    use Xeno::Version;
    method id ()             {'uv'}
    method supports_cross () {false}

    method uv_bin () {
        return $self->bin_path if defined $self->bin_path;
        return $self->find_bin('uv');
    }

    method python_bin () {
        return $self->find_bin('python3') // $self->find_bin('python');
    }

    method available () {
        return defined( $self->uv_bin );
    }

    method info ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        return undef                     unless $self->available;
        my $pkg  = $spec->name;
        my $url  = "https://pypi.org/pypi/$pkg/json";
        my $data = $self->get_json( $url, soft_offline => true );
        return undef unless ref($data) eq 'HASH';
        my @vers = keys( ( $data->{releases} // {} )->%* );
        push @vers, $data->{info}{version} if !@vers && defined $data->{info}{version};
        my $best   = $self->select_best_version( $spec, @vers ) // return undef;
        my $abi    = $self->normalize_abi( $opts{abi} );
        my $info_h = $data->{info}     // {};
        my $author = $info_h->{author} // $info_h->{author_email};
        return Xeno::Receipt->new(
            name        => $pkg,
            version     => $best,
            kind        => 'binary',
            source      => 'sandbox',
            provider    => $self->id,
            abi_key     => $abi->abi_key('binary'),
            description => $info_h->{summary},
            homepage    => $info_h->{home_page} // $info_h->{project_url},
            license     => $info_h->{license},
            authors     => [ defined($author) && $author ne '' ? ($author) : () ]
        );
    }

    method install ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec)                        unless $spec isa Xeno::Spec;
        die "Provider 'uv' requires 'uv' or 'python' on PATH\n" unless $self->available;
        my $abi  = $self->normalize_abi( $opts{abi} );
        my $info = $self->info( $spec, %opts, abi => $abi ) // die "PyPI package '" . $spec->to_string . "' not found\n";
        my $ver  = $info->version;
        return $self->install_staged(
            name        => $spec->name,
            version     => $ver,
            kind        => 'binary',
            abi         => $abi,
            options     => $spec->options,
            xeno_hash   => "pypi:$ver",
            description => $info->description,
            homepage    => $info->homepage,
            license     => $info->license,
            authors     => [ $info->authors ],
            builder     => sub ($work) {
                my $stage_dir = $work->{stage};
                my $is_win    = $abi->is_windows;
                my @cand_dirs = grep { -d $_ } ( File::Spec->catdir( $stage_dir, 'Scripts' ), File::Spec->catdir( $stage_dir, 'bin' ) );
                my $bin_dir   = $cand_dirs[0] // File::Spec->catdir( $stage_dir, $is_win ? 'Scripts' : 'bin' );
                my $vpy       = File::Spec->catfile( $bin_dir, ( $is_win ? 'python.exe' : 'python' ) );
                if ( my $uv = $self->uv_bin ) {
                    $self->run_cmd( $uv, 'venv', $stage_dir ) or die "uv venv failed\n";
                    $self->run_cmd( $uv, 'pip', 'install', '--python', $vpy, $spec->name . "==$ver" ) or
                        die "uv pip install failed for '" . $spec->to_string . "'\n";
                }
                else {
                    my $py = $self->python_bin;
                    $self->run_cmd( $py, '-m', 'venv', $stage_dir ) or die "python -m venv failed\n";
                    $self->run_cmd( $vpy, '-m', 'pip', 'install', $spec->name . "==$ver" ) or
                        die "pip install failed for '" . $spec->to_string . "'\n";
                }
                my @bin_dirs = Xeno::Util::dedup_first( grep { -d $_ }
                        ( File::Spec->catdir( $stage_dir, 'Scripts' ), File::Spec->catdir( $stage_dir, 'bin' ) ) );
                return { bin_dirs => \@bin_dirs };
            }
        );
    }
};
#
1;
