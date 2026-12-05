package Games::TF2::Server::Rcon::Status;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Server::Rcon::Status :strict(params) {
	use Games::TF2::Demo::Error;
	use Games::TF2::Server::Rcon::Status::Player;

	field $hostname    :param :reader;
	field $version     :param :reader;
	field $map         :param :reader;
	field $max_players :param :reader;
	field $players     :param;

	method players () {
		return $players->@*;
	}

	# The status of the output of the console command status.
	method parse :common ($text) {
		my ($hostname)    = $text =~ /^hostname\s*:\s*(.*?)\s*$/m;
		my ($version)     = $text =~ /^version\s*:\s*(.*?)\s*$/m;
		my ($map)         = $text =~ /^map\s*:\s*(\S+)/m;
		my ($max_players) = $text =~ /^players\s*:.*\(([0-9]+) max\)/m;
		my %found         = ( hostname => $hostname, version => $version, map => $map, players => $max_players );
		my @missing       = grep { !defined $found{$_} } sort keys %found;
		die Games::TF2::Demo::Error::Malformed->new( message => 'status output without the line ' . join( ', ', @missing ) . ": $text" ) if @missing;
		return $class->new(
			hostname    => $hostname,
			version     => $version,
			map         => $map,
			max_players => $max_players,
			players     => [ map { Games::TF2::Server::Rcon::Status::Player->parse($_) // () } split /\n/, $text ],
		);
	}
}

1;

__END__

=head1 NAME

Games::TF2::Server::Rcon::Status - The output of the console command status

=head1 SYNOPSIS

	my $status = $rcon->status;
	say $status->hostname, ' on ', $status->map;
	foreach my $player ( grep { !$_->bot } $status->players ) {
		say $player->user_id, ' ', $player->name, ' ', $player->steam_id;
	}

=head1 DESCRIPTION

The server and its players as C<status> prints them, from
L<Games::TF2::Server::Rcon/status>.

=head1 CONSTRUCTOR

=head2 parse

	my $status = Games::TF2::Server::Rcon::Status->parse($output);

Throws a Malformed error when the output lacks the hostname, version, map
or players line.

=head1 METHODS

=head2 hostname

The server's name.

=head2 version

The version line as printed, e.g. C<9862137/24 9862137 secure>.

=head2 map

The map's name, e.g. C<cp_badlands>.

=head2 max_players

The number of player slots.

=head2 players

The rows of the player table, bots and SourceTV included, as
L<Games::TF2::Server::Rcon::Status::Player>s.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
