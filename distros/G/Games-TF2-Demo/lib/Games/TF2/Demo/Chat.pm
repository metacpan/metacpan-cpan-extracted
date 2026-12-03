package Games::TF2::Demo::Chat;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::Chat :strict(params) {
	field $kind   :param :reader;
	field $client :param :reader;
	field $from   :param :reader;
	field $text   :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Chat - A chat line of a user message

=head1 SYNOPSIS

	method on_user_message ($message) {
		my $chat = $message->chat or return;
		say $chat->from, ': ', $chat->text if $chat->kind =~ /\ATF_Chat_/;
	}

=head1 DESCRIPTION

The chat line of a user message, from L<Games::TF2::Demo::Item::UserMessage/chat>
(C<tfdemo_user_message_chat> of the C API): a C<SayText2> other than a
name change, or a C<TextMsg> to the chat.

=head1 METHODS

=head2 kind

The C<TF_Chat_*> token of a player's line (such as C<TF_Chat_All>), C<plain> for text a plugin or the server sent, C<notice> for a C<TextMsg> to the chat.

=head2 client

The speaker's entity index, 0 for none.

=head2 from

The speaker's name, without color codes.

=head2 text

The text, without color codes.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
