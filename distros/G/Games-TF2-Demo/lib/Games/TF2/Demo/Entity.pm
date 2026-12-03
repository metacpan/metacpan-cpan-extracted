package Games::TF2::Demo::Entity;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::Entity :strict(params) {
	field $index      :param :reader;
	field $serial     :param :reader;
	field $class_name :param :reader;
	field $in_pvs     :param :reader;
	field $props      :param :reader;

	method prop ($key) {
		return $props->{$key};
	}
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Entity - An entity of a demo, as it was between two steps

=head1 SYNOPSIS

	my $player = $demo->entity(3);
	if ( $player && $player->class_name eq 'CTFPlayer' ) {
		say 'health ', $player->prop('DT_BasePlayer.m_iHealth');
	}

=head1 DESCRIPTION

A copy of an entity with all its properties, made by
L<Games::TF2::Demo/entity>. It stays as it was when it was read; read it
again after further steps for the values then.

=head1 METHODS

=head2 index

The entity index.

=head2 serial

The entity's serial number.

=head2 class_name

The name of its server class, such as C<CTFPlayer>.

=head2 in_pvs

1 when the entity is in the PVS of the recording client, 0 when it left
it.

=head2 props

A hash reference of every property the server sent, by C<table.prop> key.
See L<Games::TF2::Demo/PROPERTIES> for keys and values.

=head2 prop

	my $value = $entity->prop('DT_BaseEntity.m_vecOrigin');

The value of one property, undef when the entity has none of that key or
the server never sent it.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
