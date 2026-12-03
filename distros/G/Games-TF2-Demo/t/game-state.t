use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use Object::Pad 0.800;
use TestDemos qw(process_6v6_demo);

my $path = process_6v6_demo();

my $state = Games::TF2::Demo->new( file => $path )->game_state_at(20000);

# The values of the tfdemo tool's gamestate command at tick 20000.
is( [ $state->demo_tick, $state->server_tick ], [ 20000, 34741 ], 'the first packet frame at or after the tick' );
is( [ [ $state->world_min->to_array ], [ $state->world_max->to_array ] ], [ [ -14892, -4224, -14672 ], [ 5056, 15420, 1728 ] ], 'the bounds of the map' );
is( [ scalar $state->players, scalar $state->buildings, scalar $state->projectiles, scalar $state->control_points, scalar $state->carts ], [ 13, 0, 2, 5, 0 ], 'the lists' );

like(
	( $state->players )[3],
	object {
		call entity_index      => 4;
		call user_id           => 5;
		call name              => 'BLU 1';
		call team_name         => 'blue';
		call player_class      => 4;
		call player_class_name => 'demoman';
		call alive             => 1;
		call health            => 38;
		call max_health        => 175;
		call origin            => object { call to_string => '(-495.875, 96.75, 639.625)' };
		call ping              => 28;
		call score             => 4;
		call deaths            => 1;
		call damage            => 326;
		call conditions        => array { all_items match qr/\A[0-9]+\z/; etc };
	},
	'a player'
);
like(
	( $state->projectiles )[0],
	object { call entity_index => 489; call class_name => 'CTFProjectile_Rocket'; call kind_name => 'rocket'; call team_name => 'blue'; call launcher => 403; call owner => 13 },
	'a projectile'
);
like( ( $state->control_points )[2], object { call index => 2; call owner_name => 'red'; call capping_team_name => 'unassigned'; call locked => 0; call visible => 1 }, 'a control point' );

class LastTick :does(Games::TF2::Demo::Handler) {
	field $demo_tick :reader;
	method on_tick ($tick) { $demo_tick = $tick->demo_tick }
}

my $demo    = Games::TF2::Demo->new( file => $path );
my $handler = LastTick->new;
$demo->step($handler) foreach 1 .. 100;
is( $demo->game_state->demo_tick, $handler->demo_tick, 'game_state reads the state between steps' );

is( Games::TF2::Demo->new( file => $path, entities => 0 )->game_state_at(200000), undef, 'undef when the demo ends before the tick' );

done_testing;
