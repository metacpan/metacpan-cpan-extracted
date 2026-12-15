package Math::RiceMath::Padic;

use strict;
use warnings;

use Exporter 'import';

use Math::RiceMath::Padic::Error;
use Math::RiceMath::Padic::Padic;
use Math::RiceMath::Padic::Arith;
use Math::RiceMath::Padic::Convert;
use Math::RiceMath::Padic::Expansion;
use Math::RiceMath::Padic::Hensel;
use Math::RiceMath::Padic::Roots;
use Math::RiceMath::Padic::Logexp;
use Math::RiceMath::Padic::Valuation;
use Math::RiceMath::Padic::Gamma;

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(
    Math::RiceMath::Padic::Error
    Math::RiceMath::Padic::Padic
    Math::RiceMath::Padic::Arith
    Math::RiceMath::Padic::Convert
    Math::RiceMath::Padic::Expansion
    Math::RiceMath::Padic::Hensel
    Math::RiceMath::Padic::Roots
    Math::RiceMath::Padic::Logexp
    Math::RiceMath::Padic::Valuation
    Math::RiceMath::Padic::Gamma
);

1;

__END__

=head1 NAME

Math::RiceMath::Padic - exact p-adic arithmetic, roots, valuations and quadratic forms in pure Perl

=head1 VERSION

This document describes version v0.1.1.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Padic;
    use Math::RiceMath::Padic::Convert   qw(from_rational);
    use Math::RiceMath::Padic::Valuation qw(valuation);

    my $x = from_rational( 5, 1, 3, 4 );
    printf "1/3 in Q_5: unit=%d precision=%d\n", $x->unit, $x->precision;
    printf "v_5(250) = %d\n", valuation( 5, 250 );
    print "version $Math::RiceMath::Padic::VERSION\n";

=head1 DESCRIPTION

This library calculates with p-adic numbers. It does exact arithmetic,
conversion, digit expansions, polynomial roots, Newton polygons, square roots,
Hilbert symbols, logarithms, valuations and Morita gamma values.

The library is pure Perl. It needs no compiler and no runtime module outside
the Perl core. Each group of functions lives in a submodule. This module
loads all of them.

=head1 INSTALLATION

Run C<cpanm Math::RiceMath::Padic>. The library needs Perl 5.20 or newer.

=head1 EXPORTS

This module exports nothing by default. The names in C<@EXPORT_OK> are the
names of the submodules. They are not subroutines. Import functions from the
submodule that holds them, for example
C<use Math::RiceMath::Padic::Arith qw(add mul);>.

=head1 FUNCTIONS

The names in C<@EXPORT_OK> are module names. Each module below has its own functions. Import them from the module, for example C<< use Math::RiceMath::Padic::Valuation qw(valuation); >>.

=head2 Math::RiceMath::Padic::Error

The error classes. See the ERRORS section. See L<Math::RiceMath::Padic::Error>.

=head2 Math::RiceMath::Padic::Padic

The value type and its methods. See L<Math::RiceMath::Padic::Padic>.

=head3 new

Builds a p-adic number when you already know its valuation, its unit and its precision. Call: C<< Math::RiceMath::Padic::Padic->new($p, $val, $unit, $prec) >>. Inputs: C<< p >>: integer, a prime. C<< val >>: integer, the power of C<< p >>, from -2^30 to 2^30. C<< unit >>: integer, a whole number below C<< p^prec >> that C<< p >> does not divide (or 0 for a zero). C<< prec >>: integer, the digit count, C<< p^prec >> at most 2^62. Returns: value object. A p-adic number. Throws: C<< p >> is not prime, C<< val >> is out of range, C<< prec >> does not fit C<< unit >>, or C<< unit >> is not below C<< p^prec >> or is divisible by C<< p >>.

    my $x = Math::RiceMath::Padic::Padic->new(5, 1, 7, 3);
    print $x->valuation, q{ }, $x->unit, q{ }, $x->precision, "\n";    # prints: 1 7 3

=head3 zero

Builds a zero that is known only up to a power of C<< p >>, written C<< O(p^a) >>. Call: C<< Math::RiceMath::Padic::Padic->zero($p, $absolute_precision) >>. Inputs: C<< p >>: integer, a prime. C<< absolute_precision >>: integer, a whole number from -2^30 to 2^30. Returns: value object. A zero with that precision. Throws: C<< p >> is not prime, or the precision is out of range.

    my $z = Math::RiceMath::Padic::Padic->zero(5, 4);
    print $z->is_zero, q{ }, $z->absolute_precision, "\n";    # prints: 1 4

=head3 prime

Reads the prime of a p-adic number. Call: C<< $x->prime >>. Returns: integer. The prime C<< p >>. Throws: It never fails.

    print Math::RiceMath::Padic::Padic->new(5, 1, 7, 3)->prime, "\n";    # prints: 5

=head3 valuation (method)

Reads the power of C<< p >> that stands in front of the digits. For a zero it gives the power of the error term. Call: C<< $x->valuation >>. Returns: integer (absolute precision for a zero). A whole number. Throws: It never fails.

    print Math::RiceMath::Padic::Padic->new(5, 1, 7, 3)->valuation, "\n";    # prints: 1

=head3 unit

Reads the digits of the number as one whole number, with no factor of C<< p >>. Call: C<< $x->unit >>. Returns: integer (0 for a zero). A whole number, or 0 for a zero. Throws: It never fails.

    print Math::RiceMath::Padic::Padic->new(5, 1, 7, 3)->unit, "\n";    # prints: 7

=head3 precision

Tells you how many digits are known. It is 0 for a zero. Call: C<< $x->precision >>. Returns: integer (0 for a zero). A count of digits. Throws: It never fails.

    print Math::RiceMath::Padic::Padic->new(5, 1, 7, 3)->precision, "\n";    # prints: 3

=head3 absolute_precision

Tells you the power of C<< p >> at which the number stops being known. Call: C<< $x->absolute_precision >>. Returns: integer. A whole number: the valuation plus the precision. Throws: It never fails.

    print Math::RiceMath::Padic::Padic->new(5, 1, 7, 3)->absolute_precision, "\n";    # prints: 4

=head3 is_zero

Tells you whether the number is a zero (only known to be small). Call: C<< $x->is_zero >>. Returns: integer (1 or 0). C<< true >> or C<< false >>. Throws: It never fails.

    print Math::RiceMath::Padic::Padic->new(5, 1, 7, 3)->is_zero, "\n";

=head2 Math::RiceMath::Padic::Arith

Field arithmetic on p-adic values. See L<Math::RiceMath::Padic::Arith>.

=head3 add

Adds two p-adic numbers. The answer is only as exact as the less exact input. Call: C<< add($a, $b) >>. Inputs: C<< a >>: value object, p-adic numbers with the same prime. C<< b >>: value object, p-adic numbers with the same prime. Returns: value object. The sum. It keeps the smaller absolute precision. Throws: The primes differ, or the result power is out of range (beyond 2^30).

    my $x = from_rational(5, 1, 3, 4);
    my $s = add($x, from_integer(5, 1, 4));
    print $s->unit, q{ }, $s->precision, "\n";    # prints: 418 4

=head3 sub_

Subtracts one p-adic number from another. A zero answer means only that the two agree to their precision. Call: C<< sub_($a, $b) >>. Inputs: C<< a >>: value object, p-adic numbers with the same prime. C<< b >>: value object, p-adic numbers with the same prime. Returns: value object. The difference. It keeps the smaller absolute precision. Throws: The primes differ, or the result power is out of range.

    my $x = from_rational(5, 1, 3, 4);
    my $s = sub_($x, from_integer(5, 1, 4));
    print $s->unit, q{ }, $s->precision, "\n";    # prints: 416 4

=head3 neg

Flips the sign of a p-adic number. Call: C<< neg($x) >>. Inputs: C<< x >>: value object, a p-adic number. Returns: value object. The negative of C<< x >>, with the same precision. Throws: It never fails.

    my $x = from_rational(5, 1, 3, 4);
    my $n = neg($x);
    print $n->unit, q{ }, $n->precision, "\n";    # prints: 208 4

=head3 mul

Multiplies two p-adic numbers. Call: C<< mul($a, $b) >>. Inputs: C<< a >>: value object, p-adic numbers with the same prime. C<< b >>: value object, p-adic numbers with the same prime. Returns: value object. The product. It keeps the smaller relative precision (number of good digits). Throws: The primes differ, or the result power is out of range.

    my $x = from_rational(5, 1, 3, 4);
    my $m = mul($x, from_integer(5, 3, 4));
    print $m->unit, q{ }, $m->precision, "\n";    # prints: 1 4

=head3 div

Divides one p-adic number by another. Call: C<< div($a, $b) >>. Inputs: C<< a >>: value object, p-adic numbers with the same prime. C<< b >>: value object, p-adic numbers with the same prime. Returns: value object. The quotient. It keeps the smaller relative precision. Throws: The primes differ, C<< b >> is a zero, or the result power is out of range.

    my $x = from_rational(5, 1, 3, 4);
    my $q = div($x, from_integer(5, 2, 4));
    print $q->unit, q{ }, $q->precision, "\n";    # prints: 521 4

=head3 inverse

Gives C<< 1 / x >>. Use it when you need to divide by C<< x >> later. Call: C<< inverse($x) >>. Inputs: C<< x >>: value object, a p-adic number that is not zero. Returns: value object. The inverse, with the same relative precision. Throws: C<< x >> is a zero.

    my $x = from_rational(5, 1, 3, 4);
    my $i = inverse($x);
    print $i->unit, q{ }, $i->precision, "\n";    # prints: 3 4

=head3 pow

Raises a p-adic number to a whole power. A negative power divides. Call: C<< pow($x, $e) >>. Inputs: C<< x >>: value object, a p-adic number. C<< e >>: integer, a whole number (64 bits), positive, zero or negative. Returns: value object. C<< x >> to the power C<< e >>, with the same relative precision. Throws: C<< x >> is a zero and C<< e >> is 0 or less, or the result power is out of range.

    my $x = from_rational(5, 1, 3, 4);
    my $r = pow($x, 3);
    print $r->unit, q{ }, $r->precision, "\n";    # prints: 463 4

=head2 Math::RiceMath::Padic::Convert

Make p-adic values from integers and fractions. See L<Math::RiceMath::Padic::Convert>.

=head3 from_integer

Turns a whole number into a p-adic number. Use it to enter your data. Call: C<< from_integer($p, $n, $prec) >>. Inputs: C<< p >>: integer, a prime. C<< n >>: integer or decimal string, a whole number (128 bits). C<< prec >>: integer, how many base-C<< p >> digits to keep, at least 1, and C<< p^prec >> at most 2^62. Returns: value object. A p-adic number. The number 0 gives a zero with the stated precision. Throws: C<< p >> is not prime, C<< prec >> is 0, or C<< p^prec >> is more than 2^62.

    my $x = from_integer(5, 77, 4);
    print $x->valuation, q{ }, $x->unit, q{ }, $x->precision, "\n";    # prints: 0 77 4

=head3 from_rational

Turns a fraction into a p-adic number. Use it when your data is a fraction such as 3/7. Call: C<< from_rational($p, $num, $den, $prec) >>. Inputs: C<< p >>: integer, a prime. C<< num >>: integer or decimal string, whole numbers, the top and bottom. C<< den >>: integer or decimal string, whole numbers, the top and bottom. C<< prec >>: integer, digits to keep, at least 1, C<< p^prec >> at most 2^62. Returns: value object. A p-adic number. Throws: C<< p >> is not prime, C<< den >> is 0, C<< prec >> is 0, or C<< p^prec >> is more than 2^62.

    my $x = from_rational(5, 1, 3, 4);
    print $x->valuation, q{ }, $x->unit, q{ }, $x->precision, "\n";    # prints: 0 417 4

=head2 Math::RiceMath::Padic::Expansion

Digits, fractions and Mahler coefficients. See L<Math::RiceMath::Padic::Expansion>.

=head3 from_digits

Builds a p-adic number from its digits, lowest digit first. Call: C<< from_digits($p, $val, \@digits) >>. Inputs: C<< p >>: integer, a prime. C<< val >>: integer, the power of C<< p >> of the first digit, from -2^30 to 2^30. C<< digits >>: array reference of integers, a list of 1 or more digits, each below C<< p >>, with C<< p^length >> at most 2^62. Returns: value object. A p-adic number. Throws: C<< p >> is not prime, C<< val >> is out of range, C<< digits >> is empty, a digit is C<< p >> or more, or there are too many digits. It also fails when the final power is out of range.

    my $x = from_digits(5, 0, [2, 3, 1, 3]);
    print $x->unit, q{ }, $x->precision, "\n";    # prints: 417 4

=head3 digits

Writes the digits of a p-adic number into your list, lowest digit first. Call: C<< digits($x, \@out) >>. Inputs: C<< x >>: value object, a p-adic number. C<< out >>: array reference, a list with room for at least C<< $x->precision >> digits (at most 62). Returns: integer (count written). The count of digits written. A zero writes none. Throws: C<< out >> is too short.

    my $x = from_rational(5, 1, 3, 4);
    my @out = (0) x $x->precision;
    my $n = digits($x, \@out);
    print "$n: @out\n";    # prints: 4: 2 3 1 3

=head3 to_rational

Finds the small fraction that a p-adic number stands for. Use it to get a readable answer back. Call: C<< to_rational($x) >>. Inputs: C<< x >>: value object, a p-adic number with enough digits to hold the fraction. Returns: list of two Math::BigInt objects (numerator, denominator). A pair C<< (top, bottom) >> with the bottom above 0. Throws: No small enough fraction fits the digits, or the numbers do not fit 128 bits.

    my $x = from_rational(5, 1, 3, 4);
    my ($n, $d) = to_rational($x);
    print "$n/$d\n";    # prints: 1/3

=head3 mahler_coefficients

Turns a list of sample values C<< f(0), f(1), ... >> into the Mahler coefficients, which describe a function on whole numbers. Call: C<< mahler_coefficients(\@values, \@out) >>. Inputs: C<< values >>: array reference of value objects, 1 to 64 p-adic numbers with one prime. C<< out >>: array reference, a list at least as long. Returns: integer (count written). The count written (same as the input length). Throws: C<< values >> is empty, longer than 64, or mixes primes; C<< out >> is too short; or a step overflows the power range.

    my @v = map { from_integer(5, $_ * $_, 4) } 0 .. 3;
    my @out = (0) x 4;
    my $n = mahler_coefficients(\@v, \@out);
    print join(q{ }, map { $_->unit } @out[0 .. $n - 1]), "\n";    # prints: 0 1 2 0

=head3 mahler_values

Does the reverse of C<< mahler_coefficients >>: it turns the coefficients back into the sample values. Call: C<< mahler_values(\@coeffs, \@out) >>. Inputs: C<< coeffs >>: array reference of value objects, 1 to 64 p-adic numbers with one prime. C<< out >>: array reference, a list at least as long. Returns: integer (count written). The count written. Throws: C<< coeffs >> is empty, longer than 64, or mixes primes; C<< out >> is too short; or a step overflows.

    my @v = map { from_integer(5, $_ * $_, 4) } 0 .. 3;
    my @c = (0) x 4;
    mahler_coefficients(\@v, \@c);
    my @out = (0) x 4;
    my $n = mahler_values(\@c, \@out);
    print join(q{ }, map { $_->unit } @out[0 .. $n - 1]), "\n";    # prints: 0 1 4 9

=head2 Math::RiceMath::Padic::Hensel

Polynomial roots and Newton polygons. See L<Math::RiceMath::Padic::Hensel>.

=head3 roots_mod_p

Finds every whole number from 0 to C<< p - 1 >> that makes the polynomial divisible by C<< p >>. These are the starting points for exact roots. Call: C<< roots_mod_p($p, \@coeffs, \@out) >>. Inputs: C<< p >>: integer, a prime up to 2^20. C<< coeffs >>: array reference of integers, 1 to 33 whole numbers (64 bits). C<< out >>: array reference, room for at least C<< the number of coefficients - 1 >> roots. Returns: integer (count written). The count of roots, listed once each in rising order. Throws: C<< p >> is out of range, C<< coeffs >> is empty or too long, C<< out >> is too short, or every coefficient is divisible by C<< p >>.

    my @out = (0) x 2;
    my $n = roots_mod_p(5, [-1, 0, 1], \@out);
    print "$n: @out[0 .. $n - 1]\n";    # prints: 2: 1 4

=head3 hensel_lift

Improves one known root modulo C<< p >> to many digits. Use it when the root is simple (the polynomial is not flat there). Call: C<< hensel_lift($p, \@coeffs, $a0, $prec) >>. Inputs: C<< p >>: integer, a prime. C<< coeffs >>: array reference of integers, 1 to 33 whole numbers. C<< a0 >>: integer, the known root, below C<< p >>. C<< prec >>: integer, digits, at least 1, C<< p^prec >> at most 2^62. Returns: value object. A p-adic number with absolute precision C<< prec >>. Throws: C<< p >> is not prime, C<< coeffs >> has a bad length, C<< a0 >> is C<< p >> or more, C<< prec >> is out of range, or C<< a0 >> is not a simple root.

    my $r = hensel_lift(5, [-1, 0, 1], 1, 4);
    print $r->unit, q{ }, $r->precision, "\n";    # prints: 1 4

=head3 hensel_lift_general

Improves a root even when the polynomial is flat at the starting point, if the start is close enough. Call: C<< hensel_lift_general($p, \@coeffs, $a0, $k, $prec) >>. Inputs: C<< p >>: integer, a prime. C<< coeffs >>: array reference of integers, 1 to 33 whole numbers. C<< a0 >>: integer, a start below C<< p^k >>. C<< k >>: integer, the digits of C<< a0 >>, with C<< p^k >> at most 2^62. C<< prec >>: integer, digits, at least 1. Returns: value object. A p-adic number with absolute precision C<< prec >>. Throws: An input is out of range, the derivative is 0, the start is not close enough to a root, or the work modulus is above 2^62.

    my $r = hensel_lift_general(5, [-4, 0, 1], 7, 2, 4);
    print $r->unit, q{ }, $r->precision, "\n";    # prints: 2 4

=head3 simple_roots

Finds every simple root in the p-adic whole numbers, with many digits. Call: C<< simple_roots($p, \@coeffs, $prec, \@out) >>. Inputs: C<< p >>: integer, a prime up to 2^20. C<< coeffs >>: array reference of integers, 1 to 33 whole numbers. C<< prec >>: integer, digits, at least 1, C<< p^prec >> at most 2^62. C<< out >>: array reference, room for C<< the number of coefficients - 1 >> roots. Returns: integer (count written). The count of roots, in order modulo C<< p >>. Double roots are skipped. Throws: An input is out of range, or every coefficient is divisible by C<< p >>.

    my @out = (0) x 2;
    my $n = simple_roots(5, [-1, 0, 1], 4, \@out);
    print join(q{ }, map { $_->unit } @out[0 .. $n - 1]), "\n";    # prints: 1 624

=head3 newton_polygon

Draws the "Newton polygon" of a polynomial: a lower outline that shows how big the roots are. Call: C<< newton_polygon($p, \@coeffs, \@out) >>. Inputs: C<< p >>: integer, a prime. C<< coeffs >>: array reference of integers, 1 to 33 whole numbers, not all 0. C<< out >>: array reference, room for C<< the number of coefficients >> corner points. Returns: integer (count written); each entry is [index, valuation]. The count of corner points written. Each is a pair (index, valuation). Throws: C<< p >> is not prime, C<< coeffs >> is empty, too long or all zero, or C<< out >> is too short.

    my @out = (0) x 3;
    my $n = newton_polygon(5, [25, 0, 1], \@out);
    print join(q{ }, map { "[@{$_}]" } @out[0 .. $n - 1]), "\n";    # prints: [0 2] [2 0]

=head3 root_valuations

Tells you the sizes of the roots of a polynomial without finding them. Call: C<< root_valuations($p, \@coeffs, \@out) >>. Inputs: C<< p >>: integer, a prime. C<< coeffs >>: array reference of integers, 1 to 33 whole numbers, not all 0. C<< out >>: array reference, room for C<< the number of coefficients >> triples. Returns: integer (count written); each entry is [numerator, denominator, multiplicity]. The count of triples (top, bottom, count): a size as a fraction and how many roots have it. Throws: C<< p >> is not prime, C<< coeffs >> is empty, too long or all zero, or C<< out >> is too short.

    my @out = (0) x 3;
    my $n = root_valuations(5, [25, 0, 1], \@out);
    print join(q{ }, map { "[@{$_}]" } @out[0 .. $n - 1]), "\n";    # prints: [1 1 2]

=head3 roots_in_zp

Finds every root in the p-adic whole numbers, even double roots. Call: C<< roots_in_zp($p, \@coeffs, $prec, \@out) >>. Inputs: C<< p >>: integer, a prime up to 2^20. C<< coeffs >>: array reference of integers, 1 to 33 whole numbers, degree at most 32. C<< prec >>: integer, digits, at least 1. C<< out >>: array reference, room for the degree many roots. Returns: integer (count written). The count of roots found. Throws: An input is out of range, every coefficient is divisible by C<< p >>, a repeated root cannot be resolved, or the work modulus is above 2^62.

    my @out = (0) x 2;
    my $n = roots_in_zp(5, [-1, 0, 1], 4, \@out);
    print join(q{ }, map { $_->unit } @out[0 .. $n - 1]), "\n";    # prints: 1 624

=head2 Math::RiceMath::Padic::Roots

Square roots, square classes and quadratic forms. See L<Math::RiceMath::Padic::Roots>.

=head3 teichmuller

Gives the "cleanest" p-adic number that has the same last digit as C<< a >>. Use it when you need a root of 1 that matches a residue. Call: C<< teichmuller($p, $a, $prec) >>. Inputs: C<< p >>: integer, a prime. C<< a >>: integer, a whole number from 0 to C<< p - 1 >>. C<< prec >>: integer, digits to keep, at least 1, C<< p^prec >> at most 2^62. Returns: value object. A p-adic number. Input 0 gives a zero. Throws: C<< p >> is not prime, C<< a >> is C<< p >> or more, C<< prec >> is 0, or C<< p^prec >> is more than 2^62.

    my $t = teichmuller(5, 2, 4);
    print $t->unit, q{ }, $t->precision, "\n";    # prints: 182 4

=head3 sqrt

Finds a square root of a p-adic number, if one exists. Call: C<< Math::RiceMath::Padic::Roots::sqrt($x) >>. Inputs: C<< x >>: value object, a p-adic number. For prime 2, it needs at least 3 good digits. Returns: value object. A root. For odd primes it keeps the precision. For prime 2 it loses one digit. Throws: C<< x >> has an odd valuation, its unit is not a square, or (prime 2) it has fewer than 3 good digits.

    my $six = from_integer(5, 6, 4);
    my $r = Math::RiceMath::Padic::Roots::sqrt(mul($six, $six));
    print $r->unit, q{ }, $r->precision, "\n";    # prints: 6 4

=head3 is_square

Tells you whether a p-adic number has a square root. Use it when you do not need the root itself. Call: C<< is_square($x) >>. Inputs: C<< x >>: value object, a p-adic number. For prime 2, it needs at least 3 good digits. Returns: integer (1 or 0). C<< true >> or C<< false >>. A zero gives C<< true >>. Throws: Prime 2 with an even valuation and fewer than 3 good digits.

    print is_square(from_integer(5, 4, 4)), q{ }, is_square(from_integer(5, 2, 4)), "\n";    # prints: 1 0

=head3 hilbert_symbol

Gives the Hilbert symbol of two numbers: C<< 1 >> if C<< a x^2 + b y^2 = 1 >> can be solved, C<< -1 >> if not. Call: C<< hilbert_symbol($a, $b) >>. Inputs: C<< a >>: value object, nonzero p-adic numbers with the same prime. For prime 2, each needs at least 3 good digits. C<< b >>: value object, nonzero p-adic numbers with the same prime. For prime 2, each needs at least 3 good digits. Returns: integer (1 or -1). C<< 1 >> or C<< -1 >>. Throws: The primes differ, a number is zero, or prime 2 has too few digits.

    print hilbert_symbol(from_integer(5, 2, 4), from_integer(5, 5, 4)), "\n";    # prints: -1

=head3 square_class

Sorts a number into its "square class": two numbers share a class when one is the other times a square. Call: C<< square_class($x) >>. Inputs: C<< x >>: value object, a nonzero p-adic number. For prime 2, it needs at least 3 good digits. Returns: integer. A small whole number that stands for the class. Throws: C<< x >> is a zero, or prime 2 has too few digits.

    print square_class(from_integer(5, 2, 4)), "\n";    # prints: 2

=head3 form_discriminant

Gives the square class of the product of the numbers on the diagonal of a quadratic form. Call: C<< form_discriminant(\@diag) >>. Inputs: C<< diag >>: array reference of value objects, 1 to 8 nonzero p-adic numbers with the same prime. For prime 2, each needs 3 good digits. Returns: integer. A small whole number (the class). Throws: C<< diag >> is empty, too long or mixes primes; an entry is zero or has too few digits; or the product is out of range.

    print form_discriminant([from_integer(5, 2, 4), from_integer(5, 3, 4)]), "\n";    # prints: 1

=head3 hasse_invariant

Gives a sign that, with the discriminant, tells quadratic forms apart. Call: C<< hasse_invariant(\@diag) >>. Inputs: C<< diag >>: array reference of value objects, 1 to 8 nonzero p-adic numbers with the same prime. For prime 2, each needs 3 good digits. Returns: integer (1 or -1). C<< 1 >> or C<< -1 >>. Throws: C<< diag >> is empty, too long or mixes primes, or an entry is zero or has too few digits.

    print hasse_invariant([from_integer(5, 2, 4), from_integer(5, 3, 4)]), "\n";    # prints: 1

=head3 is_isotropic

Tells you whether a quadratic form can be zero for some input that is not all zeros. Call: C<< is_isotropic(\@diag) >>. Inputs: C<< diag >>: array reference of value objects, 1 to 8 nonzero p-adic numbers with the same prime. For prime 2, each needs 3 good digits. Returns: integer (1 or 0). C<< true >> or C<< false >>. Throws: C<< diag >> is empty, too long or mixes primes, an entry is zero or has too few digits, or the determinant is out of range.

    print is_isotropic([from_integer(5, 1, 4), from_integer(5, -1, 4)]), "\n";    # prints: 1

=head2 Math::RiceMath::Padic::Logexp

Logarithms, powers and roots. See L<Math::RiceMath::Padic::Logexp>.

=head3 log

Gives the p-adic logarithm of a number. Use it to turn products into sums. Call: C<< Math::RiceMath::Padic::Logexp::log($x) >>. Inputs: C<< x >>: value object, a p-adic number that is not zero. Returns: value object. A p-adic number known to the relative precision of C<< x >>. Throws: C<< x >> is a zero.

    my $l = Math::RiceMath::Padic::Logexp::log(from_integer(5, 6, 4));
    print $l->valuation, q{ }, $l->unit, q{ }, $l->precision, "\n";    # prints: 1 111 3

=head3 exp

Gives the p-adic exponential of a number that is small enough to converge. Call: C<< Math::RiceMath::Padic::Logexp::exp($x) >>. Inputs: C<< x >>: value object, a p-adic number with valuation at least 1 (at least 2 for prime 2). A zero needs the same bound. Returns: value object. A unit. Its precision is the smaller of the input precision and the most that fits in 2^62. Throws: C<< x >> is outside the range where the series converges.

    my $e = Math::RiceMath::Padic::Logexp::exp(from_integer(5, 5, 4));
    print $e->unit, q{ }, $e->precision, "\n";    # prints: 2956 5

=head3 principal_unit

Strips the power of C<< p >> and the root-of-1 factor from a number, and leaves the part that is close to 1. Call: C<< principal_unit($x) >>. Inputs: C<< x >>: value object, a p-adic number that is not zero. Returns: value object. A number that is 1 modulo C<< p >> (modulo 4 for prime 2). Throws: C<< x >> is a zero.

    my $u = principal_unit(from_integer(5, 6, 4));
    print $u->unit, q{ }, $u->precision, "\n";    # prints: 6 4

=head3 unit_power

Raises a number that is close to 1 to a p-adic power, not just a whole power. Call: C<< unit_power($x, $a) >>. Inputs: C<< x >>: value object, a unit that is 1 modulo C<< p >> (modulo 4 for prime 2). C<< a >>: value object, a p-adic number with the same prime and valuation 0 or more. Returns: value object. A p-adic number. Throws: C<< x >> is not close to 1, C<< a >> has a negative valuation, or the primes differ.

    my $u = unit_power(from_integer(5, 6, 4), from_integer(5, 3, 4));
    print $u->unit, q{ }, $u->precision, "\n";    # prints: 216 4

=head3 principal_root

Finds the n-th root of a number that is close to 1. Call: C<< principal_root($x, $n) >>. Inputs: C<< x >>: value object, a unit that is 1 modulo C<< p >> (modulo 4 for prime 2). C<< n >>: integer, a whole number from 1 up, not divisible by C<< p >>. Returns: value object. The one root that is also close to 1. Throws: C<< x >> is a zero or not close to 1, or C<< n >> is 0 or divisible by C<< p >>.

    my $r = principal_root(from_integer(5, 6, 4), 3);
    print $r->unit, q{ }, $r->precision, "\n";    # prints: 486 4

=head3 nth_root_count

Counts how many n-th roots of 1 exist in the p-adic numbers. Call: C<< nth_root_count($p, $n) >>. Inputs: C<< p >>: integer, a prime up to 2^20. C<< n >>: integer, a whole number from 1 up, not divisible by C<< p >>. Returns: integer. A count. It is the greatest common divisor of C<< n >> and C<< p - 1 >> (1 for prime 2). Throws: C<< p >> is not prime or is above 2^20, or C<< n >> is 0 or divisible by C<< p >>.

    print nth_root_count(5, 2), "\n";    # prints: 2

=head3 is_nth_power

Tells you whether a number is an n-th power. Call: C<< is_nth_power($x, $n) >>. Inputs: C<< x >>: value object, a p-adic number that is not zero. The prime is at most 2^20. C<< n >>: integer, a whole number from 1 up, not divisible by the prime. Returns: integer (1 or 0). C<< true >> or C<< false >>. Throws: C<< x >> is a zero, the prime is above 2^20, or C<< n >> is 0 or divisible by the prime.

    print is_nth_power(from_integer(5, 4, 4), 2), "\n";    # prints: 1

=head3 nth_root

Finds an n-th root of a number, when one exists. Call: C<< nth_root($x, $n) >>. Inputs: C<< x >>: value object, a p-adic number that is not zero, with a valuation that C<< n >> divides. The prime is at most 2^20. C<< n >>: integer, C<< x >>: a p-adic number that is not zero, with a valuation that C<< n >> divides. The prime is at most 2^20. Returns: value object. A root with the relative precision of C<< x >>. Throws: C<< x >> is a zero or not an n-th power, the prime is above 2^20, or C<< n >> is 0 or divisible by the prime.

    my $r = nth_root(from_integer(5, 4, 4), 2);
    print $r->unit, q{ }, $r->precision, "\n";    # prints: 2 4

=head2 Math::RiceMath::Padic::Valuation

Valuations and norms. See L<Math::RiceMath::Padic::Valuation>.

=head3 valuation

Tells you how many times your prime divides a whole number. Use it when you want to know how "p-heavy" a number is. Call: C<< valuation($p, $n) >>. Inputs: C<< p >>: integer, a prime number, up to 2^64. C<< n >>: integer or decimal string, a whole number, not zero (up to 128 bits). Returns: integer (count of factors). A count of factors, 0 or more. Throws: C<< p >> is not prime, or C<< n >> is 0 (a count would never end).

    print valuation(5, 250), "\n";    # prints: 3

=head3 rational_valuation

Tells you how many times your prime divides a fraction. A negative answer means the prime divides the bottom part more often. Call: C<< rational_valuation($p, $num, $den) >>. Inputs: C<< p >>: integer, a prime. C<< num >>: integer or decimal string, whole numbers, the top and the bottom of the fraction. Neither may be 0. C<< den >>: integer or decimal string, whole numbers, the top and the bottom of the fraction. Neither may be 0. Returns: integer (may be negative). A whole number, positive, zero or negative. Throws: C<< p >> is not prime, C<< den >> is 0, or C<< num >> is 0.

    print rational_valuation(5, 3, 250), "\n";    # prints: -3

=head3 factorial_valuation

Tells you how many times your prime divides C<< n! >> (1 x 2 x ... x n). You get the answer without building the huge product. Call: C<< factorial_valuation($p, $n) >>. Inputs: C<< p >>: integer, a prime. C<< n >>: integer or decimal string, a whole number from 0 up to 2^64 - 1. Returns: Math::BigInt. A count of factors, 0 or more. Throws: C<< p >> is not prime.

    print factorial_valuation(5, 100), "\n";    # prints: 24

=head3 binomial_valuation

Tells you how many times your prime divides "n choose k", the number of ways to pick C<< k >> items from C<< n >>. Call: C<< binomial_valuation($p, $n, $k) >>. Inputs: C<< p >>: integer, a prime. C<< n >>: integer or decimal string, whole numbers with C<< k >> not larger than C<< n >>. C<< k >>: integer or decimal string, whole numbers with C<< k >> not larger than C<< n >>. Returns: Math::BigInt. A count of factors, 0 or more. Throws: C<< p >> is not prime, or C<< k >> is larger than C<< n >>.

    print binomial_valuation(5, 100, 50), "\n";

=head3 padic_abs

Tells you how "big" a fraction is when you look at it through your prime. A number with many factors of C<< p >> counts as small. Call: C<< padic_abs($p, $num, $den) >>. Inputs: C<< p >>: integer, a prime. C<< num >>: integer or decimal string, whole numbers, the top and bottom of the fraction. C<< den >>: integer or decimal string, whole numbers, the top and bottom of the fraction. Returns: array reference [numerator, denominator]. An exact fraction C<< (top, bottom) >>. Zero gives C<< (0, 1) >>. Throws: C<< p >> is not prime, C<< den >> is 0, or the answer does not fit in 128 bits.

    my $r = padic_abs(5, 3, 250);
    print "$r->[0]/$r->[1]\n";    # prints: 125/1

=head2 Math::RiceMath::Padic::Gamma

Morita gamma and factorial units. See L<Math::RiceMath::Padic::Gamma>.

=head3 morita_gamma

Gives Morita's p-adic gamma function, a smooth stand-in for the factorial on p-adic numbers. It is not the usual gamma function. Call: C<< morita_gamma($x) >>. Inputs: C<< x >>: value object, a p-adic number with a prime up to 2^20, a valuation of 0 or more, and an absolute precision of at least 1. Returns: value object. A unit (valuation 0). Its precision is capped near 2^20 residues. Throws: The prime is above 2^20, the valuation is negative, or the absolute precision is below 1.

    my $g = morita_gamma(from_integer(5, 7, 3));
    print $g->unit, q{ }, $g->precision, "\n";    # prints: 106 3

=head3 factorial_unit

Gives C<< n! >> with all factors of C<< p >> removed. Use it when only the part that C<< p >> does not divide matters. Call: C<< factorial_unit($p, $n, $prec) >>. Inputs: C<< p >>: integer, a prime up to 2^20. C<< n >>: integer or decimal string, a whole number up to 2^64 - 1. C<< prec >>: integer, digits, at least 1, with C<< p^prec >> at most 2^20. Returns: value object. A p-adic number with valuation 0 and precision C<< prec >>. Throws: C<< p >> is not prime or is above 2^20, or C<< prec >> is out of range.

    my $u = factorial_unit(5, 10, 3);
    print $u->unit, q{ }, $u->precision, "\n";    # prints: 27 3

=head3 factorial_padic

Gives C<< n! >> as a p-adic number, with both the power of C<< p >> and the digits. Call: C<< factorial_padic($p, $n, $prec) >>. Inputs: C<< p >>: integer, a prime up to 2^20. C<< n >>: integer or decimal string, a whole number. C<< prec >>: integer, digits, at least 1, with C<< p^prec >> at most 2^20. Returns: value object. A p-adic number with precision C<< prec >>. Throws: C<< p >> or C<< prec >> is out of range, or the power of C<< p >> in C<< n! >> is above 2^30.

    my $f = factorial_padic(5, 10, 3);
    print $f->valuation, q{ }, $f->unit, q{ }, $f->precision, "\n";    # prints: 2 27 3

=head3 binomial_padic

Gives "n choose k" as a p-adic number. Call: C<< binomial_padic($p, $n, $k, $prec) >>. Inputs: C<< p >>: integer, a prime up to 2^20. C<< n >>: integer or decimal string, whole numbers with C<< k >> not above C<< n >>. C<< k >>: integer or decimal string, whole numbers with C<< k >> not above C<< n >>. C<< prec >>: integer, digits, at least 1, with C<< p^prec >> at most 2^20. Returns: value object. A p-adic number with precision C<< prec >>. Throws: C<< p >> or C<< prec >> is out of range, C<< k >> is above C<< n >>, or the power of C<< p >> is above 2^30.

    my $b = binomial_padic(5, 10, 5, 3);
    print $b->valuation, q{ }, $b->unit, q{ }, $b->precision, "\n";    # prints: 0 2 3


=head1 ERRORS

A failed call throws an object. It does not return an error code. Catch it
with C<eval>, save C<$@> at once, and test it with C<isa>.

=over 4

=item L<Math::RiceMath::Padic::Error::InvalidInput>

An input is wrong. Examples: C<p> is not prime, a precision is out of range,
two numbers have different primes, or an output buffer is too short.

=item L<Math::RiceMath::Padic::Error::NoValue>

The input is valid but no result exists. Examples: the valuation of zero, a
division by zero, a number that is not a square, or too few digits.

=back

Both classes have these methods: C<kind> (C<InvalidInput> or C<NoValue>),
C<message> (the full text), C<reason> (why the call failed) and C<name> (the
wrong argument, C<InvalidInput> only). C<throw> builds the object and dies
with it. An object in a string gives its message.

=head1 NUMBER TYPES AND ACCURACY

A p-adic value is an object of L<Math::RiceMath::Padic::Padic>. A prime C<p>
must have C<p^prec> at most 2^62. Valuations stay between -2^30 and 2^30.
Give integers as Perl integers, or as decimal strings when the number is
outside the exact range of a Perl integer. Do not give floating-point numbers.
Results that can be large are L<Math::BigInt> objects. Output buffers are
array references. Polynomials are array references of 1 to 33 integers, the
constant term first.

Each result is exact. The tests compare results for equality, with no
tolerance. A value object says how many digits are known, so a result never
claims more digits than the input gives.

=head1 SEE ALSO

L<Math::RiceMath::Padic::Arith>, L<Math::RiceMath::Padic::Convert>,
L<Math::RiceMath::Padic::Expansion>, L<Math::RiceMath::Padic::Hensel>,
L<Math::RiceMath::Padic::Roots>, L<Math::RiceMath::Padic::Logexp>,
L<Math::RiceMath::Padic::Valuation>, L<Math::RiceMath::Padic::Gamma>,
L<Math::RiceMath::Padic::Padic>, L<Math::RiceMath::Padic::Error>,
L<Math::RiceMath>.

The full guide is at
L<https://github.com/ricemath/ricemath-padic/blob/HEAD/docs/perl.md>.
The project site is L<https://ricemath.com/>.

=head1 SUPPORT

Report bugs at L<https://github.com/ricemath/ricemath-padic/issues>.
Read this documentation at L<https://metacpan.org/pod/Math::RiceMath::Padic>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 COPYRIGHT AND LICENSE

Copyright (c) Kevin J. Rice. See L<https://justanyone.com>.

This library is free software. It is licensed under MIT OR Apache-2.0.

=cut
