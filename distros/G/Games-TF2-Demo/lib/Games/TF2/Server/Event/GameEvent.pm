package Games::TF2::Server::Event::GameEvent;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server::Event;

class Games::TF2::Server::Event::GameEvent :does(Games::TF2::Server::Event) :strict(params) {
	field $name   :param :reader;
	field $values :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event::GameEvent - A game event of a connection

=head1 SYNOPSIS

	$server->subscribe( event => 'player_death' );
	method on_game_event ($event) {
		my $values = $event->values;
		say "user $values->{attacker} killed user $values->{userid}";
	}

=head1 DESCRIPTION

A game event the server sent (C<TFNET_EVENT_GAME_EVENT>), of a name
subscribed to or of any name after C<subscribe('events')>.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>), and:

=head2 name

The event's name, such as C<player_death>.

=head2 values

A hash reference of the event's keys and their values: a string key is
a character string, a float key a number, the long, short, byte and
bool keys are integers (a bool 0 or 1). A key name that repeats keeps
each value, the later ones under C<name#2>, C<name#3> and so on, as
L<Games::TF2::Demo::Item::GameEvent/values> does.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
