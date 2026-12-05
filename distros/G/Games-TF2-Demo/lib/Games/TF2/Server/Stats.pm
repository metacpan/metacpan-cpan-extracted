package Games::TF2::Server::Stats;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Server::Stats :strict(params) {
	field $packets_received       :param :reader;
	field $bytes_received         :param :reader;
	field $packets_sent           :param :reader;
	field $bytes_sent             :param :reader;
	field $packets_lost           :param :reader;
	field $packets_dropped        :param :reader;
	field $reliable_transfers     :param :reader;
	field $entity_frames          :param :reader;
	field $level_changes          :param :reader;
	field $connected_milliseconds :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Server::Stats - The statistics of a connection

=head1 SYNOPSIS

	my $stats = $server->stats;
	printf "%d packets in, %d lost\n", $stats->packets_received, $stats->packets_lost;

=head1 DESCRIPTION

The statistics of a connection (C<tfnet_stats>), from
L<Games::TF2::Server/stats> or a L<Games::TF2::Server::Event::Stats>.
It is a copy.

=head1 METHODS

=head2 packets_received

Packets received.

=head2 bytes_received

Bytes received.

=head2 packets_sent

Packets sent.

=head2 bytes_sent

Bytes sent.

=head2 packets_lost

Packets that never arrived.

=head2 packets_dropped

Packets that arrived and were refused.

=head2 reliable_transfers

Reliable transfers completed.

=head2 entity_frames

Entity frames received.

=head2 level_changes

Level changes.

=head2 connected_milliseconds

Milliseconds since the connect.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
