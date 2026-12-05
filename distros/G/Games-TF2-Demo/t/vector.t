use v5.26;
use warnings;
use feature 'signatures';

use Test2::V0;

# Test2::V0 turns every warning on again.
no warnings 'experimental::signatures';

use Games::TF2::Demo::Vector;

sub vector ( $x, $y, $z ) { return Games::TF2::Demo::Vector->new( x => $x, y => $y, z => $z ) }

my $first  = vector( 1, 2, 2 );
my $second = vector( 4, 6, 2 );

is( "$first",                         '(1, 2, 2)',        'stringifies as (x, y, z)' );
is( "@{[ vector( 0.5, -3, 1e20 ) ]}", '(0.5, -3, 1e+20)', 'each component as Perl prints it' );
is( [ $first->to_array ],             [ 1, 2, 2 ],        'to_array' );
is( $first->length,                   3,                  'length' );
is( $first->distance($second),        5,                  'distance' );
ok( $first == vector( 1, 2, 2 ), '==' );
ok( !( $first == $second ),      '== with another vector' );
ok( $first != $second,           '!=' );
ok( !( $first == 'x' ),          'not equal to a string' );
is( [ ( $first + $second )->to_array ], [ 5, 8, 4 ], '+' );
is( [ ( $second - $first )->to_array ], [ 3, 4, 0 ], '-' );
is( [ ( $first * 2 )->to_array ],       [ 2, 4, 4 ], '* a number' );
is( [ ( 0.5 * $second )->to_array ],    [ 2, 3, 1 ], 'a number * the vector' );
is( [ $first->to_array ],               [ 1, 2, 2 ], 'the operands stay as they were' );

isa_ok( dies { $first + 1 },       ['Games::TF2::Demo::Error::Argument'], '+ a number' );
isa_ok( dies { 1 - $first },       ['Games::TF2::Demo::Error::Argument'], 'a number - the vector' );
isa_ok( dies { $first * $second }, ['Games::TF2::Demo::Error::Argument'], '* a vector' );

done_testing;
