package Rocket::Touchdown::Flight;

use 5.014;
use strict;
use warnings;

use Rocket::Touchdown ();

our $VERSION = '0.04';

1;

__END__

=head1 NAME

Rocket::Touchdown::Flight - a flight, a frame at a time

=head1 VERSION

Version 0.04

=head1 SYNOPSIS

    use Rocket::Touchdown::Flight;

    my $flight = Rocket::Touchdown::Flight->new(seed => 42, height => 2000);

    while (!$flight->over) {
        $flight->input(wind => 18) if $flight->frame == 320;
        $flight->frames(1);
    }

    printf "%s, %.2f m from the centre\n",
        $flight->outcome, $flight->state->{offset};

    $flight->record->save('windy.flight');

=head1 DESCRIPTION

One descent, flown by its own guidance. It is a seed, a start and whatever is
put into it along the way, and nothing else: given the same three it is the
same flight to the last bit, on any machine.

A frame is 1/32 s. In each the inputs are applied, the wind moves on, the
guidance solves the landing again from where the vehicle is, the controller and
the physics take eight steps, and the whole state is folded into L</hash>.

=head1 CONSTANTS

=head2 EVERY

Frames between the fingerprints that are kept, 320: ten seconds.

=head2 NODE

The bytes a node has in L</path> in the plane, 16. In space it has 24.

=head1 METHODS

=head2 new

    my $flight = Rocket::Touchdown::Flight->new(seed => 42, %start);

The seed is a whole number of up to eighteen digits, 1 unless given. It picks
the gusts and the start; any of the L</settings> given takes the place of the
seed's own, and undef is not given. A name that is not a setting, a value that
is not a number or one out of range dies saying so.

    my $flight = Rocket::Touchdown::Flight->new(seed => 42, vehicle => 'lander', dimensions => 3);

C<vehicle> is one of L<Rocket::Touchdown/vehicles>, the first unless given, and
C<dimensions> 2 unless it is 3. A seed starts each type where that type starts; in
space it starts it as it does in the plane and to the other side as well.

=head2 settings

    for my $setting (Rocket::Touchdown::Flight->settings) { ... }
    my @more = Rocket::Touchdown::Flight->settings(vehicle => 'heavy', dimensions => 3);

What the start is made of, in order, of a type of vehicle and in so many dimensions: hash
references of C<name>, C<min>, C<max>, C<unit> and C<help>, or how many there are. They
are C<height>, C<speed>, C<downrange>, C<drift>, C<lean>, C<fuel>, C<wind> and C<gusts>,
and in space C<crossrange>, C<crossdrift>, C<crosslean> and C<crosswind>, which are the
same the other way: away from whoever looks at it.

=head2 inputs

The same for what can be put in along the way:

=over 4

=item C<wind>, C<gusts>, C<kick>

The first two stay as they are set; a kick is a single gust that rises to that
speed and is gone in two seconds.

=item C<engine>, C<gimbal>, C<valve>

What breaks: an engine, from 1, goes out, and 0 has them all back; the gimbal jams where it is, or is freed; the throttle sticks where it
is, or is freed. The guidance is told of an engine and of the throttle, as
health monitoring would tell it.

=item C<manual>, C<stick>, C<thrust>

The viewer takes the stick, or hands it back; the lean to hold, in degrees, and
the throttle. The attitude controller stays, and the guidance goes on planning:
it is advice until the stick is handed back, and then it starts again from
cold.

=item C<crosswind>, C<crosskick>, C<crossstick>

In space, the wind, a gust and the lean the other way.

=back

=head2 input

    $flight->input(kick => -20);

Put something in before the next frame. It goes in the L</log>. Dies for what
L</inputs> does not list or allow, and once the flight is over. Returns the
flight.

=head2 frames

    my $flown = $flight->frames;
    my $flown = $flight->frames($count);

That many frames, one unless given, or until the flight is over. Returns how
many there were.

=head2 fly

To the end. Returns the flight.

=head2 over

=head2 outcome

Whether it is over, and how it stands: C<flying>; C<landed>; C<missed>, for a
good touchdown off the pad; C<hard>, too fast; C<tipped>, leaning or turning too
far; C<gone>, for one that went more than 12 km off or up.

=head2 state

    my $state = $flight->state;
    my $raw   = $flight->state(1);

The vehicle and what the guidance makes of it, as a hash reference of numbers,
or of raw engine integers with a true argument. C<x>, C<z>, C<vx>, C<vz>,
C<pitch>, C<rate>, C<fuel>, C<level> and C<gimbal> are as in
L<Rocket::Touchdown::Vehicle/new>. Then:

=over 4

=item C<altitude>, C<offset>, C<mass>, C<com>

The lower foot above the ground; the foot of the axis from the centre of the
pad; the mass; the centre of mass above the engines.

=item C<wind>, C<wind_mean>, C<gusts>, C<felt>

The wind where the vehicle is, as it was set, how gusty it is, and what the
guidance believes it to be.

=item C<throttle>, C<command>, C<want_pitch>

The throttle and gimbal angle commanded, and the lean wanted.

=item C<tf>, C<plan_fuel>, C<first_fuel>, C<plan_miss>, C<status>, C<passes>, C<evals>, C<relax>

Of the plan: time to go, fuel, the fuel of the first plan, how far off the pad
it ends, its status as in L<Rocket::Touchdown::Solver/plan>, the work it took,
and how much of the extra lean it has been given.

=item C<engines>, C<out>, C<jammed>, C<stuck>, C<manual>, C<stick>, C<thrust>

How many engines there are and which are out, a bit each from the left; whether
the gimbal is jammed and the throttle stuck; and the viewer's hand, when he
flies.

=item C<vehicle>, C<dimensions>, C<axis>, C<body_x>, C<body_y>, C<nozzle>

The type and the space; and which way the vehicle points: its long axis, its other two
and its thrust, each a list of across, away and up.

=item C<y>, C<vy>, C<gimbal_y>, C<crosspitch>, C<crossrate>, C<roll>, C<crossoffset>,
C<crosswind>, C<crosswind_mean>, C<crossfelt>, C<crossstick>, C<crosscommand>, C<plan_crossmiss>

In space, the same the other way, and how fast it rolls. Nothing in the plane.

=item C<frame>, C<final>, C<outcome>, C<hash>

The frame; whether the last second's descent has begun; the rest as methods
here.

=back

=head2 plan

The plan as it stands, as in L<Rocket::Touchdown::Solver/plan>.

=head2 path

The plan to draw, as bytes: for each of its 61 nodes the distance from the pad, the
height of the feet, how hard the engines work there, from 0 at the least the plan
may use to 1 at the most, and how far the thrust leans to the right, in radians;
C<unpack 'f<*'>. In space there are two more, the distance away and how far it leans
that way.

=head2 problem

The problem the guidance would solve now, in raw engine integers, for
L<Rocket::Touchdown::Solver/new>.

=head2 hash

The fingerprint of every frame so far, sixteen hexadecimal digits.

=head2 seed

=head2 vehicle

=head2 dimensions

=head2 given

=head2 start

The seed; the type of vehicle; 2 or 3; the settings that were given, as their texts; the whole start, as
numbers.

=head2 log

The inputs so far, array references of frame, kind and value.

=head2 checks

The hash at every 320th frame, array references of frame and hash.

=head2 frame

=head2 time

Frames flown, and seconds.

=head2 record

The flight as a L<Rocket::Touchdown::Record>, to save or share.

=head1 SEE ALSO

L<Rocket::Touchdown>, L<Rocket::Touchdown::Record>,
L<Rocket::Touchdown::View>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
