package Games::TF2::Demo::ServerInfo;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Demo::ServerInfo :strict(params) {
	use Readonly;

	field $protocol      :param :reader;
	field $is_hltv       :param :reader;
	field $is_dedicated  :param :reader;
	field $max_classes   :param :reader;
	field $player_slot   :param :reader;
	field $max_clients   :param :reader;
	field $tick_interval :param :reader;
	field $game_dir      :param :reader;
	field $map_name      :param :reader;
	field $sky_name      :param :reader;
	field $host_name     :param :reader;
	field $is_replay     :param :reader;

	# The operating system letters of the server info.
	Readonly my %OS_NAMES => ( l => 'linux', w => 'windows', m => 'macos' );

	field $os :param;

	method os () { return $OS_NAMES{$os} // $os }
}

1;

__END__

=head1 NAME

Games::TF2::Demo::ServerInfo - The server info of a demo

=head1 SYNOPSIS

	my $info = $demo->server_info or die 'no server info yet';
	printf "%s on %s, %d clients, tick interval %s\n", $info->host_name, $info->map_name, $info->max_clients, $info->tick_interval;

=head1 DESCRIPTION

The last C<svc_ServerInfo> of the demo, read by
L<Games::TF2::Demo/server_info> (C<tfdemo_server_info> of the C API). It
is a copy.

=head1 METHODS

=head2 protocol

The network protocol.

=head2 is_hltv

1 when the demo was recorded by SourceTV.

=head2 is_dedicated

1 for a dedicated server.

=head2 max_classes

The number of server classes.

=head2 player_slot

The recording client's slot.

=head2 max_clients

The number of player slots.

=head2 tick_interval

Seconds per tick, a float.

=head2 game_dir

The game directory, C<tf>.

=head2 map_name

The map.

=head2 sky_name

The sky.

=head2 host_name

The server's host name.

=head2 is_replay

1 for a replay server.

=head2 os

The server's operating system: C<linux>, C<windows> or C<macos> for the
letters C<l>, C<w> and C<m> the demo has; another letter as it is.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
