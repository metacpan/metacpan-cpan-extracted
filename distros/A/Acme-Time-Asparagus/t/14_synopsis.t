use strict;
use warnings;
use Test::More;

use Acme::Time::Asparagus qw(veggietime realtime);
use Acme::Time::DimSum    ();
use Acme::Time::Donut     ();
use Acme::Time::Aubergine ();

# The examples in the SYNOPSIS and FUNCTIONS sections, with the answers
# the documentation gives.
is( veggietime('12:40'), 'Onion before Tomato',   'Asparagus SYNOPSIS 12:40' );
is( veggietime('2:53'),  'Red Pepper before Carrot', 'Asparagus SYNOPSIS 2:53' );
is( veggietime('7:45'),  'Corn before Onion',     'Asparagus SYNOPSIS 7:45' );
is( realtime('Carrot past Onion'), '8:15',        'Asparagus realtime' );
is( realtime('Cabbage'),           '12:00',       'Asparagus realtime Cabbage' );
is( veggietime('12:58'), 'Tomato',                'rounds up to the next hour' );
is( veggietime('12:57'), 'Red Pepper before Tomato', 'rounds to 55' );
is( veggietime('8:45'),  'Corn before Corn',      '8:45 is Corn before Corn' );

{
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    is( veggietime( '5:07', 'en_GB' ), 'Tomato past Spring Onion',
        'the deprecated language argument still works' );
    is( scalar @warnings, 1, 'and warns once' );
}

# Acme::Time::Clock SYNOPSIS.
use Acme::Time::Clock 'sushi';
my $clock = Acme::Time::Clock->new('sushi');
is( $clock->time('5:38'), 'Tekka before Tamago', 'Clock SYNOPSIS time' );
is( $clock->untime('Tekka before Tamago'), '5:40', 'Clock SYNOPSIS untime' );
is( join( ', ', Acme::Time::Clock->list ), 'asparagus, aubergine, dimsum, donut, sushi', 'Clock SYNOPSIS list' );
is( sushitime('12:00'), 'California Roll', 'Clock SYNOPSIS sushitime' );

my %module = (
    'Acme::Time::Aubergine' => [ \&Acme::Time::Aubergine::veggietime, \&Acme::Time::Aubergine::realtime,
        'Onion before Pumpkin' ],
    'Acme::Time::DimSum' => [ \&Acme::Time::DimSum::sushitime, \&Acme::Time::DimSum::realtime,
        'Fried Won Ton before Spring Roll' ],
    'Acme::Time::Donut' => [ \&Acme::Time::Donut::donuttime, \&Acme::Time::Donut::realtime,
        'Blueberry Muffin before Powdered Sugar Donut' ],
);
for my $class ( sort keys %module ) {
    my ( $there, $back, $phrase ) = @{ $module{$class} };
    is( $there->('5:38'), $phrase, "$class SYNOPSIS 5:38" );
    is( $back->($phrase), '5:40',  "$class SYNOPSIS realtime" );
}

done_testing();
