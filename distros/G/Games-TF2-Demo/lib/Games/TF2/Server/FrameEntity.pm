package Games::TF2::Server::FrameEntity;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Server::FrameEntity :strict(params) {
	field $index           :param :reader;
	field $present         :param :reader;
	field $class_name      :param :reader;
	field $serial          :param :reader;
	field $simulation_tick :param :reader;
	field $props           :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Server::FrameEntity - An entity of an entity frame

=head1 SYNOPSIS

	foreach my $entity ( $frame->entities ) {
		next unless $entity->present;
		say $entity->index, ' ', $entity->class_name, ' ', $entity->props->{m_iHealth} // '-';
	}

=head1 DESCRIPTION

An entity of a L<Games::TF2::Server::Event::EntityFrame>
(C<tfnet_frame_entity>), with the properties subscribed to that its
class has. It is a copy.

=head1 METHODS

=head2 index

The entity index.

=head2 present

1 when the entity is there; 0 for one subscribed by index that does
not exist or is out of the PVS, which has no class and no properties.

=head2 class_name

The server class, such as C<CTFPlayer>; empty when not present.

=head2 serial

The entity's serial number.

=head2 simulation_tick

The server tick of its C<m_flSimulationTime>, undef when it has none.

=head2 props

A hash reference of the subscribed properties the entity has, keyed by
the names they were subscribed with (C<m_iHealth> or
C<DT_BasePlayer.m_iHealth>), their values as in
L<Games::TF2::Demo/PROPERTIES>. libtfnet's C API does not hand out the
elements of an array property; they are read from the entity of the
connection's state, as it is after the poll, from the one property of
the class with that name. When the name fits several of its properties,
or the entity is gone, the value is undef.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
