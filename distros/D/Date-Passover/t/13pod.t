use strict;
use warnings;
use Test::More;
use File::Spec;

use Date::Passover qw(:all);
use Date::GoldenNumber;

# The POD is valid.
SKIP: {
    eval { require Pod::Checker; 1 } or skip 'Pod::Checker is not installed', 3;
    for my $file ( 'lib/Date/Passover.pm', 'lib/Date/GoldenNumber.pm', 'bin/passover' ) {
        my $checker = Pod::Checker->new( -warnings => 1 );
        open my $null, '>', File::Spec->devnull or die;
        $checker->parse_from_file( $file, $null );
        is( $checker->num_errors, 0, "$file POD has no errors" );
    }
}

# The SYNOPSIS examples give the documented answers.
is_deeply( [ roshhashanah(1997) ], [ 10, 2 ], 'SYNOPSIS: roshhashanah(1997)' );
is( scalar roshhashanah(1997), '1997-10-02', 'SYNOPSIS: object form' );
is_deeply( [ passover(1997) ], [ 4, 22 ], 'SYNOPSIS: passover(1997)' );
is( scalar passover(1997), '1997-04-22', 'SYNOPSIS: passover object' );
is( scalar yomkippur(2026), '2026-09-21', 'SYNOPSIS: yomkippur(2026)' );
is( hanukkah(2026)->dow, 6, 'SYNOPSIS: hanukkah(2026) is a Saturday' );
is( golden(1992), 17, 'SYNOPSIS: golden(1992)' );

# README is derived from the POD.
ok( -s 'README', 'README exists' );

done_testing();
