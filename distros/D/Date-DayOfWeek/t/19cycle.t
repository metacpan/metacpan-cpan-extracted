use strict;
use warnings;
use Test::More;
use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, 'data', 'lib' );

use Date::DayOfWeek qw(dayofweek);
use Date::DayOfWeek::Cycle qw( cycle_names cycle_info cycle_position rd_from_date );
use Date::DayOfWeek::Lore qw( lore_data validate_lore );

# Issue #53: cycle arithmetic. Test-only cycles are in
# t/data/lib/Date/DayOfWeek/Cycle/.

# --- Rata Die ---
my %rd = (
    '1 1 1'      => 1,
    '31 12 0'    => 0,
    '1 1 0'      => -365,       # year 0 is a leap year
    '1 1 -399'   => -146096,
    '1 1 1970'   => 719163,
    '29 2 2000'  => 730179,
    '18 12 2026' => 739968,
    '20 10 1066' => 389276,
);
for my $date ( sort keys %rd ) {
    is( rd_from_date( split ' ', $date ), $rd{$date}, "rd_from_date($date)" );
}

my $trip = 0;
for ( my $n = -200_000 ; $n <= 1_200_000 ; $n += 311 ) {
    my @dmy = Date::DayOfWeek::_gregorian_from_rd($n);
    $trip++ unless rd_from_date(@dmy) == $n;
}
is( $trip, 0, 'rd_from_date and the reverse agree across 3,800 years' );

# --- The built-in weekday cycle agrees with dayofweek() every day, 1600-2400 ---
my $info = cycle_info('weekday');
is( $info->{length}, 7, 'weekday: length 7' );
is_deeply( $info->{names}, [qw( sunday monday tuesday wednesday thursday friday saturday )],
    'weekday: names, Sunday first' );
my $disagree = 0;
for my $rd ( rd_from_date( 1, 1, 1600 ) .. rd_from_date( 31, 12, 2400 ) ) {
    my @dmy = Date::DayOfWeek::_gregorian_from_rd($rd);
    my ( $name, $index ) = cycle_position( 'weekday', @dmy );
    $disagree++ unless $index == dayofweek(@dmy) && $name eq $info->{names}[$index];
}
is( $disagree, 0, 'weekday cycle agrees with dayofweek() for every day of 1600-2400' );

is( scalar cycle_position( 'weekday', 18, 12, 2026 ), 'friday', 'SYNOPSIS: 18 December 2026 is friday' );
is_deeply( [ cycle_position( 'weekday', 18, 12, 2026 ) ], [ 'friday', 5 ], 'SYNOPSIS: list context' );
is( scalar cycle_position( 'weekday', 15, 3, -44 ), Date::DayOfWeek::dayname( 15, 3, -44 ) =~ s/(.*)/\L$1/r,
    'weekday cycle before year 0' );

# --- Cycle files ---
ok( ( grep { $_ eq 'test_five' } cycle_names() ), 'cycle_names lists test_five' );
is( ( cycle_names() )[ ( grep { (cycle_names())[$_] eq 'weekday' } 0 .. $#{ [ cycle_names() ] } )[0] ], 'weekday',
    'cycle_names lists weekday' );
is_deeply( [ cycle_names() ], [ sort( cycle_names() ) ], 'cycle_names is sorted' );

# test_five: 6 May 2008 is 'wage'; the next days follow in order, and the
# cycle repeats every 5 days.
is( scalar cycle_position( 'test_five', 6, 5, 2008 ), 'wage', 'the anchor date has its position' );
is( scalar cycle_position( 'test_five', 7, 5, 2008 ), 'kliwon', 'the next day' );
is( scalar cycle_position( 'test_five', 8, 5, 2008 ), 'legi', 'wraps around to the start' );
is( scalar cycle_position( 'test_five', 5, 5, 2008 ), 'pon', 'the day before' );
my $bad = 0;
for my $k ( -2000 .. 2000 ) {
    my @a = Date::DayOfWeek::_gregorian_from_rd( rd_from_date( 6, 5, 2008 ) + $k );
    my @b = Date::DayOfWeek::_gregorian_from_rd( rd_from_date( 6, 5, 2008 ) + $k + 5 );
    $bad++ unless cycle_position( 'test_five', @a ) eq cycle_position( 'test_five', @b );
}
is( $bad, 0, 'test_five repeats every 5 days, before and after the anchor' );

# test_thirteen: anchored before year 0.
is( scalar cycle_position( 'test_thirteen', 15, 3, -44 ), 'n7', 'a negative-year anchor' );
is( scalar cycle_position( 'test_thirteen', 28, 3, -44 ), 'n7', '13 days later' );
is( scalar cycle_position( 'test_thirteen', 16, 3, -44 ), 'n8', 'one day later' );
my $t13 = cycle_info('test_thirteen');
is( $t13->{anchor}{rd}, rd_from_date( 15, 3, -44 ), 'cycle_info: anchor rd' );
is( $t13->{anchor}{index}, 6, 'cycle_info: anchor index' );
ok( !$t13->{verified}, 'cycle_info: extra fields from the file' );

# A date object works too
{
    package Fake::Date;
    sub new { my ( $c, @d ) = @_; bless [@d], $c }
    sub day { $_[0][0] } sub month { $_[0][1] } sub year { $_[0][2] }
}
is( scalar cycle_position( 'test_five', Fake::Date->new( 6, 5, 2008 ) ), 'wage', 'a date object' );
is( rd_from_date( Fake::Date->new( 1, 1, 1 ) ), 1, 'rd_from_date with a date object' );

# --- A tradition on another cycle ---
my $m = lore_data('test_market');
is( $m->{rows}{wage}{text}, 'Wage line', 'a tradition on test_five loads' );
eval { validate_lore( { %$m, rows => { monday => 'x' } }, 'market.json' ) };
like( $@, qr/row 'monday' is not a position in the test_five cycle \(legi, pahing, pon, wage, kliwon\)/,
    'rows must use the cycle\'s positions' );
eval { validate_lore( { %$m, cycle => 'test_bad' }, 'market.json' ) };
like( $@, qr/unknown cycle 'test_bad'/, 'a tradition on a broken cycle is refused' );

# --- Errors ---
my @errors = (
    [ sub { cycle_info() },                     qr/^A cycle name is needed/ ],
    [ sub { cycle_info('Bad Name') },           qr/^Cycle names are lower-case/ ],
    [ sub { cycle_info('no_such_cycle') },      qr/^No cycle named 'no_such_cycle'\. Known: .*weekday/ ],
    [ sub { cycle_info('test_bad') },           qr/^Cycle file .*test_bad\.json: 'names' has 4 entries but 'length' is 5/ ],
    [ sub { cycle_position( 'weekday', 30, 2, 2001 ) }, qr/^Not a real date: 2001-2-30/ ],
    [ sub { cycle_position('weekday') },        qr/^rd_from_date\(\) takes a day, a month and a year/ ],
    [ sub { rd_from_date( 1, 13, 2000 ) },      qr/^Not a real date/ ],
    [ sub { rd_from_date( [] ) },               qr/^Cannot get a date from ARRAY/ ],
);
for my $e (@errors) {
    my ( $code, $want ) = @$e;
    eval { $code->() };
    like( $@, $want, "error: $want" );
}

# --- Cycle file validation, one rule at a time ---
sub cycle_ok {
    return {
        name    => 'c',
        title   => 'C',
        length  => 3,
        names   => [qw( a b c )],
        anchor  => { date => '2000-01-01', position => 'a' },
        sources => [ { url => 'https://example.org/' } ],
    };
}
ok( Date::DayOfWeek::Cycle::_validate( cycle_ok(), 'c.json', 'c' ), 'a minimal cycle is valid' );
my @rules = (
    [ sub { my $c = cycle_ok(); delete $c->{anchor}; $c }, qr/missing 'anchor'/ ],
    [ sub { my $c = cycle_ok(); $c->{colour} = 1; $c },    qr/unknown key 'colour'/ ],
    [ sub { my $c = cycle_ok(); $c->{name} = 'd'; $c },    qr/'name' is 'd' but the file is named 'c'/ ],
    [ sub { my $c = cycle_ok(); $c->{title} = ''; $c },    qr/'title' must be text/ ],
    [ sub { my $c = cycle_ok(); $c->{length} = 1; $c },    qr/'length' must be a whole number from 2 up/ ],
    [ sub { my $c = cycle_ok(); $c->{length} = 'x'; $c },  qr/'length' must be a whole number/ ],
    [ sub { my $c = cycle_ok(); $c->{names} = 'a'; $c },   qr/'names' must be a list/ ],
    [ sub { my $c = cycle_ok(); $c->{names} = [qw( a b A )]; $c }, qr/every name must be lower-case/ ],
    [ sub { my $c = cycle_ok(); $c->{names} = [qw( a b a )]; $c }, qr/'a' is in 'names' twice/ ],
    [ sub { my $c = cycle_ok(); $c->{anchor} = '2000-01-01'; $c }, qr/'anchor' must be an object/ ],
    [ sub { my $c = cycle_ok(); $c->{anchor}{date} = '1/1/2000'; $c }, qr/anchor date must be YYYY-MM-DD/ ],
    [ sub { my $c = cycle_ok(); $c->{anchor}{date} = '2001-02-29'; $c }, qr/anchor date '2001-02-29' is not a real date/ ],
    [ sub { my $c = cycle_ok(); $c->{anchor}{position} = 'z'; $c }, qr/anchor position 'z' is not in 'names'/ ],
    [ sub { my $c = cycle_ok(); $c->{sources} = []; $c },   qr/'sources' must be a list with at least one source/ ],
    [ sub { my $c = cycle_ok(); $c->{sources} = ['x']; $c }, qr/source 1 must be an object/ ],
    [ sub { my $c = cycle_ok(); $c->{sources} = [ {} ]; $c }, qr/source 1 needs a 'url' or a 'citation'/ ],
    [ sub { my $c = cycle_ok(); $c->{sources}[0]{url} = 'x'; $c }, qr/'url' must start with http/ ],
    [ sub { my $c = cycle_ok(); $c->{sources}[0]{grade} = 'E'; $c }, qr/'grade' must be A, B or C/ ],
);
for my $r (@rules) {
    my ( $make, $want ) = @$r;
    eval { Date::DayOfWeek::Cycle::_validate( $make->(), 'c.json', 'c' ) };
    like( $@, qr/^Cycle file c\.json: .*?$want/, "invalid cycle: $want" );
}
eval { Date::DayOfWeek::Cycle::_validate( { %{ cycle_ok() }, name => 'weekday' }, 'weekday.json', 'weekday' ) };
like( $@, qr/'weekday' is built in and cannot be replaced/, 'a weekday.json cycle file is refused' );

done_testing();
