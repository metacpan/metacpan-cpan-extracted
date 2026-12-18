use strict;
use warnings;
use Test::More;
use File::Spec;
use Pod::Checker;

# The POD of every module must parse without errors or warnings.
for my $file ( glob('lib/Acme/Time/*.pm'), 'bin/veggietime' ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open( my $null, '>', File::Spec->devnull ) or die $!;
    $checker->parse_from_file( $file, $null );
    close $null;
    is( $checker->num_errors,   0, "$file: no POD errors" );
    is( $checker->num_warnings, 0, "$file: no POD warnings" );
}

# Every module documents the sections a user looks for.
for my $file ( glob('lib/Acme/Time/*.pm') ) {
    open( my $fh, '<', $file ) or die $!;
    local $/;
    my $text = <$fh>;
    close $fh;
    for my $head (qw(NAME SYNOPSIS DESCRIPTION AUTHOR LICENSE)) {
        like( $text, qr/^=head1 $head\b/m, "$file has $head" );
    }
}

done_testing();
