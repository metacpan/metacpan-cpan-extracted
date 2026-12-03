package Games::TF2::Server::Event::CvarQuery;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server::Event;

class Games::TF2::Server::Event::CvarQuery :does(Games::TF2::Server::Event) :strict(params) {
	field $name   :param :reader;
	field $cookie :param :reader;
	field $status :param :reader;
	field $value  :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event::CvarQuery - A cvar query of the server and its answer

=head1 SYNOPSIS

	$server->subscribe('cvar_queries');
	method on_cvar_query ($query) {
		say $query->name, ': ', $query->status, ' ', $query->value;
	}

=head1 DESCRIPTION

A query of a cvar the server made and how the connection answered it
(C<TFNET_EVENT_CVAR_QUERY>), after C<subscribe('cvar_queries')>. See
L<Games::TF2::Server/CVAR ANSWERS>.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>), and:

=head2 name

The cvar's name.

=head2 cookie

The query's cookie, sent back with the answer.

=head2 status

How it was answered: C<value>, C<not_found>, C<not_valid>,
C<protected> or C<unanswered>.

=head2 value

The value answered, empty unless the status is C<value>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
