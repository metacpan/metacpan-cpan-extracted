package Games::TF2::Server::Event::Stats;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server::Event;
use Games::TF2::Server::Stats;

class Games::TF2::Server::Event::Stats :does(Games::TF2::Server::Event) :strict(params) {
	field $stats :param :reader;

	ADJUST {
		$stats = Games::TF2::Server::Stats->new( $stats->%* );
	}
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event::Stats - Statistics of a connection

=head1 SYNOPSIS

	$server->subscribe( stats => 5000 );
	method on_stats ($event) {
		say $event->stats->packets_lost, ' packets lost';
	}

=head1 DESCRIPTION

The statistics of the connection (C<TFNET_EVENT_STATS>), every
interval given to C<< subscribe( stats => $milliseconds ) >>.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>), and:

=head2 stats

The statistics, a L<Games::TF2::Server::Stats>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
