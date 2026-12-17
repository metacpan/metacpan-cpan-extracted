#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use Monitoring::Sneck::DangerNoodle::Names qw(valid_name parse_full_name full_name);

foreach my $good (qw(a web-01 web.01 web_01 a_b_c A9 a__b a-b.c 1)) {
	ok( valid_name($good), 'valid: ' . $good );
}

foreach my $bad ( '', 'a--b', 'a..b', 'a.-b', 'a-.b', '-a', 'a-', '.a', 'a.', '_a', 'a_', 'a b', 'a:b', 'a*', 'a/b' ) {
	ok( !valid_name($bad), 'invalid: "' . $bad . '"' );
}
ok( !valid_name(undef), 'invalid: undef' );

is_deeply( [ parse_full_name('www:web:web-01') ], [ 'www', 'web', 'web-01' ], 'parse_full_name' );
ok( !eval { parse_full_name('www:web');          1 }, 'parse_full_name dies on two parts' );
ok( !eval { parse_full_name('www:web:web-01:x'); 1 }, 'parse_full_name dies on four parts' );
ok( !eval { parse_full_name('www:-web:web-01');  1 }, 'parse_full_name dies on a bad name' );

is( full_name( 'www', 'web', 'web-01' ), 'www:web:web-01', 'full_name' );

done_testing;
