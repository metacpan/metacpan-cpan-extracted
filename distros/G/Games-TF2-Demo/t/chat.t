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

class Chats :does(Games::TF2::Demo::Handler) {
	field @lines;
	field $others :reader = 0;
	method lines () { return [@lines] }

	method on_user_message ($message) {
		my $chat = $message->chat;
		defined $chat ? push( @lines, [ $message->demo_tick, $chat ] ) : ++$others;
	}
}

my $handler = Chats->new;
Games::TF2::Demo->new( file => $path, entities => 0 )->run($handler);
my $lines = $handler->lines;
is( scalar @$lines,   49, 'the chat lines of the summary' );
is( $handler->others, 85, 'the other user messages have none' );
my ( $tick, $chat ) = $lines->[10]->@*;
isa_ok( $chat, ['Games::TF2::Demo::Chat'], 'a chat line' );
is( [ $tick, $chat->kind, $chat->client, $chat->from, $chat->text ], [ 16577, 'TF_Chat_All', 8, 'RED 4', '!' ], 'as the tool has it' );

done_testing;
