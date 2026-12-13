package Rocket::Touchdown::Fixed;

use 5.014;
use strict;
use warnings;

use Rocket::Touchdown ();

our $VERSION = '0.03';

1;

__END__

=head1 NAME

Rocket::Touchdown::Fixed - the arithmetic the engine is made of

=head1 VERSION

Version 0.03

=head1 SYNOPSIS

    use Rocket::Touchdown::Fixed;

    my ($raw, $text) = Rocket::Touchdown::Fixed::read_text('12.50');
    # 53687091200 and '12.5'

    my $half = Rocket::Touchdown::Fixed::ONE / 2;
    Rocket::Touchdown::Fixed::number(
        Rocket::Touchdown::Fixed::mul($raw, $half));      # 6.25

=head1 DESCRIPTION

Every quantity in the engine is Q31.32: a signed 64 bit integer holding the
value times 2**32. There is no floating point in the C, and no type wider than
64 bits, so the results are the same from every compiler on every machine.

This module is the binding to that arithmetic, there so that it can be tested
against something else and so that a number can be turned into an engine value
without a floating point number on the way. Everything here takes and gives
I<raw> values, the integers themselves, unless it says otherwise.

The numbers are good to the bounds below over the ranges the engine uses, and
a product or quotient has to fit: beyond +-2**31 it wraps, in the same way
everywhere.

=head1 CONSTANTS

=head2 ONE

2**32, the raw value of one.

=head1 FUNCTIONS

None is exported.

=head2 read_text

    my ($raw, $text) = read_text('-3.140');

The raw value of decimal text, and the one way of writing it. Up to nine
digits before the point; the fraction is rounded to six. The empty list for
undef or for anything that is not such a number, an exponent included.

=head2 text

The decimal text of a raw value, six places at most. L</read_text> of it is the
same raw value, if that came from text.

=head2 number

A raw value as a perl number, to look at.

=head2 parse

The raw value of decimal text, or undef.

=head2 to_micro

A raw value in millionths, rounded to nearest.

=head2 mul

=head2 div

The product, rounded to nearest; the quotient, truncated. Division by zero
dies.

=head2 hypot

=head2 unit

    my ($length, $x, $y) = unit($a, $b);

The length of a vector, to 30 significant bits; that and its direction.

=head2 sqrt

=head2 isqrt

The square root, to 32 significant bits. C<isqrt> is of a plain unsigned
integer and is exact.

=head2 sin

=head2 cos

=head2 lean

Of an angle in radians, to 2e-9. C<lean($x, $z)> is the angle from straight up
of the direction C<($x, $z)>, positive to the right.

=head2 exp

=head2 density

e to a power, which is held to between -22 and 20. The density of the air at a
height, kg/m^3.

=head2 random

=head2 normal

    my @words = random($seed, $count);

The first words of the generator for a seed, xoshiro256** seeded through
splitmix64, as unsigned integers; and the first raw values of the engine's
near-normal deviate, which has mean 0 and variance 1 and is never past 3.

=head2 hash

The fingerprint of a list of integers: 64 bit FNV-1a, low byte first.

=head1 SEE ALSO

L<Rocket::Touchdown>, L<Rocket::Touchdown::Manual::Determinism>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
