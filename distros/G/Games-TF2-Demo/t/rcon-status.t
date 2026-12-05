use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use Games::TF2::Server::Rcon::Status;

my $output = <<'STATUS';
hostname: ETF2L "Test" Server
version : 9862137/24 9862137 secure
udp/ip  : 0.0.0.0:27015  (public ip: 203.0.113.5)
steamid : [G:1:1234567] (85568392921273927)
account : not logged in  (No account specified)
map     : cp_badlands at: 0 x, 0 y, 0 z
tags    : cp,increased_maxplayers
sourcetv:  port 27020, delay 90.0s
players : 2 humans, 1 bots (24 max)
edicts  : 1012 used of 2048 max
# userid name                uniqueid            connected ping loss state  adr
#      2 "SourceTV"          BOT                                     active
#      3 "Dave "the" Scout"  [U:1:12345]         01:05       50    0 active 198.51.100.7:27005
#      4 "Long Stay"         [U:1:1]              1:02:03    80    2 spawning 198.51.100.8:27005
STATUS

my $status = Games::TF2::Server::Rcon::Status->parse($output);
is( $status->hostname,    'ETF2L "Test" Server',       'hostname' );
is( $status->version,     '9862137/24 9862137 secure', 'version' );
is( $status->map,         'cp_badlands',               'map' );
is( $status->max_players, 24,                          'max_players' );

my @players = $status->players;
is( scalar @players, 3, 'every row, SourceTV included' );
is(
	[
		map {
			{
				user_id => $_->user_id, name => $_->name, steam_id => $_->steam_id, bot => $_->bot, connected_seconds => $_->connected_seconds, ping => $_->ping, loss => $_->loss, state => $_->state,
				address => $_->address
			}
		} @players
	],
	[
		{ user_id => 2, name => 'SourceTV',         steam_id => undef,               bot => 1, connected_seconds => undef, ping => undef, loss => undef, state => 'active', address => undef },
		{ user_id => 3, name => 'Dave "the" Scout', steam_id => '76561197960278073', bot => 0, connected_seconds => 65,   ping => 50, loss => 0, state => 'active',   address => '198.51.100.7:27005' },
		{ user_id => 4, name => 'Long Stay',        steam_id => '76561197960265729', bot => 0, connected_seconds => 3723, ping => 80, loss => 2, state => 'spawning', address => '198.51.100.8:27005' },
	],
	'the players'
);

my $error = dies { Games::TF2::Server::Rcon::Status->parse(qq{Unknown command "status"\n}) };
isa_ok( $error, ['Games::TF2::Demo::Error::Malformed'], 'an answer that is no status' );

done_testing;
