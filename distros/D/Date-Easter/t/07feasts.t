use strict;
use warnings;
use Test::More;

use Time::Local qw(timegm);

use Date::Easter qw(:all);

# Dates published in church calendars.
my %known = (
    gregorian => {
        2024 => {
            ash_wednesday => [ 2, 14 ], palm_sunday => [ 3, 24 ], good_friday => [ 3, 29 ],
            easter        => [ 3, 31 ], ascension   => [ 5, 9 ],  pentecost   => [ 5, 19 ],
        },
        2025 => {
            ash_wednesday => [ 3, 5 ],  palm_sunday => [ 4, 13 ], good_friday => [ 4, 18 ],
            easter        => [ 4, 20 ], ascension   => [ 5, 29 ], pentecost   => [ 6, 8 ],
            trinity_sunday => [ 6, 15 ],
        },
        2026 => {
            ash_wednesday => [ 2, 18 ], palm_sunday => [ 3, 29 ], good_friday => [ 4, 3 ],
            easter        => [ 4, 5 ],  ascension   => [ 5, 14 ], pentecost   => [ 5, 24 ],
            easter_monday => [ 4, 6 ],  maundy_thursday => [ 4, 2 ], holy_saturday => [ 4, 4 ],
        },
    },
    orthodox => {
        2024 => { clean_monday => [ 3, 18 ], easter => [ 5, 5 ],  pentecost => [ 6, 23 ] },
        2026 => { clean_monday => [ 2, 23 ], easter => [ 4, 12 ], pentecost => [ 5, 31 ] },
    },
    julian => {
        2026 => { easter => [ 3, 30 ], pentecost => [ 5, 18 ] },
    },
);
for my $calendar ( sort keys %known ) {
    for my $year ( sort keys %{ $known{$calendar} } ) {
        for my $feast ( sort keys %{ $known{$calendar}{$year} } ) {
            is_deeply( [ moveable_feast( $feast, $year, $calendar ) ],
                $known{$calendar}{$year}{$feast}, "$calendar $feast $year" );
        }
    }
}
is_deeply( [ moveable_feast( 'good_friday', 2026 ) ], [ 4, 3 ], 'the calendar defaults to gregorian' );
is_deeply( [ moveable_feast( 'easter', 2026, undef ) ], [ 4, 5 ], 'an undef calendar means gregorian' );

# --- Check every year against the reference file, with date arithmetic
# written out here (no code from the module). Easter is a Sunday, so every
# feast has a known weekday too.
my %offset = (
    clean_monday => -48, ash_wednesday => -46, palm_sunday => -7, maundy_thursday => -3,
    good_friday => -2, holy_saturday => -1, easter => 0, easter_monday => 1,
    ascension => 39, pentecost => 49, trinity_sunday => 56,
);
my %weekday = (    # 0 = Sunday
    clean_monday => 1, ash_wednesday => 3, palm_sunday => 0, maundy_thursday => 4,
    good_friday => 5, holy_saturday => 6, easter => 0, easter_monday => 1,
    ascension => 4, pentecost => 0, trinity_sunday => 0,
);

sub is_leap { my $y = shift; return ( $y % 4 == 0 && $y % 100 != 0 ) || $y % 400 == 0 }
sub month_length {
    my ( $y, $m, $gregorian ) = @_;
    return 29 if $m == 2 && ( $gregorian ? is_leap($y) : $y % 4 == 0 );
    return ( 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 )[ $m - 1 ];
}

sub add_days {
    my ( $y, $m, $d, $n, $gregorian ) = @_;
    $d += $n;
    while ( $d > month_length( $y, $m, $gregorian ) ) {
        $d -= month_length( $y, $m, $gregorian );
        $m++;
    }
    while ( $d < 1 ) {
        $m--;
        $d += month_length( $y, $m, $gregorian );
    }
    return ( $m, $d );
}

open( my $fh, '<', 't/data/easter-reference.txt' ) or die "t/data/easter-reference.txt: $!";
my ( %bad, $count );
while (<$fh>) {
    my ( $year, @e ) = split;
    next if $year > 5000;    # orthodox dates run into the next year after 33,000
    $count++;
    my %start = (
        gregorian => [ @e[ 0, 1 ], 1 ],
        orthodox  => [ @e[ 2, 3 ], 1 ],
        julian    => [ @e[ 4, 5 ], 0 ],
    );
    for my $calendar ( sort keys %start ) {
        my ( $em, $ed, $greg ) = @{ $start{$calendar} };
        for my $feast ( sort keys %offset ) {
            my @want = add_days( $year, $em, $ed, $offset{$feast}, $greg );
            my @got = moveable_feast( $feast, $year, $calendar );
            push @{ $bad{"$calendar $feast"} }, "$year: got @got, want @want" if "@got" ne "@want";
        }
        my @list = moveable_feasts( $year, $calendar );
        push @{ $bad{"$calendar list"} }, $year if @list != 11;
        my @sorted = sort { $offset{ $a->[0] } <=> $offset{ $b->[0] } } @list;
        push @{ $bad{"$calendar order"} }, $year if "@{[map { $_->[0] } @list]}" ne "@{[map { $_->[0] } @sorted]}";
    }
}
close $fh;
ok( $count > 4000, "checked $count years against the reference" );
is( scalar keys %bad, 0, 'every feast, in every calendar, matches the reference' )
  or diag map { "$_: $bad{$_}[0]\n" } sort keys %bad;

# --- Weekdays, from the operating system's calendar (1971 to 2037 is
# inside every perl's time range).
my @wrong;
for my $year ( 1971 .. 2037 ) {
    for my $feast ( sort keys %weekday ) {
        my ( $m, $d ) = moveable_feast( $feast, $year );
        my $wday = ( gmtime( timegm( 0, 0, 12, $d, $m - 1, $year ) ) )[6];
        push @wrong, "$feast $year" if $wday != $weekday{$feast};
    }
}
is( scalar @wrong, 0, 'every feast falls on its weekday, 1971 to 2037' ) or diag "@wrong[0..9]";

# --- moveable_feasts
my @feasts = moveable_feasts(2026);
is( scalar @feasts, 11, 'moveable_feasts lists 11 feasts' );
is_deeply( $feasts[0], [ 'clean_monday', 2, 16 ], 'the first is Clean Monday' );
is_deeply( $feasts[-1], [ 'trinity_sunday', 5, 31 ], 'the last is Trinity Sunday' );
is_deeply( [ map { $_->[0] } @feasts ],
    [qw(clean_monday ash_wednesday palm_sunday maundy_thursday good_friday holy_saturday
        easter easter_monday ascension pentecost trinity_sunday)],
    'they are in calendar order' );

# --- Errors
eval { moveable_feast( 'groundhog_day', 2026 ) };
like( $@, qr/^Unknown feast 'groundhog_day' at /, 'unknown feast' );
eval { moveable_feast( undef, 2026 ) };
like( $@, qr/^Feast is required at /, 'missing feast' );
eval { moveable_feast( 'easter', 2026, 'mayan' ) };
like( $@, qr/^Unknown calendar 'mayan' \(use gregorian, orthodox or julian\) at /, 'unknown calendar' );
eval { moveable_feast( 'easter', 0 ) };
like( $@, qr/^Year must be a positive whole number, not '0' at /, 'bad year' );
eval { moveable_feast( 'easter', 'x' ) };
like( $@, qr/^Year must be a positive whole number/, 'non-numeric year' );
eval { moveable_feasts( 2026, 'mayan' ) };
like( $@, qr/^Unknown calendar 'mayan'/, 'moveable_feasts passes on the calendar error' );
eval { moveable_feast( 'pentecost', 35_000, 'orthodox' ) };
like( $@, qr/^pentecost for year 35000 falls in year 35001 at /, 'a feast that leaves the year croaks' );

# The default exports are unchanged: the new functions are opt-in.
{
    package Plain;
    Date::Easter->import;
    package main;
    ok( Plain->can($_), "$_ is exported by default" )
      for qw(easter gregorian_easter orthodox_easter julian_easter);
    ok( !Plain->can($_), "$_ is not exported by default" )
      for qw(moveable_feast moveable_feasts easter_datetime);
}

done_testing();
