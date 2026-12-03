package Games::TF2::Server::Event::Menu;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server::Event;
use Games::TF2::Server::MenuItem;

class Games::TF2::Server::Event::Menu :does(Games::TF2::Server::Event) :strict(params) {
	field $text            :param :reader;
	field $keys            :param :reader;
	field $display_seconds :param :reader;
	field $items           :param;

	ADJUST {
		$items = [ map { Games::TF2::Server::MenuItem->new( $_->%* ) } $items->@* ];
	}

	method items () { return $items->@* }
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event::Menu - A menu the server shows

=head1 SYNOPSIS

	$server->subscribe('menus');
	method on_menu ($menu) {
		say $_->key, '. ', $_->text foreach grep { $_->selectable } $menu->items;
	}

=head1 DESCRIPTION

A menu the server shows this client (C<TFNET_EVENT_MENU>), after
C<subscribe('menus')>, with its items as SourceMod's radio menus write
them. A player chooses one with the command C<menuselect N>
(L<Games::TF2::Server/send_command>).

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>), and:

=head2 text

The menu's text.

=head2 keys

The keys it accepts as bits: bit 0 for key 1 up to bit 9 for key 0.

=head2 display_seconds

How long it is shown, -1 until chosen or replaced.

=head2 items

Its items, a list of L<Games::TF2::Server::MenuItem>: the lines of its
text that start with a key.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
