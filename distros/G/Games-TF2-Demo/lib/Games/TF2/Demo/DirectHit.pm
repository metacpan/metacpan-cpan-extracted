package Games::TF2::Demo::DirectHit;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Demo::DirectHit :strict(params) {
	use Games::TF2::Demo::Names ();

	field $tick             :param :reader;
	field $victim           :param :reader;
	field $attacker         :param :reader;
	field $victim_user_id   :param :reader;
	field $attacker_user_id :param :reader;
	field $kind             :param :reader;
	field $critical         :param :reader;
	field $damage           :param :reader;

	method kind_name () { return Games::TF2::Demo::Names::projectile_kind_name($kind) }
}

1;

__END__

=head1 NAME

Games::TF2::Demo::DirectHit - A projectile that hit a player directly

=head1 SYNOPSIS

	foreach my $hit ( $demo->summary->direct_hits ) {
		say $hit->tick, ': ', $hit->kind_name, ' of user ', $hit->attacker_user_id, ' hit user ', $hit->victim_user_id, ' for ', $hit->damage;
	}

=head1 DESCRIPTION

A direct hit of the match summary (C<tfdemo_direct_hit_info> of the C
API), from L<Games::TF2::Demo::Summary/direct_hits>. Direct hits need
the C<entities> option.

=head1 METHODS

=head2 tick

The demo tick.

=head2 victim

The victim's entity index.

=head2 attacker

The entity index of the projectile's owner, 0 when unknown.

=head2 victim_user_id

The victim's user id.

=head2 attacker_user_id

The attacker's user id, 0 when unknown.

=head2 kind

The projectile kind, a number.

=head2 critical

1 for a critical hit.

=head2 damage

The damage.

=head2 kind_name

The name of C<kind>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/projectile_kind_name>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
