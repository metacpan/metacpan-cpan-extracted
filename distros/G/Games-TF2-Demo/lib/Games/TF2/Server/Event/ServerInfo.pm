package Games::TF2::Server::Event::ServerInfo;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server::Event;
use Games::TF2::Demo::ServerInfo;

class Games::TF2::Server::Event::ServerInfo :does(Games::TF2::Server::Event) :strict(params) {
	field $server_info :param :reader;

	ADJUST {
		$server_info = Games::TF2::Demo::ServerInfo->new( $server_info->%* ) if defined $server_info;
	}
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event::ServerInfo - A signon of a connection started

=head1 SYNOPSIS

	method on_server_info ($event) {
		say 'map ', $event->server_info->map_name;
	}

=head1 DESCRIPTION

A signon started (C<TFNET_EVENT_SERVER_INFO>): at the connect and again
after every level change. It carries the server info of the signon.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>), and:

=head2 server_info

The server info of the signon, a L<Games::TF2::Demo::ServerInfo>; undef
when the server sent none.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
