package Games::TF2::Demo::Summary::Round;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::Summary::Round :strict(params) {
	use Games::TF2::Demo::Names ();

	field $end_tick   :param :reader;
	field $winner     :param :reader;
	field $win_reason :param :reader;
	field $length     :param :reader;

	method winner_name () { return Games::TF2::Demo::Names::team_name($winner) }
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Summary::Round - A round of the match summary

=head1 SYNOPSIS

	printf "round won by %s after %.0f seconds\n", $_->winner_name, $_->length foreach $demo->summary->rounds;

=head1 DESCRIPTION

A round of the match, at its end (C<tfdemo_round_info> of the C API).

=head1 METHODS

=head2 end_tick

The demo tick it ended.

=head2 winner

The winning team, a number.

=head2 win_reason

The win reason.

=head2 length

Its length in seconds, a float.

=head2 winner_name

The name of C<winner>, as the C<tfdemo> tool prints it: see L<Games::TF2::Demo::Names/team_name>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
