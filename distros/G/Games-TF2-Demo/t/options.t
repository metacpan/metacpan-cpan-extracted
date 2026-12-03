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

class Counter :does(Games::TF2::Demo::Handler) {
	field %calls;
	method calls () { return {%calls} }
	method on_entity      ($item) { ++$calls{entity} }
	method on_temp_entity ($item) { ++$calls{temp_entity} }
	method on_sound       ($item) { ++$calls{sound} }
	method on_game_event  ($item) { ++$calls{game_event} }
}

# What the first 2000 frames call with the options.
sub calls_with (%options) {
	my $demo    = Games::TF2::Demo->new( file => $path, %options );
	my $handler = Counter->new;
	my $frames  = 0;
	1 while $demo->step($handler) && ++$frames < 2000;
	return $handler->calls;
}

my $defaults = calls_with();
ok( $defaults->{$_}, "by default the demo has ${_}s" ) foreach qw(entity temp_entity sound game_event);

is( calls_with( entities      => 0 )->{entity},                                      undef,                   'entities => 0 decodes no entities' );
is( calls_with( temp_entities => 0 )->{temp_entity},                                 undef,                   'temp_entities => 0 decodes no temp entities' );
is( calls_with( sounds        => 0 )->{sound},                                       undef,                   'sounds => 0 decodes no sounds' );
is( calls_with( entities      => 0, temp_entities => 0, sounds => 0 )->{game_event}, $defaults->{game_event}, 'the options leave game events alone' );

done_testing;
