package Games::TF2::Demo::Item::UserMessage;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

use Games::TF2::Demo::Item;

class Games::TF2::Demo::Item::UserMessage :does(Games::TF2::Demo::Item) :strict(params) {
	field $type :param :reader;
	field $name :param :reader;
	field $data :param :reader;
	field $bits :param :reader;
	field $chat :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Item::UserMessage - A user message of a demo

=head1 SYNOPSIS

	class My::Handler :does(Games::TF2::Demo::Handler) {
		method on_user_message ($message) {
			say $message->name, ': ', $message->bits, ' bits';
		}
	}

=head1 DESCRIPTION

A user message: a message the game defines, sent by id. Its data is
not decoded, except for a chat line (L</chat>). L<Games::TF2::Demo> makes one for each C<on_user_message> callback of
the C API and hands it to the C<on_user_message> method of the handler. Its
values are copies that stay valid.

=head1 METHODS

Those of L<Games::TF2::Demo::Item> (C<demo_tick>, C<server_tick>), and:

=head2 type

The message's id.

=head2 name

The name of its id, such as C<SayText2>; C<""> when unknown.

=head2 data

The message's data as sent, a byte string.

=head2 bits

The exact length of C<data> in bits; its last byte is padded with
zero bits.

=head2 chat

The message's chat line as a L<Games::TF2::Demo::Chat>, undef when the
message is none: a chat line is a C<SayText2> other than a name change
(C<#TF_Name_Change>), or a C<TextMsg> to the chat.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
