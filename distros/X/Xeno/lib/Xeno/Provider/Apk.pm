use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Apk v0.0.3 : isa(Xeno::Provider::System) {
    use Xeno::Provider;
    use Xeno::Provider::System;
    use Xeno::Spec;
    #
    method id ()             {'apk'}
    method supported_oses () {qw[linux]}

    method available () {
        return false unless $self->supports_os;
        defined $self->find_bin('apk');
    }

    method _info_attempts ($spec) {
        my $bin = $self->find_bin('apk') // return ();
        return ( [ $bin, 'info', '-d', $spec->name ], [ $bin, 'search', '-a', $spec->name ] );
    }

    method _parse_info ( $out, $spec ) {
        my ($ver) = $out =~ /\b\Q@{[ $spec->name ]}\E-([0-9][A-Za-z0-9._+-]*)\b/i;
        return undef unless defined $ver;
        my ($desc) = $out =~ /^\s*description:\s*(.+)/m;
        my ($home) = $out =~ /^\s*url:\s*(\S+)/m;
        my ($lic)  = $out =~ /^\s*license:\s*(.+)/m;
        return { version => $ver, description => $desc, homepage => $home, license => $lic };
    }
    method _install_bin  ($spec) { $self->find_bin('apk') }
    method _install_argv ($spec) { ( 'add', $spec->name ) }
};
#
1;
