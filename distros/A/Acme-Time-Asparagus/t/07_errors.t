use strict;
use warnings;
use Test::More;

use Acme::Time::Asparagus ();
use Acme::Time::DimSum    ();

# Bad input croaks with a message that says what is wrong. It does not
# return a made-up vegetable.
my @bad = (
    [ 'abc',     qr/Cannot understand time 'abc'/ ],
    [ '',        qr/Cannot understand time ''/ ],
    [ '5',       qr/Cannot understand time '5'/ ],
    [ '0',       qr/Cannot understand time '0'/ ],
    [ '5:',      qr/Cannot understand time '5:'/ ],
    [ ':30',     qr/Cannot understand time ':30'/ ],
    [ '-3:00',   qr/Cannot understand time '-3:00'/ ],
    [ '3:-5',    qr/Cannot understand time '3:-5'/ ],
    [ '3.5:00',  qr/Cannot understand time '3\.5:00'/ ],
    [ '12:30pm', qr/Cannot understand time '12:30pm'/ ],
    [ '1:2:3:4', qr/Cannot understand time '1:2:3:4'/ ],
    [ '123:00',  qr/Cannot understand time '123:00'/ ],
    [ '25:00',   qr/Hour '25' is out of range/ ],
    [ '99:99',   qr/Hour '99' is out of range/ ],
    [ '12:60',   qr/Minute '60' is out of range/ ],
    [ '12:99',   qr/Minute '99' is out of range/ ],
    [ '24:01',   qr/past 24:00/ ],
    [ '24:59',   qr/past 24:00/ ],
);

for my $case (@bad) {
    my ( $time, $message ) = @$case;
    my $result = eval { Acme::Time::Asparagus::veggietime($time); 1 };
    ok( !$result, "'$time' croaks" );
    like( $@, $message, "'$time' says why" );
    like( $@, qr/ at \S*07_errors\.t line \d+/, "'$time' blames the caller" );
}

eval { Acme::Time::DimSum::sushitime('nope') };
like( $@, qr/Cannot understand time 'nope'/, 'DimSum croaks too' );

eval { Acme::Time::Asparagus::veggietime( [ 1, 2 ] ) };
like( $@, qr/not a reference/, 'a reference is refused' );

# A clock module with no list of twelve things
{
    package Acme::Time::Broken;
    sub t { Acme::Time::FooClock::time(shift) }
    package Acme::Time::Short;
    our $times = [qw(a b c)];
    sub t { Acme::Time::FooClock::time(shift) }
}
eval { Acme::Time::Broken::t('1:00') };
like( $@, qr/Acme::Time::Broken has no \$times list of twelve/, 'no list' );
eval { Acme::Time::Short::t('1:00') };
like( $@, qr/Acme::Time::Short has no \$times list of twelve/, 'short list' );

done_testing();
