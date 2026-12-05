package App::PPerlbrew::Patchperl;
use strict;
use warnings;
use 5.008;

use App::PPerlbrew::Path::Root;

use Exporter 'import';
our @EXPORT_OK = qw(maybe_patchperl);

sub maybe_patchperl {
    my App::PPerlbrew::Path::Root $pperlbrew_root = shift;
    return (
        maybe_patchperl_in_app_root($pperlbrew_root) ||
        maybe_patchperl_in_system()
    );
}

sub maybe_patchperl_in_app_root {
    my App::PPerlbrew::Path::Root $pperlbrew_root = shift;
    my $patchperl = $pperlbrew_root->bin("patchperl");

    if (-x $patchperl && -f _) {
        return $patchperl;
    } else {
        return undef;
    }
}

sub maybe_patchperl_in_system {
    my $exit_status = system('patchperl --version >/dev/null 2>&1');

    if ($exit_status == 0) {
        return "patchperl"
    } else {
        return undef;
    }
}

1;
