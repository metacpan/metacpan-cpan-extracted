package Games::TF2::Server::MenuItem;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Server::MenuItem :strict(params) {
	field $key        :param :reader;
	field $text       :param :reader;
	field $selectable :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Server::MenuItem - An item of a menu

=head1 SYNOPSIS

	my ($first) = grep { $_->selectable } $menu->items;
	$server->send_command( 'menuselect ' . $first->key ) if $first;

=head1 DESCRIPTION

An item of a L<Games::TF2::Server::Event::Menu> (C<tfnet_menu_item>):
a line of the menu's text that starts with a key, as SourceMod's radio
menus write them (C<< ->1. text >> to choose, C<1. text> not). It is a
copy.

=head1 METHODS

=head2 key

The key, 1 to 9, 0 for the tenth.

=head2 text

The text after the key's C<N. >.

=head2 selectable

1 when the key is one of the menu's keys.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
