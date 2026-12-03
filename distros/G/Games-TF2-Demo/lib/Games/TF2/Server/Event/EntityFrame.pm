package Games::TF2::Server::Event::EntityFrame;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server::Event;
use Games::TF2::Server::FrameEntity;

class Games::TF2::Server::Event::EntityFrame :does(Games::TF2::Server::Event) :strict(params) {
	field $entities :param;

	ADJUST {
		$entities = [ map { Games::TF2::Server::FrameEntity->new( $_->%* ) } $entities->@* ];
	}

	method entities () { return $entities->@* }
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event::EntityFrame - The subscribed entities of a frame

=head1 SYNOPSIS

	$server->subscribe( entity_class => 'CTFPlayer', prop => 'm_iHealth' );
	method on_entity_frame ($frame) {
		say $_->index, ' ', $_->props->{m_iHealth} foreach grep { $_->present } $frame->entities;
	}

=head1 DESCRIPTION

A frame of the server with the entities subscribed to
(C<TFNET_EVENT_ENTITY_FRAME>, see L<Games::TF2::Server/subscribe>): one
event per frame once anything is subscribed.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>), and:

=head2 entities

The entities of the frame, a list of L<Games::TF2::Server::FrameEntity>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
