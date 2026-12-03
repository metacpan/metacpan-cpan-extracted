use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use TestDemos qw(process_6v6_demo read_bytes);

my $path = process_6v6_demo();

subtest 'a file and its bytes open as the same demo' => sub {
	my $from_file   = Games::TF2::Demo->new( file => $path );
	my $from_memory = Games::TF2::Demo->new( data => read_bytes($path) );
	my @fields      = qw(stamp demo_protocol network_protocol server_name client_name map_name game_directory playback_time playback_ticks playback_frames signon_length);
	is( [ map { $from_memory->header->$_ } @fields ], [ map { $from_file->header->$_ } @fields ], 'same header' );
	is( $from_file->header->map_name,                 'cp_process_f12',                           'of the demo' );
};

subtest 'new needs exactly one of file and data' => sub {
	isa_ok( dies { Games::TF2::Demo->new },                                   ['Games::TF2::Demo::Error::Argument'], 'neither' );
	isa_ok( dies { Games::TF2::Demo->new( file => $path, data => 'x' ) },     ['Games::TF2::Demo::Error::Argument'], 'both' );
	isa_ok( dies { Games::TF2::Demo->new( file => $path, colour => 1 ) },     ['Games::TF2::Demo::Error::Argument'], 'an unknown option' );
	isa_ok( dies { Games::TF2::Demo->new( data => "HL2DEMO\0\x{263A}" ) },    ['Games::TF2::Demo::Error::Argument'], 'characters in data' );
	isa_ok( dies { Games::TF2::Demo->new( file => "$path.does-not-exist" ) }, ['Games::TF2::Demo::Error::IO'],       'a missing file' );
};

done_testing;
