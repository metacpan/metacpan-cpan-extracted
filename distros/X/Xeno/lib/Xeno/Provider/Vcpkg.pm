use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Vcpkg v0.0.3 : isa(Xeno::Provider) {
    use File::Basename qw[dirname];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Provider;
    use Xeno::Receipt;
    use Xeno::Spec;
    #
    method id ()             {'vcpkg'}
    method supports_cross () {true}
    method available ()      { defined $self->find_bin('vcpkg') }

    method search ( $query, %opts ) {
        my $bin = $self->find_bin('vcpkg') // return ();
        ( my $q = $query // '' ) =~ s/[*?]//g;
        my ( $out, $rc ) = $self->capture( $bin, 'search', $q );
        return () if $rc != 0 || $out !~ /\S/;
        my @hits;
        for my $line ( split /\r?\n/, $out ) {
            next if $line =~ /\A\s*(?:The result|If your|---|#|\z)/i;
            if ( $line =~ /\A([A-Za-z0-9._+-]+)\s{2,}(\S+)\s{2,}(.+?)\s*\z/ ) {
                push @hits, { name => $1, version => $2, description => $3, provider => 'vcpkg', repo => 'vcpkg' };
            }
        }
        return @hits;
    }
    my sub vcpkg_triplet ( $spec, $abi ) {
        return $spec->name if $spec->name =~ /:/;
        return $spec->name unless defined $abi;
        return $spec->name . ':' . $abi->vcpkg_triplet;
    }

    method info ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $bin = $self->find_bin('vcpkg') // return undef;
        my ( $out, $rc ) = $self->capture( $bin, 'search', $spec->name );
        return undef if $rc != 0 || $out !~ /\S/;
        my ( $ver, $desc ) = $out =~ /\A\Q@{[$spec->name]}\E\s+(\S+)(?:\s+(.+))?/m;
        return undef unless defined $ver;
        ( my $clean_ver = $ver ) =~ s/#\d+\z//;
        return undef if $spec->has_version && !eval { $spec->matches_version($clean_ver) };
        my $abi = $opts{abi} // Xeno::ABI->host_abi;
        return Xeno::Receipt->new(
            name        => $spec->name,
            version     => $clean_ver,
            kind        => 'library',
            source      => 'sandbox',
            provider    => $self->id,
            abi_key     => $abi->abi_key('library'),
            description => $desc
        );
    }

    method install ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $bin  = $self->find_bin('vcpkg') // die "Provider 'vcpkg' is not available\n";
        my $abi  = $opts{abi}               // Xeno::ABI->host_abi;
        my $info = $self->info( $spec, %opts, abi => $abi )
            // die "Package '" . $spec->to_string . "' is unavailable or fails version constraint in vcpkg\n";
        my $triplet_name = vcpkg_triplet( $spec, $abi );
        my ($triplet) = $triplet_name =~ /:(.+)\z/;
        $triplet //= $abi->vcpkg_triplet;
        $self->run_cmd( $bin, 'install', $triplet_name ) or die "vcpkg failed to install '" . $spec->name . "'\n";
        my $vcpkg_root = $ENV{VCPKG_ROOT} // dirname($bin);
        my @cand_roots = ( File::Spec->catdir( '.', 'vcpkg_installed', $triplet ), File::Spec->catdir( $vcpkg_root, 'installed', $triplet ) );
        my ($prefix)   = grep { defined($_) && -d $_ } @cand_roots;

        if ( defined $prefix ) {
            require Xeno::Build;
            my $scanned = Xeno::Build->new->scan_stage( $prefix, $abi, $info->kind );
            return Xeno::Receipt->new(
                %{ $info->to_hash },
                prefix            => $prefix,
                bin_dirs          => $scanned->{bin_dirs},
                include_dirs      => $scanned->{include_dirs},
                lib_dirs          => $scanned->{lib_dirs},
                pkgconfig_dirs    => $scanned->{pkgconfig_dirs},
                cmake_prefix_dirs => $scanned->{cmake_prefix_dirs},
                shared_libs       => $scanned->{shared_libs},
                static_libs       => $scanned->{static_libs},
                libs              => $scanned->{libs}
            );
        }
        return $info;
    }
};
#
1;
