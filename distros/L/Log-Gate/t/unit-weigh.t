#!perl
# direct unit tests for Log::Gate::weigh
use 5.006;
use strict;
use warnings;
use Test::More;

use Log::Gate::weigh ();

sub weigh_gate {
	return Log::Gate::weigh->new( 'type' => 'weigh', 'args' => {@_}, 'where' => 'the gate' );
}

sub weighed {
	my ( $data, @gates ) = @_;

	my %offense = ( 'data' => $data );
	foreach my $gate (@gates) {
		is( $gate->ask( \%offense ), 1, 'it vetoes nothing' );
	}
	return $offense{weight_times};
}

is( weighed( {}, weigh_gate( 'times' => 3 ) ), 3, 'times multiplies the weight' );
my $admins = weigh_gate( 'times' => 3, 'when' => [ { 'field' => 'USER', 'op' => 'eq', 'values' => [ 'root', 'admin' ] } ] );
is( weighed( { 'USER' => 'root' }, $admins ), 3,     'with a when that holds' );
is( weighed( { 'USER' => 'neti' }, $admins ), undef, 'and not with one that does not' );
is( weighed( { 'score' => '2.5' }, weigh_gate( 'by' => 'score' ) ), 2.5, 'by multiplies by the number in a var' );
foreach my $not_a_weight ( undef, 'high', '0', '-2' ) {
	is( weighed( { 'score' => $not_a_weight }, weigh_gate( 'by' => 'score' ) ), undef, 'and a var that is no number above nothing leaves it as it was' );
}
is( weighed( { 'USER' => 'root' }, $admins, weigh_gate( 'times' => 2 ) ), 6, 'several multiply one after another' );
is( weigh_gate( 'times' => 2 )->reads_offenders, 0, 'it reads no offender, so it may sit anywhere' );

foreach my $bad ( [ {}, qr/^the gate has neither times nor by/ ], [ { 'times' => 2, 'by' => 'score' }, qr/^the gate has both times and by/ ],
	[ { 'times' => 0 }, qr/^the gate has a times that is not a positive number/ ], [ { 'times' => 2, 'when' => 'root' }, qr/^the gate when/ ] )
{
	ok( !eval { weigh_gate( %{ $bad->[0] } ); 1 }, 'a weigh of ' . ( join( ', ', %{ $bad->[0] } ) || 'nothing' ) . ' is refused' );
	like( $@, $bad->[1], 'and says why' );
}

done_testing();
