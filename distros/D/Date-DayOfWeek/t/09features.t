use strict;
use warnings;
use Test::More;
use File::Spec;

use Date::Doomsday;
use Date::DayOfWeek qw( dayofweek dayname );
use Date::DayOfWeek::Birthday;

# dayname
is( dayname(0), 'Sunday',    'dayname(0)' );
is( dayname(6), 'Saturday',  'dayname(6)' );
is( dayname( 25, 10, 1971 ), 'Monday', 'dayname with a date' );
is( dayname( 29, 2, 2000 ), 'Tuesday', 'dayname for a leap day' );
my @names = qw( Sunday Monday Tuesday Wednesday Thursday Friday Saturday );
is( dayname($_), $names[$_], "dayname($_)" ) for 0 .. 6;
eval { dayname(7) };
like( $@, qr/Weekday number must be an integer from 0 to 6, not '7'/, 'dayname(7) croaks' );
eval { dayname(-1) };
like( $@, qr/Weekday number/, 'dayname(-1) croaks' );
eval { dayname(undef) };
like( $@, qr/Weekday number/, 'dayname(undef) croaks' );
eval { dayname( 30, 2, 2000 ) };
is( $@, '', 'dayname does not check the day against the month (like dayofweek)' );

# objects with day, month and year methods
{
    package Fake::Date;
    sub new { my ( $c, @a ) = @_; bless [@a], $c }
    sub day   { $_[0][0] }
    sub month { $_[0][1] }
    sub year  { $_[0][2] }
}
is( dayofweek( Fake::Date->new( 25, 10, 1971 ) ), 1, 'dayofweek takes an object with day, month, year' );
is( dayname( Fake::Date->new( 25, 10, 1971 ) ), 'Monday', 'dayname takes an object' );
is( birthday( Fake::Date->new( 25, 10, 1971 ) ), "Monday's child is fair of face.", 'birthday takes an object' );
eval { dayofweek( bless {}, 'No::Methods' ) };
like( $@, qr/Cannot get a date from No::Methods/, 'an object without date methods croaks' );
eval { dayofweek( {} ) };
like( $@, qr/Cannot get a date from HASH/, 'an unblessed reference croaks' );

SKIP: {
    eval { require DateTime; 1 } or skip 'DateTime is not installed', 3;
    my $dt = DateTime->new( year => 1971, month => 10, day => 25 );
    is( dayofweek($dt), 1, 'DateTime: 25 Oct 1971 is a Monday' );
    my $bad = 0;
    my $d = DateTime->new( year => 1990, month => 1, day => 1 );
    for ( 1 .. 4000 ) {
        $bad++ if dayofweek($d) != $d->day_of_week % 7;
        $d->add( days => 1 );
    }
    is( $bad, 0, 'DateTime agrees for 4000 consecutive days' );
    is( dayname($dt), 'Monday', 'dayname with DateTime' );
}

# DateTime is optional: the modules load without it
{
    my $out = `"$^X" -Ilib -e 'use Date::DayOfWeek; use Date::DayOfWeek::Birthday; print exists \$INC{"DateTime.pm"} ? "loaded" : "not loaded"'`;
    is( $out, 'not loaded', 'the modules do not load DateTime' );
}

# The command line script
my $script = 'bin/dayofweek';
ok( -x $script, 'bin/dayofweek is executable' );

sub run {
    my @args = @_;
    open my $ph, '-|', $^X, '-Ilib', $script, @args or die $!;
    my $out = do { local $/; <$ph> };
    close $ph;
    return ( $out, $? >> 8 );
}

is_deeply( [ run( 25, 10, 1971 ) ],           [ "Monday\n", 0 ],   'script: day month year' );
is_deeply( [ run('1971-10-25') ],             [ "Monday\n", 0 ],   'script: ISO date' );
is_deeply( [ run('1971-10-07') ],             [ "Thursday\n", 0 ], 'script: ISO date, leading zero' );
is_deeply( [ run( '--number', 25, 10, 1971 ) ], [ "1\n", 0 ],        'script: --number' );
is_deeply( [ run( '-n', '1971-10-24' ) ],     [ "0\n", 0 ],        'script: -n and Sunday' );
is_deeply( [ run( '--doomsday', 1971 ) ],     [ "Sunday\n", 0 ],   'script: --doomsday YEAR' );
is_deeply( [ run( '--doomsday', 25, 10, 1971 ) ], [ "Sunday\n", 0 ],  'script: --doomsday with a date' );
is_deeply( [ run( 29, 2, 2000 ) ],            [ "Tuesday\n", 0 ],  'script: leap day' );
my ( $today, $rc ) = run();
my @t = localtime(time);
is( $today, dayname( $t[3], $t[4] + 1, $t[5] + 1900 ) . "\n", 'script: no arguments is today' )
    or diag "(this fails if the test straddles midnight)";
is( $rc, 0, 'script: today exits 0' );

{
    open my $olderr, '>&', \*STDERR or die;
    open STDERR, '>', File::Spec->devnull or die;
    my ( $out, $status ) = run( 30, 2, 2001 );
    is( $status, 1, 'script: February 30 exits 1' );
    is( $out, '', 'script: nothing on stdout for a bad date' );
    ( $out, $status ) = run( 1, 2 );
    is( $status, 2, 'script: two arguments exits 2' );
    ( $out, $status ) = run('--bogus');
    is( $status, 2, 'script: unknown option exits 2' );
    open STDERR, '>&', $olderr or die;
}

done_testing();
