package Games::TF2::Demo::Item::GameEvent;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

use Games::TF2::Demo::Item;

class Games::TF2::Demo::Item::GameEvent :does(Games::TF2::Demo::Item) :strict(params) {
	field $name   :param :reader;
	field $id     :param :reader;
	field $values :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Item::GameEvent - A game event of a demo

=head1 SYNOPSIS

	class My::Handler :does(Games::TF2::Demo::Handler) {
		method on_game_event ($event) {
			return unless $event->name eq 'player_death';
			my $values = $event->values;
			say "user $values->{attacker} killed user $values->{userid} with $values->{weapon}";
		}
	}

=head1 DESCRIPTION

A game event: an event of the demo's game event list with a value per
key. L<Games::TF2::Demo> makes one for each C<on_game_event> callback of
the C API and hands it to the C<on_game_event> method of the handler. Its
values are copies that stay valid.

=head1 METHODS

Those of L<Games::TF2::Demo::Item> (C<demo_tick>, C<server_tick>), and:

=head2 name

The event's name, such as C<player_death>.

=head2 id

The event's id in the demo's game event list.

=head2 values

A hash reference of the event's keys and their values. A string key
is a character string, a float key a number, and the long, short,
byte and bool keys are integers (a bool 0 or 1). Each key's own value
is read by its index, so an event that declares a key name twice keeps
both: the first under the name, the later ones under C<name#2>,
C<name#3> and so on, as repeated property keys are (see
L<Games::TF2::Demo/PROPERTIES>).

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
