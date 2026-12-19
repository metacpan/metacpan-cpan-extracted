use strict;
use warnings;
use Test::More;

BEGIN { use_ok('Date::SundayLetter'); }

can_ok( 'main', qw( sundayletter letter ) );
can_ok( 'Date::SundayLetter', qw( sundayletter letter sundayletters parameter ) );

done_testing();
