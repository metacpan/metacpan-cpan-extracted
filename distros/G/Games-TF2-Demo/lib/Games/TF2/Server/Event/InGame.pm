package Games::TF2::Server::Event::InGame;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server::Event;

class Games::TF2::Server::Event::InGame :does(Games::TF2::Server::Event) :strict(params) { }

1;

__END__

=head1 NAME

Games::TF2::Server::Event::InGame - The signon of a connection is complete

=head1 SYNOPSIS

	method on_in_game ($event) {
		say 'in game at tick ', $event->tick;
	}

=head1 DESCRIPTION

The signon is complete (C<TFNET_EVENT_IN_GAME>): entity frames follow.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>).

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
