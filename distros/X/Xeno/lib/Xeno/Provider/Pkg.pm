use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Pkg v0.0.3 : isa(Xeno::Provider::System) {
    use Xeno::Provider;
    use Xeno::Provider::System;
    use Xeno::Spec;
    #
    method id ()             {'pkg'}
    method supported_oses () {qw[freebsd dragonfly]}

    method available () {
        return false unless $self->supports_os;
        defined $self->find_bin('pkg');
    }
    my sub normalize_freebsd_ver ($raw) {
        return undef unless defined $raw && $raw =~ /\S/;
        ( my $v = $raw )                         =~ s/\A\s+|\s+\z//g;
        $v                                       =~ s/,\d+\z//;         # PORTEPOCH
        $v                                       =~ s/_\d+\z//;         # PORTREVISION
        return $v;
    }

    method _info_attempts ($spec) {
        my $bin = $self->find_bin('pkg') // return ();
        return ( [ $bin, 'rquery', '%v|%w', $spec->name ], [ $bin, 'info', $spec->name ] );
    }

    method _parse_info ( $out, $spec ) {
        my ( $ver, $home );
        if ( $out !~ /^\s*Version\s*:/m && $out =~ /\A([^|\r\n]+)(?:\|([^\r\n]*))?/ ) {
            ( $ver, $home ) = ( $1, $2 );
            $ver = normalize_freebsd_ver($ver);
            return undef unless defined $ver && $ver ne '';
        }
        else {
            ($ver) = $out =~ /^\s*Version\s*:\s*(\S+)/m;
            return undef unless defined $ver;
            ($home) = $out =~ /^\s*WWW\s*:\s*(\S+)/m;
            $ver = normalize_freebsd_ver($ver) // $ver;
        }
        my ($desc) = $out =~ /^\s*Comment\s*:\s*(.+)/m;
        my ($lic)  = $out =~ /^\s*Licenses\s*:\s*(.+)/m;
        return { version => $ver, description => $desc, homepage => $home, license => $lic, env => ( $home ? { XENO_HOMEPAGE => $home } : {} ) };
    }
    method _install_bin  ($spec) { $self->find_bin('pkg') }
    method _install_argv ($spec) { ( 'install', '-y', $spec->name ) }
};
#
1;
