package Games::TF2::Server::SourceTV;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server;

class Games::TF2::Server::SourceTV :isa(Games::TF2::Server) {

	ADJUST :params (%unknown) {
		$self->_connect( 0, {}, \%unknown );
	}
}

1;

__END__

=head1 NAME

Games::TF2::Server::SourceTV - Watch a Team Fortress 2 server through its SourceTV

=head1 SYNOPSIS

	use Games::TF2::Server::SourceTV;

	my $server = Games::TF2::Server::SourceTV->new(
		address  => '192.168.1.10:27020',
		tables   => 'server.dem',
		password => 'tv secret',
	);
	$server->subscribe( 'events', 'chat' );
	foreach my $event ( $server->poll(1000) ) {
		say ref $event;
	}

=head1 DESCRIPTION

A connection to a server's SourceTV port (C<tv_port>) as a spectator
(C<TFNET_SPECTATOR> of libtfnet). Everything is that of
L<Games::TF2::Server>: the constructor's arguments (C<password> is the
C<tv_password>), polling, subscriptions and the state.

A spectator has no entity of its own and no controls:
C<subscribe('self')> throws
L<Games::TF2::Demo::Error::State|Games::TF2::Demo::Error>, and a
spectator on a game port is refused with C<Argument>.

SourceTV sends the game with its C<tv_delay>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
