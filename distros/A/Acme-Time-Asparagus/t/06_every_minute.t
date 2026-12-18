use strict;
use warnings;
use Test::More;

use Acme::Time::Asparagus ();
use Acme::Time::Aubergine ();
use Acme::Time::DimSum    ();
use Acme::Time::Donut     ();

# Every minute of the day, on every clock, checked against a second way
# of working out the answer. The module splits the time into hour and
# minute. This reference works on minutes since midnight: round to the
# nearest five-minute mark, then name that mark.
my %clock = (
    'Acme::Time::Asparagus' => \&Acme::Time::Asparagus::veggietime,
    'Acme::Time::Aubergine' => \&Acme::Time::Aubergine::veggietime,
    'Acme::Time::DimSum'    => \&Acme::Time::DimSum::sushitime,
    'Acme::Time::Donut'     => \&Acme::Time::Donut::donuttime,
);

sub reference {
    my ( $list, $total ) = @_;
    my $mark  = 5 * int( ( $total + 2 ) / 5 );
    my $hour  = int( $mark / 60 );
    my $min   = $mark % 60;
    my $hword = sub { $list->[ ( $_[0] % 12 || 12 ) - 1 ] };

    return $hword->($hour) if $min == 0;
    my $mword = $list->[ $min / 5 - 1 ];
    return "$mword past " . $hword->($hour) if $min <= 30;
    return "$mword before " . $hword->( $hour + 1 );
}

for my $class ( sort keys %clock ) {
    my $list = do { no strict 'refs'; ${"${class}::times"} };
    is( scalar @$list, 12, "$class has twelve things on its clock" );
    my %seen;
    my $bad = 0;
    my @bad;
    for my $total ( 0 .. 24 * 60 ) {
        my ( $h, $m ) = ( int( $total / 60 ), $total % 60 );
        my $time = sprintf( '%d:%02d', $h, $m );
        my $got  = $clock{$class}->($time);
        my $want = reference( $list, $total );
        $seen{$got}++;
        next if defined $got && $got eq $want;
        $bad++;
        push @bad, "$time: got '" . ( $got // 'undef' ) . "', want '$want'";
    }
    is( $bad, 0, "$class: all 1441 times from 0:00 to 24:00 are right" )
        or diag( join "\n", @bad[ 0 .. ( $#bad < 9 ? $#bad : 9 ) ] );

    # 12 hours x 12 marks, and 12:00 and 24:00 share a name with 0:00.
    is( scalar keys %seen, 144, "$class uses all 144 phrasings" );
}

# The edges that used to be risky, spelled out for one clock.
my %edge = (
    '0:00'  => 'Cabbage',
    '0:02'  => 'Cabbage',
    '0:03'  => 'Tomato past Cabbage',
    '0:58'  => 'Tomato',
    '0:59'  => 'Tomato',
    '11:58' => 'Cabbage',
    '11:59' => 'Cabbage',
    '12:00' => 'Cabbage',
    '12:25' => 'Green Onion past Cabbage',
    '12:33' => 'Asparagus before Tomato',
    '12:58' => 'Tomato',
    '12:59' => 'Tomato',
    '13:00' => 'Tomato',
    '23:55' => 'Red Pepper before Cabbage',
    '23:57' => 'Red Pepper before Cabbage',
    '23:58' => 'Cabbage',
    '23:59' => 'Cabbage',
    '24:00' => 'Cabbage',
);
for my $time ( sort keys %edge ) {
    is( Acme::Time::Asparagus::veggietime($time), $edge{$time}, $time );
}

# Seconds are accepted and ignored. Whitespace and one-digit minutes too.
is( Acme::Time::Asparagus::veggietime('5:07:59'), 'Tomato past Green Onion', 'seconds' );
is( Acme::Time::Asparagus::veggietime(' 5:07 '),  'Tomato past Green Onion', 'spaces' );
is( Acme::Time::Asparagus::veggietime('5:7'),     'Tomato past Green Onion', 'one-digit minute' );

# No argument means now. The answer must be one of the 144.
{
    my $now = Acme::Time::Asparagus::veggietime();
    like( $now, qr/^[A-Z][A-Za-z ]+$/, 'default time returns a phrase' );
}

done_testing();
