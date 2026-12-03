package Games::TF2::Demo::GameState::Projectile;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::GameState::Projectile :strict(params) {
	use Games::TF2::Demo::Names ();

	field $entity_index     :param :reader;
	field $class_name       :param :reader;
	field $kind             :param :reader;
	field $team             :param :reader;
	field $origin           :param :reader;
	field $angles           :param :reader;
	field $initial_velocity :param :reader;
	field $critical         :param :reader;
	field $deflected        :param :reader;
	field $launcher         :param :reader;
	field $owner            :param :reader;

	method kind_name () { return Games::TF2::Demo::Names::projectile_kind_name($kind) }
	method team_name () { return Games::TF2::Demo::Names::team_name($team) }
}

1;

__END__

=head1 NAME

Games::TF2::Demo::GameState::Projectile - A projectile of a game state

=head1 SYNOPSIS

	say $_->kind_name, ' of entity ', $_->owner, ' at ', $_->origin foreach $demo->game_state->projectiles;

=head1 DESCRIPTION

A projectile of a L<Games::TF2::Demo::GameState>
(C<tfdemo_projectile_state> of the C API).

=head1 METHODS

=head2 entity_index

The entity index.

=head2 class_name

The name of its server class, such as C<CTFProjectile_Rocket>.

=head2 kind

The kind, a number.

=head2 team

The team, a number.

=head2 origin

Where it is, a L<Games::TF2::Demo::Vector>.

=head2 angles

Its angles, a L<Games::TF2::Demo::Vector>.

=head2 initial_velocity

Its initial velocity, a L<Games::TF2::Demo::Vector>.

=head2 critical

1 for a critical projectile.

=head2 deflected

How often it was reflected.

=head2 launcher

The entity index of its weapon or sentry, 0 when unknown.

=head2 owner

The player it counts for, 0 when unknown: a grenade's thrower, else its owner entity, else the owner of its launcher.

=head2 kind_name

The name of C<kind>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/projectile_kind_name>.

=head2 team_name

The name of C<team>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/team_name>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
