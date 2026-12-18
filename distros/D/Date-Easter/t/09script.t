use strict;
use warnings;
use Test::More;
use File::Spec;

# Run bin/easter with the perl running this test, against lib/.
my $script = File::Spec->catfile( 'bin', 'easter' );
my $lib    = File::Spec->catdir('lib');

sub run {
    my @args = @_;
    my $err  = File::Spec->catfile( File::Spec->tmpdir, "easter-test-$$.err" );
    open( my $pipe, '-|', "\"$^X\" -I\"$lib\" \"$script\" @args 2>\"$err\"" ) or die "cannot run $script: $!";
    my $out = do { local $/; <$pipe> };
    close $pipe;
    my $status = $? >> 8;
    open( my $fh, '<', $err ) or die "$err: $!";
    my $error = do { local $/; <$fh> };
    close $fh;
    unlink $err;
    return ( $out, $error, $status );
}

my ( $out, $err, $status ) = run('1983');
is( $out,
    "In 1983, Easter falls on April 3 in the Gregorian reckoning,\nand on May 8 in the Orthodox reckoning.\n\n",
    'easter 1983 prints both calendars, as it always did' );
is( $err, '', 'with nothing on standard error' );
is( $status, 0, 'and a good exit status' );

( $out, $err, $status ) = run();
like( $out, qr/^This year, Easter falls on \w+ \d+ in the Gregorian reckoning,\nand on \w+ \d+ in the Orthodox reckoning\.\n\n\z/,
    'with no year it uses this year' );

( $out, $err, $status ) = run( '2026', '2027' );
like( $out, qr/^In 2026, .*April 5 .*April 12.*^In 2027, .*March 28 .*May 2/ms, 'two years' );

( $out, $err, $status ) = run( '--iso', '2026' );
is( $out, "2026-04-05 gregorian\n2026-04-12 orthodox\n", '--iso' );
( $out, $err, $status ) = run( '-i', '-c', 'orthodox', '2100' );
is( $out, "2100-05-02\n", '-i -c orthodox' );
( $out, $err, $status ) = run( '-i', '--calendar=julian', '2100' );
is( $out, "2100-04-18\n", '--calendar=julian gives the Julian date' );

( $out, $err, $status ) = run( '--feasts', '-c', 'gregorian', '2026' );
like( $out, qr/^Gregorian reckoning, 2026:\n/, '--feasts has a heading' );
like( $out, qr/^  Ash Wednesday    February 18$/m, 'Ash Wednesday' );
like( $out, qr/^  Good Friday      April 3$/m,      'Good Friday' );
like( $out, qr/^  Pentecost        May 24$/m,       'Pentecost' );
is( scalar( () = $out =~ /^  /mg ), 11, 'eleven feasts' );

( $out, $err, $status ) = run('--version');
like( $out, qr/^easter \(Date::Easter \d+\.\d+\)$/, '--version' );

( $out, $err, $status ) = run('--help');
like( $out, qr/^Usage:.*--calendar.*--feasts/ms, '--help shows usage and options' );
is( $status, 0, '--help exits 0' );

# Errors
( $out, $err, $status ) = run('abc');
like( $err, qr/^easter: Year must be a positive whole number, not 'abc'$/, 'a bad year is reported' );
is( $status, 1, 'with exit status 1' );
( $out, $err, $status ) = run( 'abc', '2026' );
like( $out, qr/In 2026,/, 'later years are still shown' );
is( $status, 1, 'and the exit status is still 1' );
( $out, $err, $status ) = run('0');
like( $err, qr/not '0'/, 'year 0 is an error, not "this year"' );
( $out, $err, $status ) = run( '-c', 'mayan', '2026' );
like( $err, qr/^easter: unknown calendar 'mayan'/, 'unknown calendar' );
is( $status, 2, 'exit status 2' );
( $out, $err, $status ) = run('--nonsense');
like( $err, qr/Unknown option: nonsense/, 'unknown option' );
is( $status, 2, 'exit status 2 for a bad option' );
( $out, $err, $status ) = run( '-c', 'orthodox', '35000' );
like( $err, qr/falls in Gregorian year 35001/, 'a year too far out is reported' );

done_testing();
