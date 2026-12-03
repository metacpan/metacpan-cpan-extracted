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

# Implements on_tick only; any other method a callback might call would
# reach AUTOLOAD.
class OnlyTicks :does(Games::TF2::Demo::Handler) {
	field $ticks :reader = 0;
	field @others;
	method others ()       { return [@others] }
	method on_tick ($tick) { ++$ticks }

	our $AUTOLOAD;

	method AUTOLOAD (@) {
		push @others, $AUTOLOAD =~ s/.*:://r unless $AUTOLOAD =~ /::DESTROY\z/;
		return;
	}
}

# How often each item class is made.
my %made;
my @mocks = map {
	my $class = $_;
	mock "Games::TF2::Demo::Item::$class" => ( around => [ new => sub ( $new, @arguments ) { ++$made{$class}; return $new->(@arguments) } ] );
} qw(Tick GameEvent UserMessage EntityChange TempEntity StringTableChange ConsoleCommand Sound Message);

my $demo    = Games::TF2::Demo->new( file => $path );
my $handler = OnlyTicks->new;
my $frames  = 0;
1 while $demo->step($handler) && ++$frames < 3000;

ok( $handler->ticks, 'on_tick is called' );
is( $handler->others, [],                          'no method the handler lacks is called, not even through AUTOLOAD' );
is( \%made,           { Tick => $handler->ticks }, 'only the items of implemented methods are made' );

done_testing;
