package Games::TF2::Demo::GameState::Building;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::GameState::Building :strict(params) {
	use Games::TF2::Demo::Names ();

	field $entity_index       :param :reader;
	field $kind               :param :reader;
	field $team               :param :reader;
	field $builder            :param :reader;
	field $level              :param :reader;
	field $health             :param :reader;
	field $max_health         :param :reader;
	field $origin             :param :reader;
	field $yaw                :param :reader;
	field $under_construction :param :reader;
	field $construction       :param :reader;
	field $sapped             :param :reader;
	field $mini               :param :reader;

	method kind_name () { return Games::TF2::Demo::Names::building_kind_name($kind) }
	method team_name () { return Games::TF2::Demo::Names::team_name($team) }
}

1;

__END__

=head1 NAME

Games::TF2::Demo::GameState::Building - A building of a game state

=head1 SYNOPSIS

	say $_->kind_name, ' level ', $_->level, ' of entity ', $_->builder foreach $demo->game_state->buildings;

=head1 DESCRIPTION

A building of a L<Games::TF2::Demo::GameState> (C<tfdemo_building_state>
of the C API).

=head1 METHODS

=head2 entity_index

The entity index.

=head2 kind

The kind, a number.

=head2 team

The team, a number.

=head2 builder

The builder's entity index.

=head2 level

The level.

=head2 health

The health.

=head2 max_health

The maximum health.

=head2 origin

Where it stands, a L<Games::TF2::Demo::Vector>.

=head2 yaw

Its yaw.

=head2 under_construction

1 while it is built.

=head2 construction

How far it is built, 0 to 1.

=head2 sapped

1 while sapped.

=head2 mini

1 for a mini sentry.

=head2 kind_name

The name of C<kind>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/building_kind_name>.

=head2 team_name

The name of C<team>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/team_name>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
