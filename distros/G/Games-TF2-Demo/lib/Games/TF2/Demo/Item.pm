package Games::TF2::Demo::Item;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

role Games::TF2::Demo::Item {
	field $demo_tick   :param :reader;
	field $server_tick :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Item - What every item a handler gets has

=head1 SYNOPSIS

	method on_game_event ($event) {
		say $event->demo_tick, ' (server tick ', $event->server_tick, '): ', $event->name;
	}

=head1 DESCRIPTION

The role of the items L<Games::TF2::Demo> hands to the methods of a
L<Games::TF2::Demo::Handler>: L<Games::TF2::Demo::Item::Tick>,
L<Games::TF2::Demo::Item::GameEvent>, L<Games::TF2::Demo::Item::UserMessage>,
L<Games::TF2::Demo::Item::EntityChange>, L<Games::TF2::Demo::Item::TempEntity>,
L<Games::TF2::Demo::Item::StringTableChange>,
L<Games::TF2::Demo::Item::ConsoleCommand>, L<Games::TF2::Demo::Item::Sound>
and L<Games::TF2::Demo::Item::Message>; L<Games::TF2::Demo/items> gives
the same items.

An item is a copy: its values stay valid after the callback, after
further steps and after the demo is gone.

=head1 METHODS

=head2 demo_tick

The demo tick of the frame the item came in: the tick of the frame,
counted from 0 at the sync tick.

=head2 server_tick

The server tick: the server's own tick count, from the last C<NET_Tick>
before the item.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
