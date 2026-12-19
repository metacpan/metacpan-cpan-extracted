use strict;
use warnings;
use Test::More;

use Date::DayOfWeek qw(dayofweek dayname);
use Date::DayOfWeek::Birthday;
use Date::DayOfWeek::Nails;
use Date::DayOfWeek::Sneeze;

# Issue #62: a date object is read through local_rd_values first, then
# utc_rd_values, then day, month and year.

# --- Rata Die to Gregorian, the arithmetic behind it ---
my %rd = (
    1      => '1 1 1',        # 1 January, 1 AD
    0      => '31 12 0',      # the day before
    -1     => '30 12 0',
    60     => '1 3 1',        # year 1 is not a leap year
    719163 => '1 1 1970',
    730179 => '29 2 2000',
    739968 => '18 12 2026',
    389276 => '20 10 1066',
    -146096 => '1 1 -399',    # one 400-year cycle back from 1 January, 1 AD
    -146097 => '31 12 -400',  # and the day before it
);
for my $n ( sort { $a <=> $b } keys %rd ) {
    is( join( ' ', Date::DayOfWeek::_gregorian_from_rd($n) ), $rd{$n}, "Rata Die $n" );
}

# Round trip against dayofweek's own arithmetic: 1 January, 1 AD was a
# Monday, so Rata Die n falls on weekday n % 7.
my $bad = 0;
for ( my $n = -150_000 ; $n <= 1_100_000 ; $n += 997 ) {
    my @g = Date::DayOfWeek::_gregorian_from_rd($n);
    $bad++ unless dayofweek(@g) == $n % 7;
}
is( $bad, 0, 'Rata Die weekday agrees with dayofweek() across 3,400 years' );

# --- Objects with only one way to give their date ---
{
    package Only::Local;
    sub new { my ( $c, $rd ) = @_; bless { rd => $rd }, $c }
    sub local_rd_values { ( $_[0]{rd}, 0, 0 ) }
    # day/month/year that would give the WRONG answer, to prove they are ignored
    sub day   { 1 }
    sub month { 1 }
    sub year  { 2000 }

    package Only::UTC;
    sub new { my ( $c, $rd ) = @_; bless { rd => $rd }, $c }
    sub utc_rd_values { ( $_[0]{rd}, 0, 0 ) }

    package Only::DMY;
    sub new { my ( $c, @d ) = @_; bless [@d], $c }
    sub day   { $_[0][0] }
    sub month { $_[0][1] }
    sub year  { $_[0][2] }

    package Bad::RD;
    sub new { bless {}, shift }
    sub local_rd_values { ('x') }
    sub day   { 18 }
    sub month { 12 }
    sub year  { 2026 }
}

# 18 December 2026 is a Friday (5); Rata Die 739968.
is( dayofweek( Only::Local->new(739968) ), 5, 'local_rd_values is used first' );
is( dayofweek( Only::UTC->new(739968) ),   5, 'utc_rd_values when there is no local_rd_values' );
is( dayofweek( Only::DMY->new( 18, 12, 2026 ) ), 5, 'day, month and year otherwise' );
is( dayofweek( Bad::RD->new ), 5, 'a non-numeric Rata Die falls back to day, month and year' );

for my $o ( Only::Local->new(739968), Only::UTC->new(739968) ) {
    my $class = ref $o;
    is( birthday($o), birthday( 18, 12, 2026 ), "birthday() with $class" );
    is( nails($o),    nails( 18, 12, 2026 ),    "nails() with $class" );
    is( sneeze($o),   sneeze( 18, 12, 2026 ),   "sneeze() with $class" );
}

# --- DateTime, when it is installed ---
SKIP: {
    skip 'DateTime is not installed', 4 unless eval { require DateTime; 1 };

    my $ny = DateTime->new( year => 2026, month => 12, day => 18, hour => 22,
        time_zone => 'America/New_York' );
    is( dayname( dayofweek($ny) ), 'Friday', 'a zoned DateTime gives its local weekday' );
    is( dayname( dayofweek( $ny->clone->set_time_zone('UTC') ) ), 'Saturday',
        'the same instant in UTC is Saturday' );

    my $floating = DateTime->new( year => 2026, month => 12, day => 18 );
    is( dayname( dayofweek($floating) ), 'Friday', 'a floating DateTime' );

    my $old = DateTime->new( year => -44, month => 3, day => 15 );
    is( dayofweek($old), dayofweek( 15, 3, -44 ), 'a DateTime before 1 AD' );
}

# --- DateTime::Calendar::Julian, when it is installed ---
SKIP: {
    skip 'DateTime::Calendar::Julian is not installed', 3
      unless eval { require DateTime::Calendar::Julian; 1 };

    my $hastings = DateTime::Calendar::Julian->new( year => 1066, month => 10, day => 14 );
    is( dayname( dayofweek($hastings) ), 'Saturday',
        'Julian 14 October 1066 (Hastings) is a Saturday' );
    is( birthday($hastings), birthday( 20, 10, 1066 ),
        'birthday() reads the Julian date as Gregorian 20 October 1066' );

    my $jul = DateTime::Calendar::Julian->new( year => 2026, month => 12, day => 5 );
    is( dayofweek($jul), dayofweek( 18, 12, 2026 ),
        'Julian 5 December 2026 is Gregorian 18 December 2026' );
}

done_testing();
