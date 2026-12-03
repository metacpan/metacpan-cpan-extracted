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

class Keeper :does(Games::TF2::Demo::Handler) {
	field %first;
	field %seen;
	method first () { return {%first} }
	method seen ()  { return {%seen} }

	# The first item of each kind, and a plain copy of its values.
	method keep ( $kind, $item, $values ) {
		return if $first{$kind};
		$first{$kind} = $item;
		$seen{$kind}  = $values;
	}

	method on_game_event ($event) { $self->keep( game_event => $event, { name => $event->name, values => { $event->values->%* } } ) }
	method on_sound      ($sound) { $self->keep( sound      => $sound, { name => $sound->name, origin => [ $sound->origin->to_array ] } ) }

	method on_entity ($change) {
		return unless $change->class_name eq 'CTFPlayer' && $change->change eq 'created';
		my %props = map { $_ => ref $change->props->{$_} ? "" . $change->props->{$_} : $change->props->{$_} } keys $change->props->%*;
		$self->keep( entity => $change, { index => $change->index, props => \%props } );
	}
}

my $handler = Keeper->new;
{
	my $demo   = Games::TF2::Demo->new( file => $path );
	my $frames = 0;
	1 while $demo->step($handler) && ++$frames < 3000;
}

my ( $first, $seen ) = ( $handler->first, $handler->seen );
is( [ sort keys %$first ], [qw(entity game_event sound)], 'items of each kind kept' );

is( { name => $first->{game_event}->name, values => $first->{game_event}->values },          $seen->{game_event}, 'a game event keeps its values after the demo is gone' );
is( { name => $first->{sound}->name,      origin => [ $first->{sound}->origin->to_array ] }, $seen->{sound},      'a sound keeps its values' );
is(
	{
		index => $first->{entity}->index,
		props => { map { $_ => ref $first->{entity}->props->{$_} ? "" . $first->{entity}->props->{$_} : $first->{entity}->props->{$_} } keys $first->{entity}->props->%* }
	},
	$seen->{entity},
	'an entity change keeps its props'
);

done_testing;
