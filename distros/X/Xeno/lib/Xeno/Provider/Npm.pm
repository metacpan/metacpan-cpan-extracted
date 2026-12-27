use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Npm v0.0.3 : isa(Xeno::Provider) {
    use File::Basename qw[basename];
    use File::Path qw[make_path];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Provider;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Util;
    use Xeno::Version;
    #
    method id ()             {'npm'}
    method supports_cross () {false}

    method node_pm_bin () {
        return $self->bin_path if defined $self->bin_path;
        return $self->find_bin('npm') // $self->find_bin('bun');
    }
    method available () { defined $self->node_pm_bin }

    method info ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $bin = $self->node_pm_bin // return undef;
        my $pkg = $spec->name;
        my ( @vers, $desc, $home, $license, $author );
        my $data = $self->get_json( "https://registry.npmjs.org/$pkg", soft_offline => true );
        if ( ref($data) eq 'HASH' ) {
            @vers    = keys( ( $data->{versions} // {} )->%* );
            $desc    = $data->{description};
            $home    = $data->{homepage};
            $license = $data->{license};
            my $aut = $data->{author};
            $author = ref($aut) eq 'HASH' ? $aut->{name} : $aut;
        }
        if ( !@vers && basename($bin) !~ /\Abun/i ) {
            my ( $out, $rc ) = $self->capture( $bin, 'view', $pkg, 'versions', '--json' );
            if ( $rc == 0 && $out =~ /\S/ ) {
                my $decoded;
                try { $decoded = Xeno::Util::decode_json( $out, utf8 => ( utf8::is_utf8($out) ? false : true ) ) } catch ($e) {
                    $decoded = undef
                };
                if ( ref($decoded) eq 'ARRAY' ) {
                    @vers = $decoded->@*;
                }
                elsif ( defined $decoded && !ref($decoded) ) {
                    @vers = ($decoded);
                }
            }
        }
        return undef unless @vers;
        my $best = $self->select_best_version( $spec, @vers ) // return undef;
        my $abi  = $self->normalize_abi( $opts{abi} );
        return Xeno::Receipt->new(
            name        => $pkg,
            version     => $best,
            kind        => 'binary',
            source      => 'sandbox',
            provider    => $self->id,
            abi_key     => $abi->abi_key('binary'),
            description => $desc,
            homepage    => $home,
            license     => $license,
            authors     => [ defined($author) && $author ne '' ? ($author) : () ]
        );
    }

    method install ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $bin  = $self->node_pm_bin // die "Provider 'npm'/'bun' requires 'npm' or 'bun' on PATH\n";
        my $abi  = $self->normalize_abi( $opts{abi} );
        my $info = $self->info( $spec, %opts, abi => $abi ) // die "npm package '" . $spec->to_string . "' not found\n";
        my $ver  = $info->version;
        return $self->install_staged(
            name        => $spec->name,
            version     => $ver,
            kind        => 'binary',
            abi         => $abi,
            options     => $spec->options,
            xeno_hash   => "npm:$ver",
            description => $info->description,
            homepage    => $info->homepage,
            license     => $info->license,
            authors     => [ $info->authors ],
            builder     => sub ($work) {
                my $stage_dir = $work->{stage};
                make_path($stage_dir);
                if ( basename($bin) =~ /\Abun/i ) {
                    my $pkg_json = File::Spec->catfile( $stage_dir, 'package.json' );
                    Xeno::Util::write_text( $pkg_json, "{}\n" ) unless -f $pkg_json;
                    $self->run_cmd( $bin, 'add', '--cwd', $stage_dir, $spec->name . '@' . $ver ) or
                        die "bun add failed for '" . $spec->to_string . "'\n";
                }
                else {
                    $self->run_cmd( $bin, 'install', '--no-save', '--prefix', $stage_dir, $spec->name . '@' . $ver ) or
                        die "npm install failed for '" . $spec->to_string . "'\n";
                }
                return { bin_dirs => [ File::Spec->catdir( $stage_dir, 'node_modules', '.bin' ) ] };
            }
        );
    }
};
#
1;
