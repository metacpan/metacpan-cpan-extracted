use strict;
use warnings;
use Test::More;

use Acme::Time::Asparagus ();
use Acme::Time::Aubergine ();
use Acme::Time::DimSum    ();
use Acme::Time::Donut     ();

my %clock = (
    'Acme::Time::Asparagus' => [ \&Acme::Time::Asparagus::veggietime, \&Acme::Time::Asparagus::realtime ],
    'Acme::Time::Aubergine' => [ \&Acme::Time::Aubergine::veggietime, \&Acme::Time::Aubergine::realtime ],
    'Acme::Time::DimSum'    => [ \&Acme::Time::DimSum::sushitime,     \&Acme::Time::DimSum::realtime ],
    'Acme::Time::Donut'     => [ \&Acme::Time::Donut::donuttime,      \&Acme::Time::Donut::realtime ],
);

# Going there and back lands on the nearest five minutes, on a twelve-hour
# face. Check all 1440 minutes on every clock.
for my $class ( sort keys %clock ) {
    my ( $there, $back ) = @{ $clock{$class} };
    my @bad;
    for my $total ( 0 .. 24 * 60 - 1 ) {
        my $time = sprintf( '%d:%02d', int( $total / 60 ), $total % 60 );

        my $mark = 5 * int( ( $total + 2 ) / 5 );    # nearest five minutes
        my $hour = int( $mark / 60 ) % 12 || 12;
        my $want = sprintf( '%d:%02d', $hour, $mark % 60 );

        my $got = eval { $back->( $there->($time) ) };
        push @bad, "$time: got " . ( $got // "undef ($@)" ) . ", want $want"
            unless defined $got && $got eq $want;
    }
    is( scalar @bad, 0, "$class: realtime undoes the clock for every minute" )
        or diag( join "\n", @bad[ 0 .. ( $#bad < 9 ? $#bad : 9 ) ] );
}

# Spelled out
my $r = \&Acme::Time::Asparagus::realtime;
is( $r->('Carrot past Onion'),      '8:15',  'past' );
is( $r->('Corn before Onion'),      '7:45',  'before' );
is( $r->('Red Pepper before Tomato'), '12:55', 'before one is twelve' );
is( $r->('Cabbage'),                '12:00', 'twelve' );
is( $r->('Tomato'),                 '1:00',  'one' );
is( $r->('Brussels Sprout'),        '10:00', 'a name with a space' );
is( $r->('  carrot   PAST onion '), '8:15',  'case and spaces do not matter' );
is( Acme::Time::Donut::realtime('Cheese & Strawberry Danish'), '4:00', 'a name with &' );
is( Acme::Time::Donut::realtime('Chocolate Donut w/Peanuts'), '10:00', 'a name with /' );
is( Acme::Time::DimSum::realtime('Sui Mai before Fried Won Ton'), '7:45', 'DimSum' );

# Errors
my @bad = (
    [ 'Potato',                 qr/Cannot understand 'Potato'/ ],
    [ '',                       qr/Cannot understand ''/ ],
    [ 'Carrot past',            qr/Cannot understand 'Carrot past'/ ],
    [ 'Carrot after Onion',     qr/Cannot understand/ ],
    [ 'Corn past Onion',        qr/use 'before' after the half hour/ ],
    [ 'Carrot before Onion',    qr/use 'past' up to the half hour/ ],
    [ 'Pumpkin past Potato',    qr/Cannot understand/ ],
    [ 'Tomato Onion',           qr/Cannot understand/ ],
);
for my $case (@bad) {
    my ( $phrase, $message ) = @$case;
    my $ok = eval { $r->($phrase); 1 };
    ok( !$ok, "'$phrase' croaks" );
    like( $@, $message, "'$phrase' says why" );
}
eval { $r->(undef) };
like( $@, qr/phrase is required/, 'undef croaks' );
eval { $r->( [] ) };
like( $@, qr/phrase is required/, 'a reference croaks' );

done_testing();
