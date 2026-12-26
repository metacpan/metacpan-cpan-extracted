#!perl
use 5.006;
use strict;
use warnings;
use Test::More;

use Log::Parser ();

my $parsed = Log::Parser::parse( 'json',
	'{"c":"ACCESS","msg":"Authentication failed","n":5,"ok":true,"bad":false,"nothing":null,"attr":{"remote":"192.0.2.5:54321","deep":{"deeper":"x"}},"tags":["a","b"]}'
);
ok( defined($parsed), 'line parsed' ) || BAIL_OUT('the most basic line did not parse');
is( $parsed->{format}, 'json', 'format' );
my $fields = $parsed->{fields};
is( ref($fields),                 'HASH',                  'fields is a hash' );
is( $fields->{c},                 'ACCESS',                'top level scalar' );
is( $fields->{msg},               'Authentication failed', 'string with spaces' );
is( $fields->{n},                 5,                       'number kept' );
is( $fields->{ok},                1,                       'true flattens to 1' );
is( $fields->{bad},               0,                       'false flattens to 0' );
ok( !exists( $fields->{nothing} ), 'null counts as absent' );
is( $fields->{'attr.remote'},     '192.0.2.5:54321',       'nested hash dotted' );
is( $fields->{'attr.deep.deeper'}, 'x',                    'deeper nesting dotted' );
is( $fields->{'tags.0'},          'a',                     'array indexed' );
is( $fields->{'tags.1'},          'b',                     'array indexed further' );

# depth cap... build 12 levels of nesting, the bottom is dropped
my $deep_json = '"leaf"';
foreach my $level ( 1 .. 12 ) {
	$deep_json = '{"d":' . $deep_json . '}';
}
$parsed = Log::Parser::parse( 'json', $deep_json );
ok( defined($parsed), 'deep line still parses' );
ok( !( grep { /leaf/ } values( %{ $parsed->{fields} } ) ), 'past the depth cap is dropped' );

# literal dotted key colliding with nesting is last wins, not a crash
$parsed = Log::Parser::parse( 'json', '{"a.b":"literal","a":{"b":"nested"}}' );
ok( defined($parsed), 'colliding line parses' );
ok( defined( $parsed->{fields}{'a.b'} ), 'the collided path exists' );

# and it is the literal one, every time and whichever is first in the line
foreach ( 1 .. 50 ) {
	foreach my $line ( '{"a.b":"literal","a":{"b":"nested"}}', '{"a":{"b":"nested"},"a.b":"literal"}' ) {
		$parsed = Log::Parser::parse( 'json', $line );
		if ( $parsed->{fields}{'a.b'} ne 'literal' ) {
			fail('the literal dotted key wins');
		}
	}
	$parsed = Log::Parser::parse( 'json', '{"a.b":{"c":1},"a":{"b":{"c":2},"b.c":3},"a.b.c":4,"t.0":"x","t":["y"]}' );
	if ( $parsed->{fields}{'a.b.c'} ne '4' || $parsed->{fields}{'t.0'} ne 'x' ) {
		fail('the most literal of several wins');
	}
}
$parsed = Log::Parser::parse( 'json', '{"a.b":null,"a":{"b":"nested"}}' );
is( $parsed->{fields}{'a.b'}, 'nested', 'a null does not win' );

# garbage
is( Log::Parser::parse( 'json', '[1,2,3]' ),           undef, 'non-object JSON returns undef' );
is( Log::Parser::parse( 'json', '{"truncated":' ),     undef, 'truncated JSON returns undef' );
is( Log::Parser::parse( 'json', 'not json at all' ),   undef, 'non-JSON returns undef' );
is( Log::Parser::parse( 'json', undef ),               undef, 'undef returns undef' );

ok( Log::Parser::is_known('json'), 'json is a known parser' );

done_testing;
