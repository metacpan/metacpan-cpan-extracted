package Games::TF2::Demo::GameState;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Demo::GameState :strict(params) {
	use Games::TF2::Demo::GameState::Building;
	use Games::TF2::Demo::GameState::Cart;
	use Games::TF2::Demo::GameState::ControlPoint;
	use Games::TF2::Demo::GameState::Player;
	use Games::TF2::Demo::GameState::Projectile;

	field $demo_tick      :param :reader;
	field $server_tick    :param :reader;
	field $world_min      :param :reader;
	field $world_max      :param :reader;
	field $players        :param;
	field $buildings      :param;
	field $projectiles    :param;
	field $control_points :param;
	field $carts          :param;

	method players ()        { return $players->@* }
	method buildings ()      { return $buildings->@* }
	method projectiles ()    { return $projectiles->@* }
	method control_points () { return $control_points->@* }
	method carts ()          { return $carts->@* }

	# The game state of the plain values the XS reads.
	sub from_fields ( $class, $fields ) {
		my %lists = (
			players        => 'Player',
			buildings      => 'Building',
			projectiles    => 'Projectile',
			control_points => 'ControlPoint',
			carts          => 'Cart',
		);
		my %objects = map {
			my $element_class = "Games::TF2::Demo::GameState::$lists{$_}";
			( $_ => [ map { $element_class->new( $_->%* ) } $fields->{$_}->@* ] )
		} keys %lists;
		return $class->new( ( map { $_ => $fields->{$_} } qw(demo_tick server_tick world_min world_max) ), %objects );
	}
}

1;

__END__

=head1 NAME

Games::TF2::Demo::GameState - The players, buildings, projectiles, points and carts at a moment

=head1 SYNOPSIS

	my $state = $demo->game_state_at(20000) or die 'the demo ended before tick 20000';
	say 'tick ', $state->demo_tick, ', map from ', $state->world_min, ' to ', $state->world_max;
	foreach my $player ( grep { $_->team >= 2 } $state->players ) {
		say $player->name, ' ', $player->team_name, ' ', $player->player_class_name, ' ', $player->health;
	}

=head1 DESCRIPTION

A snapshot of the game, read by L<Games::TF2::Demo/game_state> or
L<Games::TF2::Demo/game_state_at> (C<tfdemo_read_game_state> of the C
API), with what C<tfdemo gamestate> prints. It is a copy and needs the
C<entities> option.

=head1 METHODS

The list methods return a list (its length in scalar context).

=head2 demo_tick, server_tick

The demo tick and the server tick it was read at.

=head2 world_min, world_max

The bounds of the map (the world entity's C<m_WorldMins> and
C<m_WorldMaxs>) as L<Games::TF2::Demo::Vector>s, zero without a world
entity.

=head2 players

The L<Games::TF2::Demo::GameState::Player>s.

=head2 buildings

The L<Games::TF2::Demo::GameState::Building>s.

=head2 projectiles

The L<Games::TF2::Demo::GameState::Projectile>s.

=head2 control_points

The L<Games::TF2::Demo::GameState::ControlPoint>s.

=head2 carts

The L<Games::TF2::Demo::GameState::Cart>s.

=head2 from_fields

Builds the game state of the plain values the XS code reads; used by
L<Games::TF2::Demo/game_state>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
