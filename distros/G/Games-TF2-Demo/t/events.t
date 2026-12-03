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

# The first player_death of the demo as the tfdemo tool's events command
# prints it (bools as 0 and 1).
my %first_death = (
	userid             => 13,     victim_entindex      => 12, inflictor_entindex => 471, attacker            => 5,                    weapon          => 'tf_projectile_pipe', weaponid           => 53,
	damagebits         => 262208, customkill           => 0,  assister           => -1,  weapon_logclassname => 'tf_projectile_pipe', stun_flags      => 0,                    death_flags        => 0,
	silent_kill        => 0,      playerpenetratecount => 0,  assister_fallback  => '',  kill_streak_total   => 0,                    kill_streak_wep => 0,                    kill_streak_assist => 0,
	kill_streak_victim => 4,      ducks_streaked       => 0,  duck_streak_total  => 0,   duck_streak_assist  => 0,                    duck_streak_victim => 0,                 rocket_jump        => 0,
	weapon_def_index   => 206,    crit_type            => 0,
);

class Events :does(Games::TF2::Demo::Handler) {
	field $count :reader = 0;
	field @first;
	method first ()               { return [@first] }
	method on_game_event ($event) { ++$count; push @first, $event if @first < 3 }
}

my $handler = Events->new;
Games::TF2::Demo->new( file => $path, entities => 0 )->run($handler);
my ( $healed, $hurt, $death ) = $handler->first->@*;

is( $handler->count,                                                              19740, 'every game event, as the tool counts them' );
is( [ $healed->name, $healed->demo_tick, $healed->server_tick, $healed->values ], [ 'player_healed', 1, 14741, { patient => 13, healer => 11, amount => 24 } ], 'the first event' );
is( $death->name,                                                                 'player_death',                                                               'the third event' );
is( $death->values,                                                               \%first_death,                                                                'with each key read by its index' );

done_testing;
