use strict;
use warnings;
use Test::More;

# Run bin/passover with this perl and the module in lib/.
sub run {
    my @args = @_;
    my $cmd  = join ' ', map { "'$_'" } $^X, '-Ilib', 'bin/passover', @args;
    my $out  = `$cmd 2>&1`;
    return ( $out, $? >> 8 );
}

my ( $out, $rc ) = run('1996');
is( $rc, 0, 'exit 0 for a good year' );
like( $out, qr/^1996$/m,                              'year heading' );
like( $out, qr/Passover\s+1996-04-04 Thursday/,       'Passover 1996' );
like( $out, qr/Rosh Hashanah\s+1996-09-14 Saturday/,  'Rosh Hashanah 1996' );
like( $out, qr/Yom Kippur\s+1996-09-23 Monday/,       'Yom Kippur 1996' );
like( $out, qr/Hanukkah\s+1996-12-06 Friday/,         'Hanukkah 1996' );

( $out, $rc ) = run( '2026', '2027' );
is( $rc, 0, 'two years' );
like( $out, qr/^2026\n.*^2027\n/ms, 'both years are printed' );

( $out, $rc ) = run('abc');
is( $rc, 1, 'exit 1 for a bad year' );
like( $out, qr/^passover: year 'abc' is not an integer$/, 'clear error message' );

( $out, $rc ) = run('10000');
is( $rc, 1, 'exit 1 for a year out of range' );
like( $out, qr/out of range/, 'range message' );

( $out, $rc ) = run('--help');
is( $rc, 0, '--help exits 0' );
like( $out, qr/usage: passover/, '--help prints usage' );

( $out, $rc ) = run();
is( $rc, 0, 'no arguments uses this year' );
my $this_year = (localtime)[5] + 1900;
like( $out, qr/^$this_year$/m, 'the current year' );

done_testing();
