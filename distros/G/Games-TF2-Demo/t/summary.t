use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use TestDemos qw(process_6v6_demo);

my $path = process_6v6_demo();

my $demo = Games::TF2::Demo->new( file => $path, summary => 1 );
$demo->run( TestDemos::Quiet->new );
my $summary = $demo->summary;

# The values of the tfdemo tool's summary command.
is(
	[ scalar $summary->users, scalar $summary->chat, scalar $summary->deaths, scalar $summary->direct_hits, scalar $summary->rounds, scalar $summary->pauses ],
	[ 13, 49, 216, 62, 7, 0 ], 'users, chat lines, deaths, direct hits, rounds and pauses'
);
is( [ $summary->start_tick, sprintf( '%.9g', $summary->tick_interval ) ], [ 14741, '0.0149999997' ], 'start tick and tick interval' );

my ($user) = grep { $_->user_id == 5 } $summary->users;
like(
	$user,
	object {
		call entity_index    => 4;
		call name            => 'BLU 1';
		call steam_id        => '[U:1:1000000003]';
		call is_bot          => 0;
		call team            => 3;
		call team_name       => 'blue';
		call classes         => { demoman  => 27 };
		call scores          => { points   => 47, kills => 25, deaths => 18, damage => 8236, bonus_points => 20, support => 0 };
		call match_scores    => { captures => 2,  kills => 25, deaths => 18, dominations => 6, damage => 6596, assists => 13, bonus_points => 2, points => 47 };
		call round_scores    => hash { field kills => 0; etc };
		call scoreboard_sent => 1;
	},
	'user 5'
);

like( ( $summary->chat )[10], object { call tick => 16577; call kind => 'TF_Chat_All'; call client => 8; call from => 'RED 4'; call text => '!' }, 'a chat line' );
like(
	( $summary->deaths )[0],
	object { call tick => 29; call victim => 13; call attacker => 5; call has_assister => 0; call weapon => 'tf_projectile_pipe'; call custom_kill => 0; call feign_death => 0 },
	'the first death'
);
like(
	( $summary->direct_hits )[0],
	object { call tick => 5545; call victim => 11; call attacker => 2; call victim_user_id => 12; call attacker_user_id => 3; call kind_name => 'rocket'; call critical => 0; call damage => 48 },
	'the first direct hit'
);
is( [ map { [ $_->end_tick, $_->winner_name, sprintf( '%.9g', $_->length ) ] } ( $summary->rounds )[ 0, 1 ] ], [ [ 14793, 'red', '216.884979' ], [ 46551, 'red', '459.360016' ] ], 'the first rounds' );

isa_ok( dies { Games::TF2::Demo->new( file => $path )->summary }, ['Games::TF2::Demo::Error::State'], 'no summary without the option' );

done_testing;
