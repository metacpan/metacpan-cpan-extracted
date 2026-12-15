use strict;
use warnings;
use Test::More;
use version ();

use_ok('Math::RiceMath');
ok( version::is_strict($Math::RiceMath::VERSION), 'VERSION is strict CPAN format' );
my @mods = Math::RiceMath->pure_perl_modules;
ok( scalar(@mods) == 14, 'lists all 14 Wave 1 pure-Perl modules' );

done_testing();
