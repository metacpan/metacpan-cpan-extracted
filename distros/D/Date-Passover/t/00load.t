use strict;
use warnings;
use Test::More;

use_ok('Date::GoldenNumber');
use_ok('Date::Passover');

ok( defined $Date::Passover::VERSION,     'Date::Passover has a version' );
ok( defined $Date::GoldenNumber::VERSION, 'Date::GoldenNumber has a version' );
like( $Date::Passover::VERSION, qr/^\d+\.\d\d$/, 'version looks like x.yy' );

can_ok( 'main', qw(passover roshhashanah golden) );

done_testing();
