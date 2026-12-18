use strict;
use warnings;
use Test::More;
use Time::Local qw( timegm );
use File::Temp ();

use Date::Doomsday;
use Date::DayOfWeek qw( dayofweek is_leap days_in_month );

# Independent references for the day of the week (0 = Sunday):
#
#   1. Perl's own gmtime(timegm(...)), for the range the C library handles.
#   2. Sakamoto's method (Tomohiko Sakamoto, 1993), a table-driven formula
#      that is not related to the doomsday rule.
#   3. A day count: days since 0000-03-01 (Howard Hinnant's days_from_civil),
#      then modulo 7.
#   4. Python's datetime, when python3 is installed (years 1..9999).

sub sakamoto {
    my ( $d, $m, $y ) = @_;
    my @t = ( 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 );
    $y-- if $m < 3;
    return ( $y + _fdiv( $y, 4 ) - _fdiv( $y, 100 ) + _fdiv( $y, 400 )
            + $t[ $m - 1 ] + $d ) % 7;
}

sub _fdiv {    # floor division, also right for negative numbers
    my ( $a, $b ) = @_;
    return int( ( $a - ( $a % $b ) ) / $b );
}

sub day_count {
    my ( $d, $m, $y ) = @_;
    $y -= $m <= 2 ? 1 : 0;
    my $era = _fdiv( $y, 400 );
    my $yoe = $y - $era * 400;
    my $doy = int( ( 153 * ( $m + ( $m > 2 ? -3 : 9 ) ) + 2 ) / 5 ) + $d - 1;
    my $doe = $yoe * 365 + int( $yoe / 4 ) - int( $yoe / 100 ) + $doy;
    return $era * 146097 + $doe - 719468;    # days since 1970-01-01
}

sub from_count {
    my ( $d, $m, $y ) = @_;
    return ( day_count( $d, $m, $y ) + 4 ) % 7;    # 1970-01-01 was Thursday
}

# 1 and 2 and 3 on every day from 1580 to 2110
my ( $bad, $checked ) = ( 0, 0 );
for my $y ( 1580 .. 2110 ) {
    for my $m ( 1 .. 12 ) {
        for my $d ( 1 .. days_in_month( $m, $y ) ) {
            my $got = dayofweek( $d, $m, $y );
            $checked++;
            next if $got == sakamoto( $d, $m, $y )
                && $got == from_count( $d, $m, $y );
            $bad++;
            diag "mismatch for $d/$m/$y: got $got" if $bad < 6;
        }
    }
}
is( $bad, 0, "every day from 1580 to 2110 agrees with Sakamoto and day count ($checked days)" );

# gmtime / timegm over the years the C library handles
my ( $tbad, $tchecked ) = ( 0, 0 );
for my $y ( 1902 .. 2037 ) {
    for my $m ( 1 .. 12 ) {
        for my $d ( 1, 2, 15, 28, days_in_month( $m, $y ) ) {
            my $t = timegm( 0, 0, 0, $d, $m - 1, $y );
            my $want = ( gmtime($t) )[6];
            $tchecked++;
            next if dayofweek( $d, $m, $y ) == $want;
            $tbad++;
            diag "gmtime mismatch for $d/$m/$y" if $tbad < 6;
        }
    }
}
is( $tbad, 0, "dayofweek agrees with gmtime/timegm 1902-2037 ($tchecked dates)" );

# Many centuries: first, last and middle of each month, years -4000 to 12000
( $bad, $checked ) = ( 0, 0 );
for my $y ( -4000 .. 12000 ) {
    for my $m ( 1 .. 12 ) {
        for my $d ( 1, 14, days_in_month( $m, $y ) ) {
            my $got = dayofweek( $d, $m, $y );
            $checked++;
            next if $got == sakamoto( $d, $m, $y )
                && $got == from_count( $d, $m, $y );
            $bad++;
            diag "mismatch for $d/$m/$y: got $got" if $bad < 6;
        }
    }
}
is( $bad, 0, "years -4000 to 12000 agree with both references ($checked dates)" );

# Doomsday itself: it is the weekday of the last day of February, and of
# 4/4, 6/6, 8/8, 10/10, 12/12, 5/9, 9/5, 7/11 and 11/7 in every year.
$bad = 0;
for my $y ( -2000 .. 6000 ) {
    my $dd = doomsday($y);
    my @dates = ( [ days_in_month( 2, $y ), 2 ], [ 4, 4 ], [ 6, 6 ],
        [ 8, 8 ], [ 10, 10 ], [ 12, 12 ], [ 9, 5 ], [ 5, 9 ], [ 11, 7 ],
        [ 7, 11 ], [ 0, 3 ] );
    for my $pair (@dates) {
        my ( $d, $m ) = @$pair;
        next if $d == 0;    # "March 0" is the last day of February
        $bad++ if from_count( $d, $m, $y ) != $dd;
    }
    $bad++ if from_count( 1, 3, $y ) != ( $dd + 1 ) % 7;
}
is( $bad, 0, 'doomsday is the weekday of every doomsday date, years -2000 to 6000' );

# The centuries and leap year rules
my %century = ( 1600 => 2, 1700 => 0, 1800 => 5, 1900 => 3, 2000 => 2,
    2100 => 0, 2200 => 5, 2300 => 3, 2400 => 2 );
for my $y ( sort { $a <=> $b } keys %century ) {
    is( doomsday($y), $century{$y}, "doomsday $y" );
}
is( dayofweek( 29, 2, 2000 ), 2, '29 Feb 2000 was a Tuesday (2000 is a leap year)' );
is( dayofweek( 1, 3, 1900 ), 4, '1 Mar 1900 was a Thursday (1900 is not a leap year)' );
is( dayofweek( 28, 2, 1900 ), 3, '28 Feb 1900 was a Wednesday' );
is( dayofweek( 1, 3, 2100 ), 1, '1 Mar 2100 will be a Monday (2100 is not a leap year)' );
is( dayofweek( 29, 2, 1600 ), 2, '29 Feb 1600 was a Tuesday (1600 is a leap year)' );
is( dayofweek( 29, 2, 2400 ), 2, '29 Feb 2400 will be a Tuesday' );
is( dayofweek( 31, 12, 1999 ), 5, '31 Dec 1999 was a Friday' );
is( dayofweek( 1, 1, 2000 ), 6, '1 Jan 2000 was a Saturday' );
is( dayofweek( 1, 1, 1970 ), 4, '1 Jan 1970 was a Thursday' );

# Before 1583 the answer is proleptic Gregorian. 15 October 1582 (the first
# Gregorian day) was a Friday, and the day before it, in the Gregorian
# calendar that did not exist yet, was a Thursday: 4 October 1582 Julian.
is( dayofweek( 15, 10, 1582 ), 5, '15 Oct 1582, the first Gregorian day, was a Friday' );
is( dayofweek( 14, 10, 1582 ), 4, '14 Oct 1582 (proleptic Gregorian) is a Thursday' );
is( dayofweek( 1, 1, 1500 ), sakamoto( 1, 1, 1500 ), '1 Jan 1500 proleptic' );
is( dayofweek( 1, 1, 1, ), 1, '1 Jan year 1 (proleptic Gregorian) is a Monday' );
is( dayofweek( 1, 3, 0 ), 3, '1 Mar year 0 is a Wednesday' );
is( dayofweek( 29, 2, 0 ), 2, 'year 0 is a leap year: 29 Feb is a Tuesday' );
is( dayofweek( 31, 12, -1 ), 5, '31 Dec year -1 (2 BCE) is a Friday' );
is( dayofweek( 1, 1, -1000 ), sakamoto( 1, 1, -1000 ), '1 Jan 1001 BCE' );

# Date::Passover calls dayofweek with days past the end of September and
# with fractional days. These have to keep working.
is( dayofweek( 35, 9, 2003 ), dayofweek( 5, 10, 2003 ), 'day 35 of September is 5 October' );
is( dayofweek( 31, 9, 2003 ), dayofweek( 1, 10, 2003 ), 'day 31 of September is 1 October' );
is( dayofweek( 12.9, 9, 2003 ), dayofweek( 12, 9, 2003 ), 'fractional day is truncated' );
is( dayofweek( 6.057778996, 9, 2005 ), dayofweek( 6, 9, 2005 ), 'a Passover style fractional day' );
is( dayofweek( '25', '10', '1971' ), 1, 'strings of digits are fine' );
is( dayofweek( 25, 10, 1971 ), 1, 'the module author was born on a Monday' );

# Python's datetime, if there is a python3 on the path
SKIP: {
    my $python = _find_python();
    skip 'python3 not found', 1 unless $python;

    my @dates;
    for my $y ( 1 .. 9999 ) {
        push @dates, [ 1 + ( $y % 28 ), 1 + ( $y % 12 ), $y ];
        push @dates, [ days_in_month( 2, $y ), 2, $y ];
        push @dates, [ 31, 12, $y ];
    }
    my $input = join "\n", map { "@$_" } @dates;
    my $script = 'import sys,datetime
for line in open(sys.argv[1]):
    d,m,y = map(int, line.split())
    print(datetime.date(y,m,d).isoweekday() % 7)';
    my $out = _run_python( $python, $script, $input );
    skip 'python3 did not run', 1 unless defined $out;
    my @want = split /\n/, $out;
    my $wrong = 0;
    for my $i ( 0 .. $#dates ) {
        next if $want[$i] == dayofweek(@{ $dates[$i] });
        $wrong++;
        diag "python mismatch for @{ $dates[$i] }" if $wrong < 6;
    }
    is( $wrong, 0, 'dayofweek agrees with Python datetime for ' . @dates . ' dates, years 1-9999' );
}

sub _find_python {
    for my $dir ( split /:/, $ENV{PATH} || '' ) {
        return "$dir/python3" if -x "$dir/python3";
    }
    return;
}

sub _run_python {
    my ( $python, $script, $input ) = @_;
    my ($fh, $file) = File::Temp::tempfile( UNLINK => 1 );
    print {$fh} $input, "\n";
    close $fh;
    my $out = eval {
        open my $ph, '-|', $python, '-c', $script, $file or die $!;
        local $/;
        <$ph>;
    };
    return $out;
}

done_testing();
