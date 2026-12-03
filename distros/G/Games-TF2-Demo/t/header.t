use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use TestDemos qw(process_6v6_demo);

my $header = Games::TF2::Demo->new( file => process_6v6_demo() )->header;

is(
	$header,
	object {
		call stamp            => 'HL2DEMO';
		call demo_protocol    => 3;
		call network_protocol => 24;
		call server_name      => 'anonymous server';
		call client_name      => 'SourceTV Demo';
		call map_name         => 'cp_process_f12';
		call game_directory   => 'tf';
		call playback_time    => 1821.044921875;
		call playback_ticks   => 121403;
		call playback_frames  => 121375;
		call signon_length    => 1039531;
	},
	'the header of process-6v6.dem'
);

done_testing;
