use strict;
use warnings;
use Test::More;

BEGIN {
    use_ok('Acme::Time::Asparagus');
}

is( veggietime('12:00'), 'Cabbage', '12 is Cabbage' );
is( veggietime('1:00'), 'Tomato', '1 is Tomato' );
is( veggietime('8:13'),  'Carrot past Onion' );
is( veggietime('7:45'),  'Corn before Onion' );
is( veggietime('14:29'), 'Pumpkin past Eggplant' );

# Legacy stuff ... the language argument is deprecated and warns.
{
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    is( veggietime( '14:29', 'en_gb' ), 'Pumpkin past Aubergine' );
    is( scalar @warnings, 1, 'one warning for the language argument' );
    like( $warnings[0], qr/Language argument is deprecated/, 'and it says so' );
}

done_testing();
