#!perl
# a compiled condition must hold on to nothing of its parsing... the closures the
# parser is made of call each other, so left be they are never freed, and a
# program that loads its rules again and again grows by them
use 5.006;
use strict;
use warnings;
use Test::More;
use Scalar::Util qw( weaken );

use Log::Gate::Predicate qw( compile_condition );

foreach my $condition ( 'a and (b or not a)', '1 of them', 'a and (b', 'a or nope', 'a b' ) {
	my $selections = { 'a' => [], 'b' => [] };
	my $ast        = eval { compile_condition( $condition, $selections, 'the condition' ) };
	my $held       = $selections;
	weaken($held);
	undef($selections);
	ok( !defined($held), '"' . $condition . '", ' . ( defined($ast) ? 'compiled' : 'refused' ) . ', leaves its selections to be freed' );
}

is_deeply(
	compile_condition( 'a and not b', { 'a' => [], 'b' => [] }, 'the condition' ),
	[ 'and', [ 'sel', 'a' ], [ 'not', [ 'sel', 'b' ] ] ],
	'and the tree is as it was'
);
ok( !eval { compile_condition( 'a b', { 'a' => [], 'b' => [] }, 'the condition' ); 1 }, 'a condition that is refused' );
like( $@, qr/^the condition has trailing tokens after "b"/, 'still says why' );

done_testing;
