package Rocket::Touchdown::Record;

use 5.014;
use strict;
use warnings;

use Rocket::Touchdown ();

our $VERSION = '0.03';

1;

__END__

=head1 NAME

Rocket::Touchdown::Record - a flight to keep, share and fly again

=head1 VERSION

Version 0.03

=head1 SYNOPSIS

    use Rocket::Touchdown::Record;

    $flight->record->save('windy.flight');

    my $record = Rocket::Touchdown::Record->load('windy.flight');
    my ($same, $says) = $record->verify;

    my $again = $record->replay;            # all of it
    my $part  = $record->replay(320);       # the first ten seconds
    $part->input(wind => -25);              # and from there it is another
    $part->fly;

    my $link = $record->link;               # 1~1~42~height2000~96wind15~734landed~...
    Rocket::Touchdown::Record->from_link($link);

=head1 DESCRIPTION

A flight is a seed, what was given of the start, and what was put in along the
way. This is those three written down, with fingerprints to tell whether the
flight that comes of them again is the one that was written down.

The form is described in L<Rocket::Touchdown::Manual::Format>.

=head2 The engine

What an input does is up to the engine, and an engine that is changed flies
another flight. A record says which engine it was flown by, and one of another
engine is not replayed: it would be a different flight under the same name.

=head1 CONSTANTS

=head2 FORMAT

The form written, 1. A record in a later one is refused.

=head1 METHODS

=head2 of

    my $record = Rocket::Touchdown::Record->of($flight);

The record of a L<Rocket::Touchdown::Flight> so far, which need not be over.

=head2 text

=head2 parse

    my $text   = $record->text;
    my $record = Rocket::Touchdown::Record->parse($text);

As text, and from it. What is wrong with a text dies naming the line.

=head2 link

=head2 from_link

As one word of letters, digits and C<~_.->, which mean nothing in a URL, and
from it. A link has the last fingerprint and not those on the way.

=head2 save

=head2 load

To a file and from one. Dies when it cannot be written or read, and when what
was read is not a flight. C<save> returns the record.

=head2 begin

The flight before its first frame, with nothing put in yet. Dies for a record
of another engine, of a type of vehicle there is not, or with a start that is not
allowed.

=head2 replay

    my $flight = $record->replay;
    my $flight = $record->replay($frame);

The flight again, to the end of the record or to a frame. What was put in at
the frame asked for is not in yet, unless it is the last.

=head2 verify

=head2 compare

    my ($same, $says) = $record->verify;
    my ($same, $says) = $record->compare($flight);

Fly it again, or take a flight that was, and say whether it is the same: true
and the outcome, or false and a sentence that says by which frame it had
become another.

=head2 engine

=head2 seed

=head2 vehicle

=head2 dimensions

=head2 start

=head2 inputs

=head2 checks

=head2 frames

=head2 outcome

=head2 hash

What is in it: the engine's version, the seed, the type of vehicle, in how many
dimensions, what was given of the start as a
hash reference, the inputs and the checks as L<Rocket::Touchdown::Flight/log>
and L<Rocket::Touchdown::Flight/checks> give them, how many frames, how it
ended, and the last fingerprint.

=head1 SEE ALSO

L<Rocket::Touchdown::Flight>, L<Rocket::Touchdown::Session>,
L<Rocket::Touchdown::Manual::Format>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
