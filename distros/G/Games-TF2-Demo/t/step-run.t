use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use Object::Pad 0.800;
use TestDemos qw(process_6v6_demo);

my $path = process_6v6_demo();

class Ticks :does(Games::TF2::Demo::Handler) {
	field $count :reader = 0;
	field $last :reader;
	method on_tick ($tick) { ++$count; $last = $tick->demo_tick }
}

subtest 'step handles one frame and is true while frames follow' => sub {
	my $demo    = Games::TF2::Demo->new( file => $path, entities => 0 );
	my $handler = Ticks->new;
	my $more    = 0;
	++$more while $demo->step($handler);
	is( $more,                 121381, 'true for every frame but the last' );
	is( $demo->step($handler), 0,      'false once the demo has ended' );
	is( $handler->count,       121376, 'every tick seen' );
	is( $handler->last,        121403, 'up to the last tick' );
};

subtest 'run handles every frame up to the end' => sub {
	my $demo    = Games::TF2::Demo->new( file => $path, entities => 0 );
	my $handler = Ticks->new;
	ref_is( $demo->run($handler), $demo, 'returns the demo' );
	is( $handler->count,       121376, 'every tick seen' );
	is( $demo->step($handler), 0,      'nothing follows' );
};

subtest 'the handler must do Games::TF2::Demo::Handler' => sub {
	my $demo = Games::TF2::Demo->new( file => $path, entities => 0 );
	isa_ok( dies { $demo->step( bless {}, 'Not::A::Handler' ) }, ['Games::TF2::Demo::Error::Argument'], 'step' );
	isa_ok( dies { $demo->run(undef) },                          ['Games::TF2::Demo::Error::Argument'], 'run' );
};

done_testing;
