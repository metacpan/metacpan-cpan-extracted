package RunChild;

# Runs Perl code in a child process, so a crash fails one test, not the suite.

use strict;
use warnings;

use Exporter 'import';
our @EXPORT = ('run_child');

# list-form piped open is not implemented on MSWin32 before Perl 5.22
if ( $^O eq 'MSWin32' && $] < 5.022 ) {
    require Test2::Tools::Basic;
    Test2::Tools::Basic::skip_all('run_child needs Perl 5.22 or later on MSWin32');
}

# Returns ( $exit_status, $stdout ) of `perl -e $code` with the parent's @INC.
sub run_child {
    my ($code) = @_;
    open( my $fh, '-|', $^X, ( map { "-I$_" } grep { !ref } @INC ), '-e', $code )
        or die "cannot run $^X: $!";
    my $out = do { local $/; <$fh> };
    close $fh;
    return ( $?, defined $out ? $out : '' );
}

1;
