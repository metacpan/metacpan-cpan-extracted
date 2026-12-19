use strict;
use warnings;
use Test::More;

# Date::GoldenNumber moved to its own distribution, Date-GoldenNumber
# (https://github.com/rbowen/date-goldennumber). Date::Passover has not
# used it since 2.00.

sub slurp {
    my $file = shift;
    open my $fh, '<', $file or return '';
    local $/;
    return <$fh>;
}

{
    ok( !-e 'lib/Date/GoldenNumber.pm', 'lib/Date/GoldenNumber.pm is gone' );
    ok( !-e 't/01goldennumber.t', 't/01goldennumber.t is gone' );
    unlike( slurp('MANIFEST'), qr/GoldenNumber/, 'MANIFEST does not list Date::GoldenNumber' );
    unlike( slurp('Makefile.PL'), qr/GoldenNumber/, 'Makefile.PL does not need Date::GoldenNumber' );
    unlike( slurp('lib/Date/Passover.pm'), qr/^use Date::GoldenNumber/m, 'Date::Passover does not load it' );
    like( slurp('lib/Date/Passover.pm'), qr{github\.com/rbowen/date-goldennumber},
        'the POD says where Date::GoldenNumber went' );
    like( slurp('ChangeLog'), qr/Date::GoldenNumber .*moved/s, 'ChangeLog records the move' );
}

done_testing();
