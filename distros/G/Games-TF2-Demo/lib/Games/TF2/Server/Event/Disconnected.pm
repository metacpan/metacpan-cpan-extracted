package Games::TF2::Server::Event::Disconnected;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

use Games::TF2::Server::Event;

class Games::TF2::Server::Event::Disconnected :does(Games::TF2::Server::Event) :strict(params) {
	field $cause  :param :reader;
	field $reason :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event::Disconnected - A connection ended

=head1 SYNOPSIS

	method on_disconnected ($event) {
		say 'disconnected (', $event->cause, '): ', $event->reason;
	}

=head1 DESCRIPTION

The connection ended for good (C<TFNET_EVENT_DISCONNECTED>).
L<Games::TF2::Server/run> returns after it; another poll throws
L<Games::TF2::Demo::Error::State|Games::TF2::Demo::Error>.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>), and:

=head2 cause

Why: C<server> (the server disconnected the client, with its reason),
C<timeout> (the server went silent), C<error> (the server sent what
cannot be read) or C<local> (L<Games::TF2::Server/disconnect>).

=head2 reason

The reason, a character string; may be empty.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
