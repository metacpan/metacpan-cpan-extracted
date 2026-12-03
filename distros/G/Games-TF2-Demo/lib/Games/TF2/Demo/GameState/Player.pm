package Games::TF2::Demo::GameState::Player;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::GameState::Player :strict(params) {
	use Games::TF2::Demo::Names ();

	field $entity_index :param :reader;
	field $user_id      :param :reader;
	field $name         :param :reader;
	field $steam_id     :param :reader;
	field $team         :param :reader;
	field $player_class :param :reader;
	field $alive        :param :reader;
	field $in_pvs       :param :reader;
	field $health       :param :reader;
	field $max_health   :param :reader;
	field $origin       :param :reader;
	field $pitch        :param :reader;
	field $yaw          :param :reader;
	field $ubercharge   :param :reader;
	field $cloak        :param :reader;
	field $conditions   :param :reader;
	field $ping         :param :reader;
	field $score        :param :reader;
	field $deaths       :param :reader;
	field $damage       :param :reader;

	method team_name ()         { return Games::TF2::Demo::Names::team_name($team) }
	method player_class_name () { return Games::TF2::Demo::Names::player_class_name($player_class) }
}

1;

__END__

=head1 NAME

Games::TF2::Demo::GameState::Player - A player of a game state

=head1 SYNOPSIS

	foreach my $player ( grep { $_->team >= 2 } $demo->game_state->players ) {
		say $player->name, ' ', $player->player_class_name, ' ', $player->health, ' at ', $player->origin;
	}

=head1 DESCRIPTION

A player of a L<Games::TF2::Demo::GameState> (C<tfdemo_player_state> of
the C API).

=head1 METHODS

=head2 entity_index

The entity index.

=head2 user_id

The user id.

=head2 name

The name.

=head2 steam_id

The SteamID.

=head2 team

The team, a number.

=head2 player_class

The class, a number (1 scout to 9 engineer, 0 unknown).

=head2 alive

1 while alive.

=head2 in_pvs

1 when in the PVS.

=head2 health

The health.

=head2 max_health

The maximum health.

=head2 origin

Where the player is, a L<Games::TF2::Demo::Vector>.

=head2 pitch

The pitch of the eye angles.

=head2 yaw

The yaw of the eye angles.

=head2 ubercharge

The medigun's charge.

=head2 cloak

The cloak meter.

=head2 conditions

An array reference of the five 32-bit words of the player's condition bits.

=head2 ping

The ping.

=head2 score

The score.

=head2 deaths

The deaths.

=head2 damage

The damage.

=head2 team_name

The name of C<team>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/team_name>.

=head2 player_class_name

The name of C<player_class>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/player_class_name>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
