package Games::TF2::Demo::Summary::Death;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::Summary::Death :strict(params) {
	field $tick         :param :reader;
	field $victim       :param :reader;
	field $attacker     :param :reader;
	field $has_assister :param :reader;
	field $assister     :param :reader;
	field $weapon       :param :reader;
	field $custom_kill  :param :reader;
	field $death_flags  :param :reader;
	field $feign_death  :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Summary::Death - A player_death of the match summary

=head1 SYNOPSIS

	foreach my $death ( $demo->summary->deaths ) {
		say $death->tick, ': user ', $death->attacker, ' killed user ', $death->victim, ' with ', $death->weapon;
	}

=head1 DESCRIPTION

A C<player_death> of the match (C<tfdemo_death_info> of the C API).

=head1 METHODS

=head2 tick

The demo tick.

=head2 victim

The victim's user id.

=head2 attacker

The attacker's user id, 0 for the world.

=head2 has_assister

1 when someone assisted.

=head2 assister

The assister's user id, 0 without.

=head2 weapon

The weapon's kill icon name, such as C<tf_projectile_pipe>.

=head2 custom_kill

The C<customkill> value.

=head2 death_flags

The C<death_flags> value.

=head2 feign_death

1 for a Dead Ringer's fake death.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
