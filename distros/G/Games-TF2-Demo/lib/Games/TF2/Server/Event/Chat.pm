package Games::TF2::Server::Event::Chat;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server::Event;

class Games::TF2::Server::Event::Chat :does(Games::TF2::Server::Event) :strict(params) {
	field $kind   :param :reader;
	field $client :param :reader;
	field $from   :param :reader;
	field $text   :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event::Chat - A chat line of a connection

=head1 SYNOPSIS

	$server->subscribe('chat');
	method on_chat ($chat) {
		say $chat->from, ': ', $chat->text;
	}

=head1 DESCRIPTION

A chat line the server sent (C<TFNET_EVENT_CHAT>), after
C<subscribe('chat')>: the same lines L<Games::TF2::Demo::Chat> reads
from user messages.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>), and:

=head2 kind

The C<TF_Chat_*> token of the line, C<plain> or C<notice>.

=head2 client

The speaker's entity index, 0 for none.

=head2 from

The speaker's name without color codes.

=head2 text

The text, without color codes.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
