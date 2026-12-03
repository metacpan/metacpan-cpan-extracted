use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use TestDemos qw(process_6v6_demo);

my $path = process_6v6_demo();

my $demo = Games::TF2::Demo->new( file => $path, entities => 0 );
is( $demo->player_by_user_id(5), undef, 'no players before the userinfo table' );
$demo->step( TestDemos::Quiet->new ) foreach 1 .. 100;

my @players = $demo->players;
is( [ map { [ $_->entity_index, $_->user_id ] } @players ], [ map { [ $_, $_ + 1 ] } 1 .. 13 ], 'all players, by entity index' );
like(
	$demo->player_by_user_id(5),
	object { call entity_index => 4; call user_id => 5; call name => 'BLU 1'; call steam_id => '[U:1:1000000003]'; call is_bot => 0; call is_hltv => 0 },
	'a player by user id'
);
like( $demo->player_by_entity(1), object { call name => 'SourceTV'; call is_hltv => 1 }, 'a player by entity index' );
is( $demo->player_by_entity(20), undef, 'no player at an empty slot' );
isa_ok( dies { $demo->player_by_user_id('five') }, ['Games::TF2::Demo::Error::Argument'], 'a user id that is no number' );

done_testing;
