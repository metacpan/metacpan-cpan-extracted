package Games::TF2::Demo::Item::Message;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Demo::Item;

class Games::TF2::Demo::Item::Message :does(Games::TF2::Demo::Item) :strict(params) {
	field $type       :param :reader;
	field $name       :param :reader;
	field $bit_offset :param :reader;
	field $bit_length :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Item::Message - A net message of a demo

=head1 SYNOPSIS

	class My::Handler :does(Games::TF2::Demo::Handler) {
		method on_message ($message) {
			say $message->name, ' of ', $message->bit_length, ' bits';
		}
	}

=head1 DESCRIPTION

A net message of a C<Signon> or C<Packet> frame, before the parser
applies it. L<Games::TF2::Demo> makes one for each net message when the
handler has an C<on_message> method (the C API's
C<tfdemo_set_on_message>) and hands it to that method. Its values are
copies that stay valid.

=head1 METHODS

Those of L<Games::TF2::Demo::Item> (C<demo_tick>, C<server_tick>), and:

=head2 type

The net message type, the C<net_*> or C<svc_*> number.

=head2 name

The type's name, such as C<PacketEntities>; undef for a number that is none.

=head2 bit_offset

Where the message starts in its frame's message data, in bits, its type field included.

=head2 bit_length

Its length in bits, its type field included.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
