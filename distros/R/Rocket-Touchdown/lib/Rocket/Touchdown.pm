package Rocket::Touchdown;

use 5.014;
use strict;
use warnings;

our $VERSION = '0.03';

require XSLoader;
XSLoader::load('Rocket::Touchdown', $VERSION);

1;

__END__

=head1 NAME

Rocket::Touchdown - rockets that land themselves

=head1 VERSION

Version 0.03

=head1 SYNOPSIS

In a terminal:

    touchdown
    touchdown --seed 42 --wind 18
    touchdown --vehicle lander --3d

From Perl:

    use Rocket::Touchdown::Flight;

    my $flight = Rocket::Touchdown::Flight->new(seed => 42, height => 2500);
    $flight->frames(200);
    $flight->input(kick => 25);
    $flight->fly;

    printf "%s, %.1f m from the centre with %.0f kg left\n",
        $flight->outcome, @{ $flight->state }{qw/offset fuel/};

    $flight->record->save('gusty.flight');

That flies for 200 frames, hits the rocket with a 25 m/s gust from the left, then
lets it finish and saves the flight. To watch the same flight again:

    touchdown --replay gusty.flight

=head1 DESCRIPTION

Rocket::Touchdown simulates a rocket coming down under power and landing upright
on a pad. Its own guidance flies it the whole way, so you do not steer. You watch,
and you change the conditions to see how the guidance copes.

You can start it from any height, speed and angle, turn the wind up, hit it with
a gust, put an engine out, jam the gimbal or take the stick and fly it yourself.
The guidance works out a fresh landing plan every frame, and the planned path is
drawn on screen, so you can see it change as the rocket is pushed off course.

There are four vehicles, see L</vehicles>, and each can fly in two dimensions, in
the plane of the screen, or in three.

Every flight can be replayed exactly. A flight is a seed and the inputs given
during it, and replaying it gives the same flight, bit for bit, on any machine.
See L<Rocket::Touchdown::Record>.

The B<touchdown> command is the quickest way in. L<Rocket::Touchdown::Flight> runs
flights from Perl, and L<Rocket::Touchdown::Manual::C> shows how to use the engine
from C.

=head1 FUNCTIONS

None are exported. Call them by their full name.

=head2 engine_version

    my $version = Rocket::Touchdown::engine_version();

The version of the flight engine. It goes up whenever a change would make the same
flight come out differently. Every record stores the engine version it was flown
with.

=head2 vehicles

    print "$_->{name}: $_->{says}\n" for Rocket::Touchdown::vehicles();

    my $count = Rocket::Touchdown::vehicles();

In list context, one hash reference per vehicle, with its C<name> and C<says>, a
one line description. In scalar context, how many vehicles there are. The first is
the one flown when no other is asked for.

    booster   24 t, 3 engines, 32 m tall   a first stage coming home
    hopper    1.2 t, 1 engine, 9 m tall    a small, nimble test vehicle
    heavy     65 t, 5 engines, 44 m tall   a larger booster, slower to turn
    lander    9 t, 4 engines, 7 m tall     squat and wide, with plenty of drag

L<Rocket::Touchdown::Manual::Physics/The types> has the full figures.

=head2 constants

    my $booster = Rocket::Touchdown::constants();
    my $lander  = Rocket::Touchdown::constants('lander');

A hash reference of a vehicle's constants, for drawing it or for working sums of
your own. With no name you get the first vehicle's. Figures are in SI units and
angles are in radians. The keys are:

=over 4

=item C<vehicle>

The vehicle's name.

=item C<gravity>, C<exhaust>, C<dry>, C<fuel_most>

Gravity, the exhaust speed, the mass with no fuel and the most fuel it can carry.

=item C<engines>, C<places>, C<thrust>

How many engines there are, where each one sits (a flat list with two offsets
from the centre line per engine, one each way across the base) and the thrust of
all of them together.

=item C<throttle_least>, C<throttle_slew>, C<gimbal_most>, C<gimbal_slew>

The lowest throttle setting and how fast the throttle can change, then how far
the engines can swivel and how fast. Throttle figures are fractions of full
thrust.

=item C<length>, C<radius>, C<foot_out>, C<foot_down>, C<pad_half>

The size of the vehicle, how far its landing legs reach out and down, and half the
width of the pad.

=item C<plan_above>, C<plan_least>, C<plan_most>, C<slope>, C<slope_slack>

Settings for the landing plan: the height above the pad where it ends, the least
and most of full thrust it may use, and the glide slope it stays above with the
slack allowed on it.

=item C<safe_down>, C<safe_side>, C<safe_tilt>

The fastest descent, the fastest sideways speed and the most lean that still
count as a safe landing.

=item C<air_along>, C<air_across>, C<air_broad>

The air on the body: drag along it, lift across it as it moves through the air,
and drag on its side when it moves sideways.

=item C<nodes>, C<frames>, C<steps>

The points in each plan, the frames each second and the physics steps each
second.

=back

=head2 plainly

    my $message = Rocket::Touchdown::plainly($@);

Turns an error from this distribution into a message for a person. It keeps what
went wrong and drops the file and line, so C<there is no nope to fly at
script.pl line 3> becomes C<there is no nope to fly>.

=head1 HOW IT WORKS

=over 4

=item The vehicle

A rigid body with engines on a gimbal. The throttle and gimbal take time to
move, the engines have a lowest throttle setting, and the mass, balance and
inertia change as the fuel burns. The air pushes on the body along it and across
it. In three dimensions the vehicle has six degrees of freedom.
L<Rocket::Touchdown::Vehicle>, L<Rocket::Touchdown::Manual::Physics>.

=item The guidance

GFOLD, fuel optimal powered descent guidance. Every frame it solves for the
cheapest landing from where the vehicle is now, over 60 points, starting from the
last frame's answer. The answer is the direction and size of thrust to aim for,
and an attitude controller turns the vehicle to follow it within what the gimbal
allows. L<Rocket::Touchdown::Solver>, L<Rocket::Touchdown::Manual::Guidance>.

=item The flight

The vehicle, the guidance and the wind together, at 32 frames a second.
L<Rocket::Touchdown::Flight>.

=item The record

The seed and the log of inputs. The engine uses only 64 bit integer arithmetic,
so a replayed record gives the same flight on any machine.
L<Rocket::Touchdown::Record>, L<Rocket::Touchdown::Manual::Determinism>.

=item The view

L<Rocket::Touchdown::View> is what there is to see of a flight and
L<Rocket::Touchdown::Session> is a session of watching one.
L<Rocket::Touchdown::CLI> shows a session in a terminal with
L<Game::Terminal::Kit>.

=back

=head1 PERFORMANCE

Measured by this distribution's tests and benchmarks over the seeds 0 to 999, on
one 2.6 GHz core.

=over 4

=item Speed

A frame, guidance included, takes 0.14 ms on average. The slowest is the first
frame, at 1.2 ms, because it has no earlier answer to start from. In three
dimensions the figures are 0.29 ms and 2.6 ms. No vehicle takes more than 2.8 ms
for a frame, and a frame lasts 31 ms.

=item Fuel

The fuel each plan uses is within 0.4% of an offline interior point solver's answer
to the same problem on every one of the 1000 starts, and within 0.02% on average.
In three dimensions 995 of the 1000 land, and those are within 0.8%. Falling
straight down it is within 0.15% of the exact optimum.

=item Accuracy

Landings within 5 m of the centre of the pad, out of 1000 flights:

                in 2D    in 3D
    booster      992      983
    hopper       991      997
    heavy        956      960
    lander       995      997

With an engine out three seconds in, nine boosters in ten still land.

=item Wind

For the booster in two dimensions, 19 flights in 20 land in a 20 m/s wind, 2 in
3 at 30 m/s and 1 in 6 at 40 m/s.

=back

F<bench/wind.pl> has the full wind table, and F<bench/seeds.pl> runs any of these
measurements again.

=head1 SEE ALSO

L<touchdown>, L<Rocket::Touchdown::Flight>,
L<Rocket::Touchdown::Manual::Guidance>, L<Rocket::Touchdown::Manual::Physics>,
L<Rocket::Touchdown::Manual::Determinism>, L<Rocket::Touchdown::Manual::Format>,
L<Rocket::Touchdown::Manual::C>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 BUGS

Please report any bugs or feature requests to C<bug-rocket-touchdown at
rt.cpan.org>, or through the web interface at
L<https://rt.cpan.org/NoAuth/ReportBug.html?Queue=Rocket-Touchdown>.

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
