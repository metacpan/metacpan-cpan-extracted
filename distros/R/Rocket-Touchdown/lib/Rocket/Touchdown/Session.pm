package Rocket::Touchdown::Session;

use 5.014;
use strict;
use warnings;

use Rocket::Touchdown ();

our $VERSION = '0.03';

1;

__END__

=head1 NAME

Rocket::Touchdown::Session - a flight being watched, live or again

=head1 VERSION

Version 0.03

=head1 SYNOPSIS

    use Rocket::Touchdown::Session;

    my $session = Rocket::Touchdown::Session->new(seed => 42);
    until ($session->finished) {
        $session->input(kick => 15) if $session->flight->frame == 200;
        $session->advance;
    }

    my $again = Rocket::Touchdown::Session->new(record => $session->record);
    $again->advance for 1 .. 100;
    $again->take_over;                  # from here it is a new flight
    $again->input(wind => -20);

=head1 DESCRIPTION

What both interfaces watch: a flight that is live, where the viewer can disturb
it, or one being replayed, where the inputs come from a record until the viewer
takes it over.

=head1 METHODS

=head2 new

=head2 restart

    my $session = Rocket::Touchdown::Session->new(seed => 42, %start);
    my $session = Rocket::Touchdown::Session->new(record => $record);

A live flight, with the arguments of L<Rocket::Touchdown::Flight/new>, or a
L<Rocket::Touchdown::Record> again. With a true C<chaos> a live flight loses an
engine on the way, which and when decided by the seed. C<restart> does the same
to a session there is, and returns it.

=head2 again

The same flight from its start: the record again while it is being replayed,
the seed and the settings when it is live.

=head2 flight

=head2 record

The flight, and the record of it so far.

=head2 advance

One frame, with whatever the record says was put in at it. Returns 1, or 0 when
there is nothing left to fly.

=head2 input

    $session->input(wind => 12) or say 'this is a replay';

Put something in. Returns 0, having done nothing, during a replay and when the
flight is over. Dies as L<Rocket::Touchdown::Flight/input> does.

=head2 replaying

=head2 take_over

Whether inputs come from a record; stop that. What was flown so far stays, and
what the record had yet to put in is forgotten.

=head2 trouble

    my ($frame, $engine) = $session->trouble;

What C<chaos> has coming, and nothing once it has come.

=head2 over

=head2 finished

Whether the flight is over; whether there is nothing left to watch, which is
also so at the end of the record of a flight that was left in the air.

=head1 SEE ALSO

L<Rocket::Touchdown::Flight>, L<Rocket::Touchdown::Record>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
