use v5.26;
use warnings;
use feature 'signatures';

use Test2::V0;

# Test2::V0 turns every warning on again.
no warnings 'experimental::signatures';

use lib 't/lib';
use Games::TF2::Demo;
use TestDemos qw(process_6v6_demo);

my $path = process_6v6_demo();

my $quiet = TestDemos::Quiet->new;

subtest 'items of the kinds asked for, in order' => sub {
	my $items = Games::TF2::Demo->new( file => $path, entities => 0 )->items( kinds => [qw(GameEvent UserMessage)] );
	my ( %kinds, $last_tick, $in_order );
	$in_order = 1;
	while ( defined( my $item = $items->next ) ) {
		++$kinds{ ref $item };
		$in_order &&= !defined $last_tick || $item->demo_tick >= $last_tick;
		$last_tick = $item->demo_tick;
	}
	is( \%kinds, { 'Games::TF2::Demo::Item::GameEvent' => 19740, 'Games::TF2::Demo::Item::UserMessage' => 134 }, 'only those kinds, all of them' );
	ok( $in_order, 'in the order of the demo' );
	is( $items->next, undef, 'undef after the end' );
};

subtest 'each_item and every kind by default' => sub {
	my %kinds;
	my $demo = Games::TF2::Demo->new( file => $path, entities => 0 );
	ref_is( $demo->each_item( sub ($item) { ++$kinds{ ref($item) =~ s/.*:://r } } ), $demo, 'returns the demo' );
	is( [ sort keys %kinds ], [qw(GameEvent Message Sound StringTableChange TempEntity Tick UserMessage)], 'every kind the demo has without entities' );
};

subtest 'the position is shared with step' => sub {
	my $demo  = Games::TF2::Demo->new( file => $path, entities => 0 );
	my $items = $demo->items( kinds => ['Tick'] );
	$items->next foreach 1 .. 10;
	my $tick = $items->next->demo_tick;
	undef $items;
	my $next = $demo->items( kinds => ['Tick'] )->next;
	ok( $next->demo_tick > $tick, 'a new iterator goes on where the last stopped' );
};

subtest 'one active iterator' => sub {
	my $demo  = Games::TF2::Demo->new( file => $path, entities => 0 );
	my $items = $demo->items( kinds => ['Tick'] );
	$items->next;
	isa_ok( dies { $demo->step($quiet) },       ['Games::TF2::Demo::Error::State'], 'no step while it is active' );
	isa_ok( dies { $demo->run($quiet) },        ['Games::TF2::Demo::Error::State'], 'no run' );
	isa_ok( dies { $demo->items },              ['Games::TF2::Demo::Error::State'], 'no second iterator' );
	isa_ok( dies { $demo->game_state_at(100) }, ['Games::TF2::Demo::Error::State'], 'no game_state_at' );
	ok( lives { $demo->entity(1) }, 'reading goes' );
	undef $items;
	ok( lives { $demo->step($quiet) }, 'step once it is gone' );

	my $exhausted = $demo->items( kinds => ['ConsoleCommand'] );
	is( $exhausted->next, undef, 'a demo without console commands' );
	ok( $exhausted->exhausted,  'exhausts' );
	ok( lives { $demo->items }, 'an exhausted iterator is not active' );
};

subtest 'wrong kinds' => sub {
	my $demo = Games::TF2::Demo->new( file => $path, entities => 0 );
	isa_ok( dies { $demo->items( kinds  => ['Nothing'] ) }, ['Games::TF2::Demo::Error::Argument'], 'an unknown kind' );
	isa_ok( dies { $demo->items( kinds  => [] ) },          ['Games::TF2::Demo::Error::Argument'], 'no kind' );
	isa_ok( dies { $demo->items( colour => 1 ) },           ['Games::TF2::Demo::Error::Argument'], 'an unknown option' );
};

done_testing;
