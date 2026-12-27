use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Nuget v0.0.3 : isa(Xeno::Provider) {
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Provider;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Util;
    use Xeno::Version;
    #
    method id ()             {'nuget'}
    method supports_cross () {true}
    method available ()      {true}
    #
    my sub nuget_rid_for ($abi) {
        return undef unless defined $abi;
        my $os       = $abi->os;
        my $arch     = $abi->arch;
        my %arch_map = ( x64 => 'x64', a64 => 'arm64', x86 => 'x86', a32 => 'arm' );
        my $na       = $arch_map{$arch} // $arch;
        return "win-$na"   if $os eq 'windows';
        return "osx-$na"   if $os =~ /\A(?:macosx|darwin)\z/;
        return "linux-$na" if $os eq 'linux';
        return "$os-$na";
    }

    method info ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $pkg     = $spec->name;
        my $lc_pkg  = lc($pkg);
        my $idx_url = "https://api.nuget.org/v3-flatcontainer/$lc_pkg/index.json";
        my $data    = $self->get_json( $idx_url, soft_offline => true );
        return undef unless ref($data) eq 'HASH' && ref( $data->{versions} ) eq 'ARRAY';
        my $best      = $self->select_best_version( $spec, $data->{versions}->@* ) // return undef;
        my $lc_ver    = lc($best);
        my $nupkg_url = "https://api.nuget.org/v3-flatcontainer/$lc_pkg/$lc_ver/$lc_pkg.$lc_ver.nupkg";
        my $abi       = $self->normalize_abi( $opts{abi} );
        return Xeno::Receipt->new(
            name     => $pkg,
            version  => $best,
            kind     => 'library',
            source   => 'sandbox',
            provider => $self->id,
            abi_key  => $abi->abi_key('library'),
            homepage => "https://www.nuget.org/packages/$pkg/$best",
            metadata => { nupkg_url => $nupkg_url }
        );
    }

    method install ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $abi  = $self->normalize_abi( $opts{abi} );
        my $info = $self->info( $spec, %opts, abi => $abi ) // die "NuGet package '" . $spec->to_string . "' not found\n";
        my $ver  = $info->version;
        my $url  = $info->metadata->{nupkg_url} // $info->env->{XENO_NUPKG_URL};
        my $rid  = nuget_rid_for($abi);
        return $self->install_staged(
            name      => $spec->name,
            version   => $ver,
            kind      => 'library',
            abi       => $abi,
            options   => $spec->options,
            xeno_hash => "nuget:$url",
            homepage  => $info->homepage,
            metadata  => { nupkg_url => $url },
            builder   => sub ($work) {
                my $stage_dir = $work->{stage};
                $self->fetch->fetch_and_extract( $url, $stage_dir, format => 'zip' );
                my ( @inc_dirs, @lib_dirs, @bin_dirs, @shared_libs, @static_libs );
                for my $inc_sub ( [ 'build', 'native', 'include' ], ['include'] ) {
                    my $s = File::Spec->catdir( $stage_dir, @$inc_sub );
                    push @inc_dirs, $s if -d $s;
                }
                for my $lib_sub ( ( $rid ? [ 'runtimes', $rid, 'native' ] : () ), [ 'build', 'native', 'lib' ], ['lib'] ) {
                    my $s = File::Spec->catdir( $stage_dir, @$lib_sub );
                    next unless -d $s;
                    push @lib_dirs, $s;
                    opendir my $dh, $s or next;
                    for my $entry ( sort readdir $dh ) {
                        next if $entry eq '.' || $entry eq '..';
                        my $p = File::Spec->catfile( $s, $entry );
                        next unless -f $p;
                        if ( $entry =~ /\.(?:so(?:\..*)?|dylib|dll)\z/i ) {
                            push @shared_libs, $p;
                        }
                        elsif ( $entry =~ /\.(?:a|lib)\z/i ) {
                            push @static_libs, $p;
                        }
                    }
                    closedir $dh;
                }
                my $tools_s = File::Spec->catdir( $stage_dir, 'tools' );
                push @bin_dirs, $tools_s if -d $tools_s;
                return {
                    bin_dirs     => \@bin_dirs,
                    include_dirs => \@inc_dirs,
                    lib_dirs     => \@lib_dirs,
                    shared_libs  => \@shared_libs,
                    static_libs  => \@static_libs
                };
            }
        );
    }
};
#
1;
