use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw( tempfile );

# bin/dayofweek: every option, every way of giving a date, and every exit
# status. Standard output, standard error and the exit status are checked
# separately.

my $script = 'bin/dayofweek';

sub run {
    my @args = @_;
    my ( $efh, $efile ) = tempfile( UNLINK => 1 );
    close $efh;
    my $pid = open my $ph, '-|';
    die "fork: $!" unless defined $pid;
    if ( !$pid ) {
        open STDERR, '>', $efile or die $!;
        exec $^X, '-Ilib', $script, @args or die "exec: $!";
    }
    my $out = do { local $/; <$ph> };
    close $ph;
    my $status = $? >> 8;
    open my $in, '<', $efile or die $!;
    my $err = do { local $/; <$in> };
    return ( $out, $err, $status );
}

sub check {
    my ( $args, $out, $err, $status, $name ) = @_;
    my @got = run(@$args);
    is( $got[0], $out,    "$name: standard output" );
    if ( ref $err ) {
        like( $got[1], $err, "$name: standard error" );
    }
    else {
        is( $got[1], $err, "$name: standard error" );
    }
    is( $got[2], $status, "$name: exit status" );
}

# One date, every output form
check( [ 25, 10, 1971 ],            "Monday\n", '', 0, 'DAY MONTH YEAR' );
check( [ '1971-10-25' ],            "Monday\n", '', 0, 'YYYY-MM-DD' );
check( [ '--number', 25, 10, 1971 ], "1\n",     '', 0, '--number' );
check( [ '-n', 25, 10, 1971 ],      "1\n",      '', 0, '-n' );
check( [ '--number', '1971-10-25' ], "1\n",     '', 0, '--number with ISO date' );

# All seven days, as names and as numbers (1 to 7 January 2001)
my @names = qw( Sunday Monday Tuesday Wednesday Thursday Friday Saturday );
for my $i ( 0 .. 6 ) {
    my $day = $i == 0 ? 7 : $i;
    check( [ $day, 1, 2001 ],       "$names[$i]\n", '', 0, "2001-01-$day name" );
    check( [ '-n', $day, 1, 2001 ], "$i\n",         '', 0, "2001-01-$day number" );
}

# Leading zeros, plus signs and unusual years
check( [ '07', '03', '1971' ], "Sunday\n", '', 0, 'leading zeros' );
check( [ '1971-03-07' ],       "Sunday\n", '', 0, 'ISO date, leading zeros' );
check( [ 1, 1, 0 ],            "Saturday\n", '', 0, 'year 0' );
check( [ 1, 1, -1 ],           "Friday\n", '', 0, 'year -1' );
check( [ '-0001-01-01' ],      "Friday\n", '', 0, 'ISO date with a negative year' );
check( [ 31, 12, 9999 ],       "Friday\n", '', 0, 'year 9999' );
check( [ 29, 2, 2000 ],        "Tuesday\n", '', 0, 'leap day 2000' );

# --doomsday, with a year and with a date
check( [ '--doomsday', 1971 ],      "Sunday\n", '', 0, '--doomsday YEAR' );
check( [ '-d', 1971 ],              "Sunday\n", '', 0, '-d YEAR' );
check( [ '-d', '-n', 1971 ],        "0\n",      '', 0, '-d -n YEAR' );
check( [ '-d', 0 ],                 "Tuesday\n", '', 0, '-d year 0' );
check( [ '-d', -100 ],              "Wednesday\n", '', 0, '-d negative year' );
check( [ '-d', 25, 10, 1971 ],      "Sunday\n", '', 0, '-d with DAY MONTH YEAR' );
check( [ '-d', '1971-10-25' ],      "Sunday\n", '', 0, '-d with an ISO date' );
check( [ '-d', '-n', '1971-10-25' ], "0\n",     '', 0, '-d -n with an ISO date' );

# --help in each spelling prints the usage and exits 0
for my $flag ( '--help', '-h', '-?' ) {
    my ( $out, $err, $status ) = run($flag);
    is( $status, 0, "$flag: exit status 0" );
    like( $out . $err, qr/^Usage:|SYNOPSIS/m, "$flag: prints the usage" );
    like( $out . $err, qr/--number/, "$flag: lists --number" );
    like( $out . $err, qr/--doomsday/, "$flag: lists --doomsday" );
}

# Invalid dates: message on standard error, nothing on standard output,
# exit 1
check( [ 30, 2, 2001 ], '', qr/^dayofweek: not a valid date: day 30, month 2, year 2001$/, 1,
    'February 30' );
check( [ 29, 2, 1900 ], '', qr/not a valid date/, 1, '29 February 1900' );
check( [ 31, 4, 2001 ], '', qr/not a valid date/, 1, '31 April' );
check( [ 0, 1, 2001 ],  '', qr/not a valid date/, 1, 'day 0' );
check( [ 1, 13, 2001 ], '', qr/not a valid date/, 1, 'month 13' );
check( [ 1, 0, 2001 ],  '', qr/not a valid date/, 1, 'month 0' );
check( [ 'x', 1, 2001 ], '', qr/not a valid date/, 1, 'non-numeric day' );
check( [ 1, 1, 'x' ],   '', qr/not a valid date/, 1, 'non-numeric year' );
check( [ '2001-02-30' ], '', qr/not a valid date/, 1, 'ISO date, February 30' );
check( [ '2001-13-01' ], '', qr/not a valid date/, 1, 'ISO date, month 13' );
check( [ '-d', 30, 2, 2001 ], '', qr/not a valid date/, 1, '-d with February 30' );

# Wrong number of arguments or an unknown option: usage, exit 2
for my $args ( [ 1, 2 ], [ 1, 2, 3, 4 ], ['hello'], ['2001-1'], ['--bogus'], [ '-x', 1, 1, 2001 ] ) {
    my ( $out, $err, $status ) = run(@$args);
    is( $status, 2, "usage error exit status 2: @$args" );
    is( $out, '', "usage error prints nothing on standard output: @$args" );
    like( $err, qr/\S/, "usage error explains itself on standard error: @$args" );
}
{
    my ( $out, $err, $status ) = run( 1, 2 );
    like( $err, qr/Give a date as DAY MONTH YEAR or YYYY-MM-DD/, 'the usage message says how to give a date' );
}

# No arguments: today, as a name and as a number, and the doomsday of this year
{
    use Date::DayOfWeek qw( dayname dayofweek );
    use Date::Doomsday qw( doomsday );
    my @t = localtime(time);
    my ( $d, $m, $y ) = ( $t[3], $t[4] + 1, $t[5] + 1900 );
    my ( $out, $err, $status ) = run();
    is( $out, dayname( $d, $m, $y ) . "\n", 'no arguments: today by name' )
        or diag '(this fails if the test straddles midnight)';
    is( $status, 0, 'no arguments: exit status 0' );
    ( $out, $err, $status ) = run('-n');
    is( $out, dayofweek( $d, $m, $y ) . "\n", '-n alone: today by number' );
    ( $out, $err, $status ) = run('-d');
    is( $status, 0, '-d alone: exit status 0' );
    is( $out, dayname( doomsday($y) ) . "\n", '-d alone: doomsday of this year' )
        or diag '(this fails if the test straddles new year)';
}

done_testing();
