package Games::TF2::Demo::GameState::ControlPoint;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::GameState::ControlPoint :strict(params) {
	use Games::TF2::Demo::Names ();

	field $index        :param :reader;
	field $owner        :param :reader;
	field $capping_team :param :reader;
	field $progress     :param :reader;
	field $locked       :param :reader;
	field $visible      :param :reader;
	field $cappers      :param :reader;
	field $position     :param :reader;

	method owner_name ()        { return Games::TF2::Demo::Names::team_name($owner) }
	method capping_team_name () { return Games::TF2::Demo::Names::team_name($capping_team) }
}

1;

__END__

=head1 NAME

Games::TF2::Demo::GameState::ControlPoint - A control point of a game state

=head1 SYNOPSIS

	say 'point ', $_->index, ' owned by ', $_->owner_name foreach $demo->game_state->control_points;

=head1 DESCRIPTION

A control point of the objective resource
(C<tfdemo_control_point_state> of the C API).

=head1 METHODS

=head2 index

The point's index.

=head2 owner

The owning team, a number.

=head2 capping_team

The team capping it, 0 when no one caps.

=head2 progress

The capture progress, 0 to 1.

=head2 locked

1 while locked.

=head2 visible

1 when visible.

=head2 cappers

The players of the capping team on the point.

=head2 position

Where it is, a L<Games::TF2::Demo::Vector>.

=head2 owner_name

The name of C<owner>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/team_name>.

=head2 capping_team_name

The name of C<capping_team>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/team_name>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
