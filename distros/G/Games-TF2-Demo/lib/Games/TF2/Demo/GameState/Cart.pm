package Games::TF2::Demo::GameState::Cart;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Demo::GameState::Cart :strict(params) {
	use Games::TF2::Demo::Names ();

	field $entity_index :param :reader;
	field $team         :param :reader;
	field $progress     :param :reader;
	field $speed_level  :param :reader;
	field $cappers      :param :reader;
	field $recede_time  :param :reader;
	field $origin       :param :reader;

	method team_name () { return Games::TF2::Demo::Names::team_name($team) }
}

1;

__END__

=head1 NAME

Games::TF2::Demo::GameState::Cart - A payload cart of a game state

=head1 SYNOPSIS

	say $_->team_name, ' cart at ', $_->progress foreach $demo->game_state->carts;

=head1 DESCRIPTION

A payload cart, by its C<team_train_watcher> (C<tfdemo_cart_state> of
the C API).

=head1 METHODS

=head2 entity_index

The entity index of the watcher.

=head2 team

The team, a number.

=head2 progress

The progress, 0 to 1.

=head2 speed_level

The speed level, negative when it rolls back.

=head2 cappers

The players pushing it.

=head2 recede_time

The server time it starts to roll back, 0 when not.

=head2 origin

The cart's own origin, a L<Games::TF2::Demo::Vector>.

=head2 team_name

The name of C<team>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/team_name>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
