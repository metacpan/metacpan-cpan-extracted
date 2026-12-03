package Games::TF2::Demo::Summary::User;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::Summary::User :strict(params) {
	use Games::TF2::Demo::Names ();

	field $user_id         :param :reader;
	field $entity_index    :param :reader;
	field $name            :param :reader;
	field $steam_id        :param :reader;
	field $is_bot          :param :reader;
	field $team            :param :reader;
	field $classes         :param :reader;
	field $scores          :param :reader;
	field $match_scores    :param :reader;
	field $round_scores    :param :reader;
	field $scoreboard_sent :param :reader;

	method team_name () { return Games::TF2::Demo::Names::team_name($team) }
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Summary::User - A user of the match summary

=head1 SYNOPSIS

	foreach my $user ( grep { !$_->is_bot } $demo->summary->users ) {
		printf "%-8s %-4s %3d kills %6d damage\n", $user->name, $user->team_name, $user->scores->{kills}, $user->scores->{damage};
	}

=head1 DESCRIPTION

A user of the match summary (C<tfdemo_summary_user_info> and
C<tfdemo_summary_user_spawns> of the C API). The scores need the
C<entities> option; with it off they stay zero.

=head1 METHODS

=head2 user_id

The user id.

=head2 entity_index

The entity index.

=head2 name

The name.

=head2 steam_id

The SteamID, or C<BOT>.

=head2 is_bot

1 for a bot.

=head2 team

The team, a number.

=head2 classes

A hash reference of how often the user spawned as each class, by class name (as L<Games::TF2::Demo::Names/player_class_name> gives it), only the classes spawned as, like the C<classes> of C<tfdemo summary>.

=head2 scores

A hash reference of the player resource values (C<tfdemo_player_scores>): C<points>, C<kills>, C<deaths>, C<damage>, C<damage_assist>, C<healing>, C<healing_assist>, C<bonus_points>, C<damage_blocked> and C<support>.

=head2 match_scores

A hash reference of the last scoreboard values of the match (C<tfdemo_score_data>): C<captures>, C<defenses>, C<kills>, C<deaths>, C<suicides>, C<dominations>, C<revenges>, C<buildings_built>, C<buildings_destroyed>, C<headshots>, C<backstabs>, C<healing>, C<ubercharges>, C<teleports>, C<damage>, C<crits>, C<resupplies>, C<assists>, C<bonus_points> and C<points>.

=head2 round_scores

The same for the round.

=head2 scoreboard_sent

1 when any scoreboard values arrived; a demo has them only for the players it got the local data of.

=head2 team_name

The name of C<team>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/team_name>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
