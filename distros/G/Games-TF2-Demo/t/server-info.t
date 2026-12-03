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
is( $demo->server_info, undef, 'none before the server info' );
$demo->step( TestDemos::Quiet->new ) foreach 1 .. 3;

# The server_info of the tfdemo tool's info command.
like(
	$demo->server_info,
	object {
		call protocol      => 24;
		call is_hltv       => 1;
		call is_dedicated  => 1;
		call max_classes   => 363;
		call player_slot   => 0;
		call max_clients   => 25;
		call tick_interval => within( 0.015, 1e-9 );
		call os            => 'linux';
		call game_dir      => 'tf';
		call map_name      => 'cp_process_f12';
		call sky_name      => 'sky_trainyard_01';
		call host_name     => 'SourceTV';
		call is_replay     => 0;
	},
	'the server info'
);

$demo->run( TestDemos::Quiet->new );
like(
	$demo->diagnostics,
	object { call older_frame_deltas => 0; call unknown_snapshot_tables => 0; call undecodable_user_messages => 0; call dropped_sound_messages => 0 },
	'the diagnostics'
);

done_testing;
