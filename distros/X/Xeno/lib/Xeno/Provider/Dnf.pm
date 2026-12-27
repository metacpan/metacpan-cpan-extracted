use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Dnf v0.0.3 : isa(Xeno::Provider::System) {
    use Xeno::Provider;
    use Xeno::Provider::System;
    use Xeno::Spec;
    #
    method id ()             {'dnf'}
    method supported_oses () {qw[linux]}

    method dnf_bin () {
        return $self->bin_path if defined $self->bin_path && $self->bin_path ne '';
        return $self->find_bin('dnf') // $self->find_bin('yum');
    }

    method available () {
        return false unless $self->supports_os;
        defined $self->dnf_bin;
    }

    method _info_attempts ($spec) {
        my $bin = $self->dnf_bin // return ();
        return ( [ $bin, 'info', $spec->name ] );
    }

    method _parse_info ( $out, $spec ) {
        my ($ver) = $out =~ /^\s*Version\s*:\s*(\S+)/m;
        return undef unless defined $ver;
        my ($rel)  = $out =~ /^\s*Release\s*:\s*(\S+)/m;
        my $full   = defined $rel ? "$ver-$rel" : $ver;
        my ($sum)  = $out =~ /^\s*Summary\s*:\s*(.+)/m;
        my ($home) = $out =~ /^\s*URL\s*:\s*(\S+)/m;
        my ($lic)  = $out =~ /^\s*License\s*:\s*(.+)/m;
        return { version => $full, description => $sum, homepage => $home, license => $lic };
    }
    method _install_bin  ($spec) { $self->dnf_bin }
    method _install_argv ($spec) { ( 'install', '-y', $spec->name ) }
};
#
1;
