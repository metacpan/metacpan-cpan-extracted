package Rocket::Touchdown::Vehicle;

use 5.014;
use strict;
use warnings;

use Rocket::Touchdown ();

our $VERSION = '0.04';

1;

__END__

=head1 NAME

Rocket::Touchdown::Vehicle - the rigid body, with nobody flying it

=head1 VERSION

Version 0.04

=head1 SYNOPSIS

    use Rocket::Touchdown::Vehicle;

    my $v = Rocket::Touchdown::Vehicle->new(z => 1000, vz => -50, fuel => 4000);

    $v->step(throttle => 1, gimbal => '0.05', steps => 256);

    my $s = $v->state;
    printf "%.1f m, %.1f m/s, leaning %.3f\n", @{$s}{qw/z vz pitch/};

=head1 DESCRIPTION

The physics of the engine by itself: no guidance, no controller and no
gusts. It is what the physics is tested through, and a way to see what a given
throttle and gimbal angle do. The model is described in
L<Rocket::Touchdown::Manual::Physics>.

A number given to anything here is decimal text, as L<Rocket::Touchdown::Fixed>
reads it: an ordinary number does, an exponent does not.

=head1 METHODS

=head2 new

    my $v = Rocket::Touchdown::Vehicle->new(%state);

The state to start in, all zero unless given: C<x> and C<z> of the centre of
mass, metres from the pad; C<vx> and C<vz>; C<pitch> from upright, radians,
positive to the right, and its C<rate>; C<fuel>, kg; C<level>, the throttle as
it is, 0 to 1; C<gimbal>, radians; C<out>, a bit for each engine that is out. Any other
name dies.

C<type> is one of L<Rocket::Touchdown/vehicles> and C<dimensions> 2 or 3. In space there
are C<y>, C<vy>, C<crosspitch>, C<crossrate> and C<gimbal_y> as well, the same away, and
C<roll>, radians a second about its own axis.

=head2 step

    $v->step(throttle => 1, gimbal => 0, wind => 5, steps => 256);

That many steps of 1/256 s, one unless given, with the throttle and the gimbal
commanded there and a horizontal wind. Commands past the limits are held to
them, and neither is reached faster than its slew. In space there are C<crossgimbal> and
C<crosswind> as well. Returns the vehicle.

=head2 hold

    $v->hold(pitch => '0.1', lift => '9.8', wind => 0, steps => 512);

The same with the attitude controller in charge of throttle and gimbal: it
holds that lean, and in space C<crosspitch>, and that vertical thrust acceleration.

=head2 state

    my $numbers = $v->state;
    my $raw     = $v->state(1);

A hash reference: the fields of L</new>, and C<mass>, C<com> (the centre of
mass above the engines), C<inertia>, C<clearance> (the lower foot above the
ground), C<foot_x> (where the axis would meet the ground), C<ax> and C<az> (the
last step's acceleration), C<axis>, C<body_x>, C<body_y> and C<nozzle> as in
L<Rocket::Touchdown::Flight/state>, C<foot_y> and C<ay>, and C<outcome>, what a touchdown now would be. As
numbers, or as raw engine integers when asked.

=head1 SEE ALSO

L<Rocket::Touchdown>, L<Rocket::Touchdown::Manual::Physics>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
