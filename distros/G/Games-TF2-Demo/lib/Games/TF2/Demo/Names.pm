package Games::TF2::Demo::Names;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Exporter 'import';
use Readonly;

our @EXPORT_OK = qw(team_name player_class_name building_kind_name projectile_kind_name);

# The names the tfdemo tool gives the numbers of the C API (to_string of
# tf-demo-parser-cpp's src/match.cpp and src/gamestate.cpp).
Readonly my @TEAMS            => qw(unassigned spectator red blue);
Readonly my @PLAYER_CLASSES   => qw(unknown scout sniper soldier demoman medic heavy pyro spy engineer);
Readonly my @BUILDING_KINDS   => qw(sentry dispenser teleporter_entrance teleporter_exit);
Readonly my @PROJECTILE_KINDS => qw(rocket sentry_rocket pipe sticky loose_cannon flare arrow healing_bolt jar cleaver ball other);

sub _name_in ( $names, $number, $fallback ) {
	return $fallback unless defined $number && $number =~ /\A[0-9]+\z/ && $number < @$names;
	return $names->[$number];
}

sub team_name            ($team)         { return _name_in( \@TEAMS,            $team,         'unassigned' ) }
sub player_class_name    ($player_class) { return _name_in( \@PLAYER_CLASSES,   $player_class, 'unknown' ) }
sub building_kind_name   ($kind)         { return _name_in( \@BUILDING_KINDS,   $kind,         'unknown' ) }
sub projectile_kind_name ($kind)         { return _name_in( \@PROJECTILE_KINDS, $kind,         'unknown' ) }

1;

__END__

=head1 NAME

Games::TF2::Demo::Names - The names of teams, classes and kinds

=head1 SYNOPSIS

	use Games::TF2::Demo::Names qw(team_name player_class_name);

	say team_name(2);            # red
	say player_class_name(4);    # demoman

=head1 DESCRIPTION

The C API of libtfdemo gives teams, player classes, building kinds and
projectile kinds as numbers. These functions give the names the
C<tfdemo> tool prints for them; the C<*_name> methods of the other
classes of Games::TF2::Demo use them. Nothing is exported by default.

=head1 FUNCTIONS

=head2 team_name

	Number  Name
	------  ----------
	0       unassigned
	1       spectator
	2       red
	3       blue

Any other number is C<unassigned>, as in the tool.

=head2 player_class_name

0 C<unknown>, 1 C<scout>, 2 C<sniper>, 3 C<soldier>, 4 C<demoman>,
5 C<medic>, 6 C<heavy>, 7 C<pyro>, 8 C<spy>, 9 C<engineer>; any other
number is C<unknown>.

=head2 building_kind_name

0 C<sentry>, 1 C<dispenser>, 2 C<teleporter_entrance>,
3 C<teleporter_exit>; any other number is C<unknown>.

=head2 projectile_kind_name

0 C<rocket>, 1 C<sentry_rocket>, 2 C<pipe>, 3 C<sticky>,
4 C<loose_cannon>, 5 C<flare>, 6 C<arrow>, 7 C<healing_bolt>, 8 C<jar>,
9 C<cleaver>, 10 C<ball>, 11 C<other>; any other number is C<unknown>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
