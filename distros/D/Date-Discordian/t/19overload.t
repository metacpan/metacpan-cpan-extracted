use strict;
use warnings;
use Test::More;

use Date::Discordian;

sub on { Date::Discordian->new( ical => shift ) }

my $mungday = on('20010105Z');
my $next    = on('20010106Z');
my $tibbs   = on('20000229Z');

# --- Printing ---
is( "$mungday", 'Setting Orange (Mungday), Chaos 5 YOLD 3167', 'a date prints as its Discordian date' );
is( "$tibbs", "St. Tib's Day YOLD 3166", "St. Tib's Day prints" );
is( "Today is $next.", 'Today is Sweetmorn, Chaos 6 YOLD 3167.', 'it works inside a string' );
is( length($mungday), length( $mungday->discordian ), 'length works on it' );
ok( $mungday, 'a date is true' );
ok( Date::Discordian->new( epoch => 0 ), 'even the date at epoch 0 is true' );

# --- Comparing dates ---
ok( $mungday < $next,   '<' );
ok( $next > $mungday,   '>' );
ok( $mungday <= $mungday, '<=' );
ok( $mungday != $next,  '!=' );
ok( $mungday == Date::Discordian->new( epoch => $mungday->epoch ), '== for the same instant' );
ok( $mungday == Date::Discordian->new( discordian => 'Chaos 5 YOLD 3167' ),
    '== for the same day made two ways' );
is( $mungday <=> $next, -1, '<=> gives -1' );
is( $next <=> $mungday, 1,  '<=> gives 1' );
is( $mungday <=> on('20010105Z'), 0, '<=> gives 0' );

# Different times on the same day are different instants
ok( on('20010105T120000Z') > $mungday, 'noon is after midnight on the same day' );
ok( Date::Discordian->new( epoch => 0.5 ) > Date::Discordian->new( epoch => 0 ),
    'fractions of a second count' );

# The calendar and time zone do not change the instant
ok( Date::Discordian->new( epoch => $mungday->epoch, calendar => 'julian' ) == $mungday,
    'a julian object equals a gregorian one at the same instant' );
ok( Date::Discordian->new( epoch => $mungday->epoch, local => 1 ) == $mungday,
    'a local object equals a UTC one at the same instant' );

# Before 1970, and before 1 AD
ok( on('10661020Z') < on('19700101Z'), 'dates before 1970' );
ok( on('00001230Z') < on('00010101Z'), 'dates before 1 AD' );

# --- Sorting ---
my @shuffled = map { on($_) } qw(20010106Z 10661020Z 20000229Z 20010105Z 19700101Z);
my @sorted   = sort { $a <=> $b } @shuffled;
is_deeply( [ map { $_->ical } @sorted ],
    [qw(10661020Z 19700101Z 20000229Z 20010105Z 20010106Z)], 'sort with <=>' );
my @by_cmp = sort { $a cmp $b } @shuffled;
is_deeply( [ map { $_->ical } @by_cmp ], [ map { $_->ical } @sorted ],
    'cmp between two dates compares instants, not text' );

# --- Comparing with text ---
ok( $mungday eq 'Setting Orange (Mungday), Chaos 5 YOLD 3167', 'eq with a string' );
ok( 'Setting Orange (Mungday), Chaos 5 YOLD 3167' eq $mungday, 'eq with the string first' );
ok( $mungday ne 'Chaos 5 YOLD 3167', 'ne with a different string' );
ok( $tibbs eq "St. Tib's Day YOLD 3166", "eq on St. Tib's Day" );
like( $mungday, qr/Mungday/, 'like() and regexes see the text' );

# --- Comparing with things that are not dates ---
for my $other ( 5, 'Chaos 5', undef, [], {} ) {
    my $name = defined $other ? ( ref $other || $other ) : 'undef';
    no warnings 'uninitialized';
    eval { my $x = $mungday < $other };
    like( $@, qr/Can only compare a Date::Discordian with another date object/,
        "< with $name is an error" );
}

# --- With DateTime, when it is installed ---
SKIP: {
    skip 'DateTime is not installed', 5 unless eval { require DateTime; 1 };
    my $dt = DateTime->new( year => 2001, month => 1, day => 5, time_zone => 'UTC' );
    ok( $mungday == $dt, 'Date::Discordian == DateTime' );
    ok( $dt == $mungday, 'DateTime == Date::Discordian' );
    ok( $dt < $next,     'DateTime < Date::Discordian' );
    ok( $next > $dt,     'Date::Discordian > DateTime' );
    my @mixed = sort { $a <=> $b } ( $next, $dt, $tibbs );
    is_deeply( [ map { ref $_ } @mixed ], [ 'Date::Discordian', 'DateTime', 'Date::Discordian' ],
        'a mixed list sorts by instant' );
}

done_testing();
