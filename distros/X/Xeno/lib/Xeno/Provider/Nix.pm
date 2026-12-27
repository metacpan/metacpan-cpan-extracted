use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Nix v0.0.3 : isa(Xeno::Provider::System) {
    use File::Spec;
    use Xeno::Provider;
    use Xeno::Provider::System;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Util;
    #
    method id ()             {'nix'}
    method supported_oses () {qw[linux macosx]}

    method available () {
        return false unless $self->supports_os;
        defined $self->find_bin('nix');
    }

    method _info_attempts ($spec) {
        my $bin = $self->find_bin('nix') // return ();
        return ( [ $bin, 'search', 'nixpkgs#' . $spec->name, '--json' ], [ $bin, 'eval', '--raw', 'nixpkgs#' . $spec->name . '.version' ] );
    }

    method _parse_info ( $out, $spec ) {
        if ( $out =~ /\A\s*\{/ ) {
            my $data;
            try { $data = Xeno::Util::decode_json( $out, utf8 => ( utf8::is_utf8($out) ? false : true ) ) } catch ($e) {
                return undef
            };
            return undef unless ref($data) eq 'HASH';
            my $pkg = $spec->name;
            for my $k ( sort keys %$data ) {
                my $entry = $data->{$k};
                next unless ref($entry) eq 'HASH';
                if ( ( $entry->{pname} // '' ) eq $pkg || $k =~ /\.\Q$pkg\E\z/ ) {
                    return undef unless defined $entry->{version} && $entry->{version} =~ /\S/;
                    return { version => $entry->{version}, description => $entry->{description} };
                }
            }
            return undef;
        }
        my $ver = $self->trim_text($out);
        return undef unless defined $ver && $ver =~ /\S/;
        return { version => $ver };
    }

    method install ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $abi  = $self->normalize_abi( $opts{abi} );
        my $info = $self->info( $spec, %opts, abi => $abi )
            // die "Nix package '" . $spec->to_string . "' not found or fails its version constraint\n";
        my $bin = $self->find_bin('nix') // die "Provider 'nix' is not available\n";
        my ( $out, $rc ) = $self->capture( $bin, 'build', '--no-link', '--print-out-paths', 'nixpkgs#' . $spec->name );
        die "nix build failed for '" . $spec->name . "'\n" unless $rc == 0 && $out =~ /\S/;
        my ($prefix) = split /\r?\n/, $self->trim_text($out);
        my ( @bin_dirs, @inc_dirs, @lib_dirs, @pc_dirs );

        if ( defined $prefix && -d $prefix ) {
            my $b = File::Spec->catdir( $prefix, 'bin' );
            push @bin_dirs, $b if -d $b;
            my $i = File::Spec->catdir( $prefix, 'include' );
            push @inc_dirs, $i if -d $i;
            my $l = File::Spec->catdir( $prefix, 'lib' );
            if ( -d $l ) {
                push @lib_dirs, $l;
                my $pc = File::Spec->catdir( $l, 'pkgconfig' );
                push @pc_dirs, $pc if -d $pc;
            }
        }
        my $kind = ( @lib_dirs || @inc_dirs ) ? 'library' : 'binary';
        return Xeno::Receipt->new(
            name           => $spec->name,
            description    => $info->description,
            version        => $info->version,
            kind           => $kind,
            source         => 'sandbox',
            provider       => $self->id,
            abi_key        => $abi->abi_key($kind),
            prefix         => $prefix,
            bin_dirs       => \@bin_dirs,
            include_dirs   => \@inc_dirs,
            lib_dirs       => \@lib_dirs,
            pkgconfig_dirs => \@pc_dirs
        );
    }
};
#
1;
