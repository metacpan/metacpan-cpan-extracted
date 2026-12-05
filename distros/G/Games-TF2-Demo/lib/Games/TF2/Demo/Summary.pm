package Games::TF2::Demo::Summary;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Demo::Summary :strict(params) {
	use Games::TF2::Demo::DirectHit;
	use Games::TF2::Demo::Names qw(player_class_name);
	use Games::TF2::Demo::Summary::ChatLine;
	use Games::TF2::Demo::Summary::Death;
	use Games::TF2::Demo::Summary::Pause;
	use Games::TF2::Demo::Summary::Round;
	use Games::TF2::Demo::Summary::User;

	field $users         :param;
	field $chat          :param;
	field $deaths        :param;
	field $rounds        :param;
	field $pauses        :param;
	field $direct_hits   :param;
	field $start_tick    :param :reader;
	field $tick_interval :param :reader;

	method users ()       { return $users->@* }
	method chat ()        { return $chat->@* }
	method deaths ()      { return $deaths->@* }
	method rounds ()      { return $rounds->@* }
	method pauses ()      { return $pauses->@* }
	method direct_hits () { return $direct_hits->@* }

	# The summary of the plain values the XS reads.
	sub from_fields ( $class, $fields ) {
		return $class->new(
			users         => [ map { _user($_) } $fields->{users}->@* ],
			chat          => [ map { Games::TF2::Demo::Summary::ChatLine->new( $_->%* ) } $fields->{chat}->@* ],
			deaths        => [ map { Games::TF2::Demo::Summary::Death->new( $_->%* ) } $fields->{deaths}->@* ],
			rounds        => [ map { Games::TF2::Demo::Summary::Round->new( $_->%* ) } $fields->{rounds}->@* ],
			pauses        => [ map { Games::TF2::Demo::Summary::Pause->new( $_->%* ) } $fields->{pauses}->@* ],
			direct_hits   => [ map { Games::TF2::Demo::DirectHit->new( $_->%* ) } $fields->{direct_hits}->@* ],
			start_tick    => $fields->{start_tick},
			tick_interval => $fields->{tick_interval},
		);
	}

	# The spawns by class number become the classes spawned as, by name.
	sub _user ($fields) {
		my ( $spawns, %user ) = ( $fields->{spawns}, $fields->%* );
		delete $user{spawns};
		my %classes = map { $spawns->[$_] ? ( player_class_name($_) => $spawns->[$_] ) : () } 0 .. $#$spawns;
		return Games::TF2::Demo::Summary::User->new( %user, classes => \%classes );
	}
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Summary - The match summary of a demo

=head1 SYNOPSIS

	my $demo = Games::TF2::Demo->new( file => 'match.dem', summary => 1 );
	$demo->run( My::Quiet->new );
	my $summary = $demo->summary;
	printf "%d deaths, %d rounds, %d chat lines\n", scalar $summary->deaths, scalar $summary->rounds, scalar $summary->chat;

=head1 DESCRIPTION

What libtfdemo's match analyser and direct hit analyser collected while
the demo was read with the C<summary> option, read by
L<Games::TF2::Demo/summary> at any point of the demo: the summary so
far. It is a copy. The lists are those of C<tfdemo summary>.

The scores of the users and the direct hits need the C<entities> option.

=head1 METHODS

The list methods return a list (its length in scalar context).

=head2 users

The L<Games::TF2::Demo::Summary::User>s, by ascending user id.

=head2 chat

The L<Games::TF2::Demo::Summary::ChatLine>s.

=head2 deaths

The L<Games::TF2::Demo::Summary::Death>s.

=head2 rounds

The L<Games::TF2::Demo::Summary::Round>s.

=head2 pauses

The L<Games::TF2::Demo::Summary::Pause>s.

=head2 direct_hits

The L<Games::TF2::Demo::DirectHit>s.

=head2 start_tick

The server tick of the first C<NET_Tick>, 0 before it.

=head2 tick_interval

Seconds per tick, 0 before the server info.

=head2 from_fields

	my $summary = Games::TF2::Demo::Summary->from_fields($fields);

Builds the summary of the plain values the XS code reads; used by
L<Games::TF2::Demo/summary>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
