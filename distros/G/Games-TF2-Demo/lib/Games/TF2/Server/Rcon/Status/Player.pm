package Games::TF2::Server::Rcon::Status::Player;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Server::Rcon::Status::Player :strict(params) {
	use Math::BigInt;
	use Readonly;

	# The SteamID64 of the account [U:1:0].
	Readonly my $STEAM_ID64_BASE => '76561197960265728';

	field $user_id           :param :reader;
	field $name              :param :reader;
	field $steam_id          :param :reader = undef;
	field $bot               :param :reader;
	field $connected_seconds :param :reader = undef;
	field $ping              :param :reader = undef;
	field $loss              :param :reader = undef;
	field $state             :param :reader;
	field $address           :param :reader = undef;

	# The player of one row of the console command status, undef for any
	# other line:
	#   #      3 "Name"   [U:1:12345]   01:05   50    0 active 10.0.0.2:27005
	#   #      2 "SourceTV"   BOT                       active
	method parse :common ($line) {
		return undef unless $line =~ m{
			\A\#\s+([0-9]+)\s+"(.*)"\s+(\S+)\s+
			(?:([0-9]+(?::[0-9]{2}){1,2})\s+([0-9]+)\s+([0-9]+)\s+)?
			([a-z]+)(?:\s+(\S+))?\s*\z
		}x;
		my ( $user_id, $name, $unique_id, $connected, $ping, $loss, $state, $address ) = ( $1, $2, $3, $4, $5, $6, $7, $8 );
		return $class->new(
			user_id           => $user_id,
			name              => $name,
			steam_id          => _steam_id64($unique_id),
			bot               => $unique_id eq 'BOT' ? 1 : 0,
			connected_seconds => _seconds($connected),
			ping              => $ping,
			loss              => $loss,
			state             => $state,
			address           => $address,
		);
	}

	# The SteamID64 of a SteamID3 of an individual account, undef for BOT,
	# STEAM_ID_PENDING and the like.
	sub _steam_id64 ($unique_id) {
		return undef unless $unique_id =~ /\A\[U:1:([0-9]+)\]\z/;
		return Math::BigInt->new($STEAM_ID64_BASE)->badd($1)->bstr;
	}

	# The seconds of "MM:SS" or "H:MM:SS".
	sub _seconds ($connected) {
		return undef unless defined $connected;
		my $seconds = 0;
		$seconds = $seconds * 60 + $_ foreach split /:/, $connected;
		return $seconds;
	}
}

1;

__END__

=head1 NAME

Games::TF2::Server::Rcon::Status::Player - A player in the output of status

=head1 SYNOPSIS

	my ($scout) = grep { $_->name eq 'Scout' } $rcon->status->players;
	$rcon->run( 'kickid ' . $scout->user_id );

=head1 DESCRIPTION

One row of the player table of C<status>, from
L<Games::TF2::Server::Rcon::Status/players>. Bots and SourceTV have no
Steam ID, connection time, ping, loss or address.

=head1 CONSTRUCTOR

=head2 parse

	my $player = Games::TF2::Server::Rcon::Status::Player->parse($line);

The player of a row, undef for any other line.

=head1 METHODS

=head2 user_id

The user id that commands such as C<kickid> take.

=head2 name

The player's name.

=head2 steam_id

The SteamID64 as a string, e.g. C<76561197960278073>; undef for bots and
for IDs that are not yet known (C<STEAM_ID_PENDING>).

=head2 bot

True for bots and SourceTV.

=head2 connected_seconds

The seconds since the player connected.

=head2 ping

Milliseconds.

=head2 loss

Percent.

=head2 state

C<active>, C<spawning>, C<connecting> or C<challenging>.

=head2 address

C<ip:port>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
