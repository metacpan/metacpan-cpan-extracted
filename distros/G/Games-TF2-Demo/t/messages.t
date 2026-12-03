use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use TestDemos qw(process_6v6_demo);

my $path = process_6v6_demo();

use Object::Pad 0.800;

class Messages :does(Games::TF2::Demo::Handler) {
	field %count;
	method count ()              { return {%count} }
	method on_message ($message) { ++$count{ $message->name } }
}

# Has no on_message; anything else a callback calls reaches AUTOLOAD.
class Others :does(Games::TF2::Demo::Handler) {
	field @calls;
	method calls ()        { return [@calls] }
	method on_tick ($tick) { }

	our $AUTOLOAD;

	method AUTOLOAD (@) {
		push @calls, $AUTOLOAD =~ s/.*:://r unless $AUTOLOAD =~ /::DESTROY\z/;
		return;
	}
}

my $handler = Messages->new;
Games::TF2::Demo->new( file => $path, entities => 0 )->run($handler);

# The messages of the tfdemo tool's info command.
is(
	$handler->count,
	{
		ClassInfo => 1,    CreateStringTable => 20, EntityMessage => 498, GameEvent => 19740, GameEventList => 1, NetTick => 121376, Nop          => 30353, PacketEntities    => 121375,
		Prefetch  => 6255, ServerInfo        => 1,  SetConVar     => 10,  SetView   => 1,     SignonState   => 3, Sounds  => 21337,  TempEntities => 25249, UpdateStringTable => 92, UserMessage => 134,
		VoiceInit => 1,
	},
	'every net message, by name'
);

my $demo = Games::TF2::Demo->new( file => $path, entities => 0 );
$demo->step( Messages->new ) foreach 1 .. 5;
my $others = Others->new;
$demo->step($others) foreach 1 .. 5;
is( $others->calls, [], 'on_message is unwired after the steps of a handler with it' );

done_testing;
