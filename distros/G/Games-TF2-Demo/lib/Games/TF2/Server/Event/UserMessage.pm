package Games::TF2::Server::Event::UserMessage;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

use Games::TF2::Server::Event;

class Games::TF2::Server::Event::UserMessage :does(Games::TF2::Server::Event) :strict(params) {
	field $type :param :reader;
	field $name :param :reader;
	field $data :param :reader;
	field $bits :param :reader;
	field $chat :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event::UserMessage - A user message of a connection

=head1 SYNOPSIS

	$server->subscribe('user_messages');
	method on_user_message ($message) {
		say $message->name, ' (', $message->bits, ' bits)';
	}

=head1 DESCRIPTION

A user message the server sent (C<TFNET_EVENT_USER_MESSAGE>), after
C<subscribe('user_messages')>.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>), and:

=head2 type

The user message's type number.

=head2 name

Its name, such as C<SayText2>; undef for a type the demo protocol does
not name.

=head2 data

Its payload as a byte string; the last byte may be partly used.

=head2 bits

The number of bits of the payload.

=head2 chat

Its chat line as a L<Games::TF2::Demo::Chat>, undef when it is none.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
