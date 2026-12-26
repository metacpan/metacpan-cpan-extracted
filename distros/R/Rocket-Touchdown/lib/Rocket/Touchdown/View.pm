package Rocket::Touchdown::View;

use 5.014;
use strict;
use warnings;

use Rocket::Touchdown ();

our $VERSION = '0.04';

1;

__END__

=head1 NAME

Rocket::Touchdown::View - what there is to see of a flight

=head1 VERSION

Version 0.04

=head1 SYNOPSIS

    use Rocket::Touchdown::View;

    my $view = Rocket::Touchdown::View->new(flight => $flight);
    while ($flight->frames(1)) {
        $view->update;
        draw($_) for @{ $view->plan };
        print map { "$_->{label} $_->{text} $_->{unit}\n" } $view->gauges;
    }
    print $view->says, "\n";

=head1 DESCRIPTION

A flight as something to look at: the plan, the plans before it, where it has
been, gauges, a sentence. It knows nothing of terminals, or of any other way of
showing it.

The view reads the flight and never puts anything in. A flight that is watched
is the same flight as one that is not.

=head1 CONSTANTS

=head2 TRAIL

=head2 GHOST

=head2 GHOSTS

=head2 PAST

Frames between the places remembered of where it has been, 8; frames between
the plans remembered, 16; how many plans are kept, 6; and frames between the
moments remembered, 4.

=head1 METHODS

=head2 new

=head2 reset

    my $view = Rocket::Touchdown::View->new(flight => $flight);
    $view->reset($flight);

A view of a flight; the same view, of another, with nothing remembered.

=head2 update

Look again. Called after every frame, and by L</new>. Returns the view.

=head2 flight

What it is a view of.

=head2 state

The flight's L<Rocket::Touchdown::Flight/state> when it was last looked at.

=head2 plan

The plan from here, a reference to a list of points: distance from the pad,
height of the feet, how hard the engines work there, from 0 at the least the plan
may use to 1 at the most, how far the thrust leans, and the distance away and the lean
that way, which are nothing in the plane. Empty when there is no plan to follow.

=head2 path

The same as bytes, as L<Rocket::Touchdown::Flight/path> has it; none when there is
no plan to follow.

=head2 ghosts

The plans before it, latest first, the first of them being the one that was the
plan when they were last remembered.

=head2 trail

Where the feet have been, a reference to a list of places: across, up and away.

=head2 past

How hard the engines have worked, a reference to a list: seconds and throttle.

=head2 history

    my $shares = $view->history($gauge, $most, $every);

How far up its scale a gauge has been, of the moments remembered one in so many and so
many at most, up to now. The gauge is its place among L</gauges>.

=head2 apart

Seconds from one point of the plan to the next.

=head2 ignition

    my $burn = $view->ignition;

Where the plan goes from idling to burning: C<x>, C<z> and C<y>, and C<in>, the seconds
until then. Undef when it does not, or when that is less than a second off.

=head2 aim

    my ($across, $away) = $view->aim;

How far from the centre of the pad the plan comes down, each way. Nothing when there is
no plan to follow.

=head2 moved

How far the plan moved to the side the last time one was remembered, in metres:
the most, over all the heights that plan and the one before both pass.

=head2 between

    my $metres = Rocket::Touchdown::View::between(\@was, \@is);

The same of any two plans, as L</plan> has them.

=head2 gauges

    for my $gauge ($view->gauges) { ... }

Hash references of C<name>, C<label>, C<value>, C<text>, C<unit>, C<share> (how
far up its scale, 0 to 1) and C<warn>: altitude, velocity (downwards), fuel,
throttle, time to go, lean, wind, and how far the plan moved. In space a lean and a wind
are how much, whichever way.

=head2 says

How it goes, or how it went, in a sentence.

=head2 faults

What is broken, in words, each.

=head1 SEE ALSO

L<Rocket::Touchdown::Flight>, L<Rocket::Touchdown::CLI>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
