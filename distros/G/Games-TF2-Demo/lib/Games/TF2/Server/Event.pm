package Games::TF2::Server::Event;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

role Games::TF2::Server::Event {
	field $tick :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event - What every event of a connection has

=head1 SYNOPSIS

	method on_game_event ($event) {
		say $event->tick, ': ', $event->name;
	}

=head1 DESCRIPTION

The role of the events L<Games::TF2::Server/poll> returns and
L<Games::TF2::Server/run> hands to the methods of a
L<Games::TF2::Server::Handler>, one class per event type of libtfnet's C
API (C<tfnet_event_type>). An event is a copy: it stays valid after the
next poll and after the connection is gone.

=head1 METHODS

=head2 tick

The server tick of the event, 0 for the events that have none
(C<tfnet_event_tick>).

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
