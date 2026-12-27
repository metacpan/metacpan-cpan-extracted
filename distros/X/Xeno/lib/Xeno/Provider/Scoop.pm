use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Scoop v0.0.3 : isa(Xeno::Provider) {
    use File::Spec;
    use Xeno::Provider;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Util;
    #
    method id ()                 {'scoop'}
    method is_system_mutating () {false}
    method supports_cross ()     {false}
    method supported_oses ()     {qw[windows]}

    method scoop_bin () {
        return $self->bin_path if defined $self->bin_path && $self->bin_path ne '';
        return undef unless $^O eq 'MSWin32';
        my $bin = $self->find_bin('scoop');
        return $bin if defined $bin;
        if ( my $user = $ENV{USERPROFILE} ) {
            my $shim = File::Spec->catfile( $user, 'scoop', 'shims', 'scoop.cmd' );
            return $shim if -f $shim;
        }
        return undef;
    }

    method scoop_root () {
        return $ENV{SCOOP}                                      if defined $ENV{SCOOP} && $ENV{SCOOP} ne '';
        return File::Spec->catdir( $ENV{USERPROFILE}, 'scoop' ) if $ENV{USERPROFILE};
        return undef;
    }
    method available () { defined $self->scoop_bin }

    method info ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        return undef                     unless $self->supports_os( $opts{abi} ? $opts{abi}->os : undef );
        my $bin = $self->scoop_bin // return undef;
        my $abi = $opts{abi}       // Xeno::ABI->host_abi;
        my ( $out, $rc ) = $self->capture( $bin, 'cat', $spec->name );
        my ( $ver, $home );
        if ( $rc == 0 && $out =~ /\A\s*\{/ ) {
            my $manifest;
            try { $manifest = Xeno::Util::decode_json( $out, utf8 => ( utf8::is_utf8($out) ? false : true ) ) } catch ($e) {
                $manifest = undef
            };
            if ( ref($manifest) eq 'HASH' ) {
                $ver  = $manifest->{version};
                $home = $manifest->{homepage};
            }
        }
        if ( !defined $ver ) {
            ( $out, $rc ) = $self->capture( $bin, 'info', $spec->name );
            return undef if $rc != 0 || $out !~ /\S/;
            ($ver)  = $out =~ /Version\s*:\s*(\S+)/i;
            ($home) = $out =~ /Website\s*:\s*(\S+)/i;
        }
        return undef unless defined $ver && $ver =~ /\S/;
        if ( $spec->has_version ) {
            my $norm = $self->normalize_version($ver) // $ver;
            return undef unless $spec->matches_version($norm);
        }
        my $root = $self->scoop_root;
        my $dir  = defined($root) ? File::Spec->catdir( $root, 'apps', $spec->name, 'current' ) : undef;
        return Xeno::Receipt->new(
            name     => $spec->name,
            version  => $ver,
            kind     => 'binary',
            source   => 'sandbox',
            provider => $self->id,
            abi_key  => $abi->abi_key('binary'),
            prefix   => ( defined($dir) && -d $dir ? $dir : undef ),
            homepage => $home
        );
    }

    method search ( $query, %opts ) {
        my $bin = $self->scoop_bin // return ();
        ( my $q = $query // '' ) =~ s/[*?]//g;
        my ( $out, $rc ) = $self->capture( $bin, 'search', $q );
        return () if $rc != 0 || $out !~ /\S/;
        my @hits;
        for my $line ( split /\r?\n/, $out ) {
            next if $line =~ /\A\s*(?:Name|----|\z|Results from)/i;
            if ( $line =~ /\A\s*([A-Za-z0-9._-]+)\s+(\S+)\s+(\S+)/ ) {
                push @hits, { name => $1, version => $2, provider => 'scoop', repo => $3 };
            }
        }
        return @hits;
    }

    method install ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $bin  = $self->scoop_bin            // die "Provider 'scoop' is not available\n";
        my $info = $self->info( $spec, %opts ) // die "Package '" . $spec->to_string . "' not found in scoop\n";
        $self->run_cmd( $bin, 'install', $spec->name ) or die "scoop failed to install '" . $spec->name . "'\n";
        my $abi     = $opts{abi} // Xeno::ABI->host_abi;
        my $root    = $self->scoop_root;
        my $app_dir = defined($root) ? File::Spec->catdir( $root, 'apps', $spec->name, 'current' ) : undef;
        my $shims   = defined($root) ? File::Spec->catdir( $root, 'shims' ) : undef;
        my @bin_dirs;
        push @bin_dirs, $app_dir if defined $app_dir && -d $app_dir;
        push @bin_dirs, $shims   if defined $shims   && -d $shims;
        return Xeno::Receipt->new(
            name        => $spec->name,
            version     => $info->version,
            kind        => 'binary',
            source      => 'sandbox',
            provider    => $self->id,
            abi_key     => $abi->abi_key('binary'),
            prefix      => ( defined($app_dir) && -d $app_dir ? $app_dir : undef ),
            bin_dirs    => \@bin_dirs,
            description => $info->description,
            homepage    => $info->homepage,
            license     => $info->license
        );
    }
};
#
1;
