package Rocket::Touchdown::Solver;

use 5.014;
use strict;
use warnings;

use Rocket::Touchdown ();

our $VERSION = '0.04';

1;

__END__

=head1 NAME

Rocket::Touchdown::Solver - fuel optimal powered descent, by itself

=head1 VERSION

Version 0.04

=head1 SYNOPSIS

    use Rocket::Touchdown::Solver;

    my $solver = Rocket::Touchdown::Solver->new(
        x => 200, z => 1800, vx => -10, vz => -120,
        mass => 29000, fuel => 5000, along => 0,
    );
    my $plan = $solver->cold->plan;

    printf "%s: %.0f kg in %.2f s, %d evaluations\n",
        @{$plan}{qw/status fuel tf evals/};

    $solver->set(z => 1796, vz => -119.9);      # a frame later
    $plan = $solver->warm->plan;

=head1 DESCRIPTION

The guidance solver of the engine, GFOLD in fixed point, given a problem by
hand. A flight does this for itself every frame; this is for a test, a
benchmark, or for looking at one plan. How it works is
L<Rocket::Touchdown::Manual::Guidance>.

=head1 METHODS

=head2 new

    my $solver = Rocket::Touchdown::Solver->new(%problem);
    my $solver = Rocket::Touchdown::Solver->new(flight => $flight, along => 0);

A problem: that of a L<Rocket::Touchdown::Flight> as it is now, seed 1 at its
start unless one is given, with any of these in place of its own:

=over 4

=item C<x>, C<z>, C<vx>, C<vz>

Position and velocity from the point to arrive at. In space C<y> and C<vy> as well.
C<dimensions> is which, when there is no flight to take it from.

=item C<mass>, C<fuel>

Kilograms, all told and to burn.

=item C<exhaust>

The exhaust speed.

=item C<tmin>, C<tmax>, C<treserve>

The least and most thrust the plan may use, in newtons, and the most it may use
at four times the price when there is no other way to land.

=item C<vfz>

The vertical speed to arrive with; negative is down.

=item C<tilt>, C<tilt_end>, C<tilt_rate>

How far thrust may point from straight up: the lesser of C<tilt> and
C<tilt_end> plus C<tilt_rate> times the time left. Radians.

=item C<slope>, C<slope_slack>

The tangent of the glide slope, and how far below the target its apex is.

=item C<along>, C<across>, C<broad>, C<wind>, C<wind_y>

Half the drag areas of the body and the horizontal wind to plan for. An
C<along> of zero plans in a vacuum.

=back

Any other name dies.

=head2 set

Change some of them. Returns the solver.

=head2 cold

    $solver->cold;
    $solver->cold($passes, $evaluations);

Solve from nothing, within a budget of passes and of evaluations of the dual;
what a flight's first frame uses unless given. Returns the solver.

=head2 warm

    $solver->warm;
    $solver->warm($seconds, $passes, $evaluations);

Solve from the last plan, that long after it: a frame, and a frame's budget,
unless given. Dies when there is no last plan. Returns the solver.

=head2 problem

The problem, as a hash reference of numbers, or of raw engine integers with a
true argument.

=head2 plan

    my $plan = $solver->plan;

The plan, as a hash reference of numbers, or raw with a true argument:

=over 4

=item C<status>

C<good>; C<short> when it lands off the target, C<hard> when it does not arrive
at the height and speed it should, C<dry> when it needs more fuel than there
is.

=item C<tf>, C<fuel>, C<dv>

Seconds, kilograms, metres a second.

=item C<miss_x>, C<miss_z>, C<miss_vx>, C<miss_vz>

How far the plan is from where it should end. In space each of these, and of what
follows, has one for C<y>.

=item C<passes>, C<evals>, C<rows>

The work done, and the glide slope nodes that touch.

=item C<ux>, C<uz>, C<sigma>, C<lo>, C<hi>, C<edge>

For each of the 60 intervals: thrust acceleration, its slack, the bounds on it,
and the cosine of the furthest lean allowed.

=item C<x>, C<z>, C<vx>, C<vz>

The 61 nodes.

=back

=head1 SEE ALSO

L<Rocket::Touchdown>, L<Rocket::Touchdown::Manual::Guidance>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
