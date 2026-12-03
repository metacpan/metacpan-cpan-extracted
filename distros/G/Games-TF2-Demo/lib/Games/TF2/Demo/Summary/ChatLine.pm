package Games::TF2::Demo::Summary::ChatLine;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::Summary::ChatLine :strict(params) {
	field $tick   :param :reader;
	field $kind   :param :reader;
	field $client :param :reader;
	field $from   :param :reader;
	field $text   :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Summary::ChatLine - A chat line of the match summary

=head1 SYNOPSIS

	say $_->tick, ' ', $_->from, ': ', $_->text foreach grep { $_->kind =~ /\ATF_Chat_/ } $demo->summary->chat;

=head1 DESCRIPTION

A chat line of the match summary (C<tfdemo_summary_chat> of the C API):
the fields of a L<Games::TF2::Demo::Chat> and its demo tick.

=head1 METHODS

=head2 tick

The demo tick.

=head2 kind

The C<TF_Chat_*> token, C<plain> or C<notice>, as in L<Games::TF2::Demo::Chat/kind>.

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
