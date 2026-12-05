package Games::TF2::Demo::Item::EntityChange;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

use Games::TF2::Demo::Item;

class Games::TF2::Demo::Item::EntityChange :does(Games::TF2::Demo::Item) :strict(params) {
	field $index      :param :reader;
	field $serial     :param :reader;
	field $class_name :param :reader;
	field $change     :param :reader;
	field $props      :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Item::EntityChange - What one update did to an entity

=head1 SYNOPSIS

	class My::Handler :does(Games::TF2::Demo::Handler) {
		method on_entity ($change) {
			my $health = $change->props->{'DT_BasePlayer.m_iHealth'};
			say "entity ", $change->index, " has $health health" if defined $health;
		}
	}

=head1 DESCRIPTION

An entity change: what one update did to an entity. It carries only the
properties the update sent; L<Games::TF2::Demo/entity> reads the whole
entity between steps. L<Games::TF2::Demo> makes one for each C<on_entity> callback of
the C API and hands it to the C<on_entity> method of the handler. Its
values are copies that stay valid.

=head1 METHODS

Those of L<Games::TF2::Demo::Item> (C<demo_tick>, C<server_tick>), and:

=head2 index

The entity index.

=head2 serial

The entity's serial number.

=head2 class_name

The name of its server class, such as C<CTFPlayer>.

=head2 change

What happened: C<created>, C<entered> (the PVS), C<updated>, C<left>
(the PVS) or C<deleted>.

=head2 props

A hash reference of the properties the update sent, by
C<table.prop> key; empty for C<left> and C<deleted>. See
L<Games::TF2::Demo/PROPERTIES> for keys and values.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
