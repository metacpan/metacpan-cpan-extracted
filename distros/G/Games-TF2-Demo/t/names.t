use v5.26;
use warnings;

use Test2::V0;

use Games::TF2::Demo::Names qw(team_name player_class_name building_kind_name projectile_kind_name);

is( [ map { team_name($_) } 0 .. 4 ],             [qw(unassigned spectator red blue unassigned)],                                   'teams, an unknown one unassigned as in the tool' );
is( [ map { player_class_name($_) } 0 .. 10 ],    [qw(unknown scout sniper soldier demoman medic heavy pyro spy engineer unknown)], 'player classes' );
is( [ map { building_kind_name($_) } 0 .. 4 ],    [qw(sentry dispenser teleporter_entrance teleporter_exit unknown)],               'building kinds' );
is( [ map { projectile_kind_name($_) } 0 .. 12 ], [qw(rocket sentry_rocket pipe sticky loose_cannon flare arrow healing_bolt jar cleaver ball other unknown)], 'projectile kinds' );

done_testing;
