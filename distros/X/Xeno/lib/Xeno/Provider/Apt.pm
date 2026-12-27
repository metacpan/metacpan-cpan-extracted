use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Apt v0.0.3 : isa(Xeno::Provider::System) {
    use Xeno::Provider;
    use Xeno::Provider::System;
    use Xeno::Spec;
    #
    method id ()             {'apt'}
    method supported_oses () {qw[linux android]}

    method available () {
        return false unless $self->supports_os;
        defined( $self->find_bin('apt-cache') ) && defined( $self->find_bin('apt-get') );
    }

    method _info_attempts ($spec) {
        my $cache = $self->find_bin('apt-cache') // return ();
        return ( [ $cache, 'show', $spec->name ] );
    }

    method _parse_info ( $out, $spec ) {
        my ($ver) = $out =~ /^\s*Version\s*:\s*(\S+)/m;
        return undef unless defined $ver;
        my ($desc) = $out =~ /^\s*Description(?:-[a-z]+)?\s*:\s*(.+)/m;
        my ($home) = $out =~ /^\s*Homepage\s*:\s*(\S+)/m;
        my ($auth) = $out =~ /^\s*Maintainer\s*:\s*(.+)/m;
        return { version => $ver, description => $desc, homepage => $home, authors => ( defined($auth) && $auth ne '' ? [$auth] : [] ) };
    }
    method _install_bin  ($spec) { $self->find_bin('apt-get') }
    method _install_argv ($spec) { ( 'install', '-y', $spec->name ) }
};
#
1;
