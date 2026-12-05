use v5.26;
use warnings;
use feature 'signatures';

use Test2::V0;

# Test2::V0 turns every warning on again.
no warnings 'experimental::signatures';

use IO::Socket::INET;
use lib 't/lib';
use Games::TF2::Server::Player;
use Games::TF2::Server::SourceTV;
use TestDemos qw(process_6v6_demo);

# What new throws for its arguments, before anything is sent.
sub argument_error (%arguments) {
	my $class = delete $arguments{class} // 'Games::TF2::Server::SourceTV';
	my $error = dies { $class->new(%arguments) };
	isa_ok( $error, ['Games::TF2::Demo::Error::Argument'], 'an Argument error' );
	return $error->message;
}

subtest 'arguments of new' => sub {
	like( argument_error( tables  => 'x.dem' ),              qr/new needs an address/, 'no address' );
	like( argument_error( address => '192.168.1.10:27020' ), qr/new needs tables/,     'no tables' );
	my %connection = ( address => '192.168.1.10:27020', tables => 'x.dem' );
	like( argument_error( %connection, bogus           => 1 ),                  qr/new does not take bogus/,    'an unknown argument' );
	like( argument_error( %connection, connect_timeout => 0 ),                  qr/connect_timeout must be/,    'a timeout of 0' );
	like( argument_error( %connection, cvar_answers    => { x => ['nope'] } ),  qr/no cvar status nope/,        'an unknown cvar status' );
	like( argument_error( %connection, cvar_answers    => { x => ['value'] } ), qr/needs the value/,            'a value answer without value' );
	like( argument_error( %connection, steam_id        => 1 ),                  qr/new does not take steam_id/, 'steam_id is a player\'s' );
	like( argument_error( %connection, class => 'Games::TF2::Server::Player', steam_id => '18446744073709551616' ), qr/steam_id must be/, 'a SteamID64 too large' );
};

subtest 'the LAN guard of a player' => sub {
	my $error = dies { Games::TF2::Server::Player->new( address => '8.8.8.8:27015', tables => process_6v6_demo() ) };
	isa_ok( $error, ['Games::TF2::Demo::Error::Rejected'], 'a public address' );
	is( $error->kind, 'rejected', 'its kind' );
};

subtest 'a server that does not answer' => sub {
	my $silent = IO::Socket::INET->new( LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'udp' ) or die "no UDP socket: $!";
	my $error  = dies { Games::TF2::Server::SourceTV->new( address => '127.0.0.1:' . $silent->sockport, tables => process_6v6_demo(), connect_timeout => 200 ) };
	isa_ok( $error, ['Games::TF2::Demo::Error::Timeout'], 'times out' );
};

subtest 'an address that does not resolve' => sub {
	my $error = dies { Games::TF2::Server::SourceTV->new( address => 'no-such-host.invalid:27020', tables => process_6v6_demo() ) };
	isa_ok( $error, ['Games::TF2::Demo::Error::Network'], 'a network error' );
};

subtest 'simulation_tick' => sub {
	is( Games::TF2::Server->simulation_tick( 100, 1000, 3 ), 1000, 'the tick of a value near the server tick' );
	isa_ok( dies { Games::TF2::Server->simulation_tick( 'x', 1, 1 ) }, ['Games::TF2::Demo::Error::Argument'], 'a value that is no integer' );
};

subtest 'events copy their fields into objects' => sub {
	my $frame = Games::TF2::Server::Event::EntityFrame->new(
		tick     => 7,
		entities => [ { index => 3, present => 1, class_name => 'CTFPlayer', serial => 9, simulation_tick => undef, props => { m_iHealth => 200 } } ],
	);
	my ($entity) = $frame->entities;
	isa_ok( $entity, ['Games::TF2::Server::FrameEntity'], 'an entity of the frame' );
	is( [ $frame->tick, $entity->index, $entity->props->{m_iHealth} ], [ 7, 3, 200 ], 'its values' );
	my $menu = Games::TF2::Server::Event::Menu->new( tick => 0, text => "->1. Yes\n2. No", keys => 1, display_seconds => -1, items => [ { key => 1, text => 'Yes', selectable => 1 } ] );
	is( [ map { [ $_->key, $_->text, $_->selectable ] } $menu->items ], [ [ 1, 'Yes', 1 ] ], 'the items of a menu' );
};

done_testing;
