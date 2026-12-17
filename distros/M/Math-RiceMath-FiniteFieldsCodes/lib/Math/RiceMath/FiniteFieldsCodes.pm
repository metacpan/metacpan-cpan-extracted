package Math::RiceMath::FiniteFieldsCodes;

use strict;
use warnings;
use Exporter                                 qw(import);
use Math::RiceMath::FiniteFieldsCodes::Error ();
use Math::RiceMath::FiniteFieldsCodes::Types ();
use Math::RiceMath::FiniteFieldsCodes::Field qw(is_prime);

our $VERSION = 'v0.1.2';
use Math::RiceMath::FiniteFieldsCodes::Poly
    qw(degree add sub scale mul div_rem rem monic gcd eval derivative mul_mod pow_mod);
use Math::RiceMath::FiniteFieldsCodes::Bch
    qw(bch_generator bch_dimension bch_encode bch_syndromes qr_generators cyclic_encode);
use Math::RiceMath::FiniteFieldsCodes::BchDecode qw(bch_decode);
use Math::RiceMath::FiniteFieldsCodes::Bounds
    qw(sphere_volume singleton_bound hamming_bound gilbert_varshamov_bound plotkin_bound griesmer_length);
use Math::RiceMath::FiniteFieldsCodes::Ext ();
use Math::RiceMath::FiniteFieldsCodes::Hamming
    qw(hamming_encode hamming_syndrome hamming_decode extended_hamming_encode extended_hamming_decode);
use Math::RiceMath::FiniteFieldsCodes::Irreducible
    qw(is_irreducible order_of_x is_primitive first_irreducible first_primitive count_irreducible count_primitive);
use Math::RiceMath::FiniteFieldsCodes::ReedMuller
    qw(rm_dimension rm_generator rm_encode rm_decode rm1_decode_ml rm1_decode_soft);
use Math::RiceMath::FiniteFieldsCodes::ReedSolomon qw(rs_generator rs_encode rs_syndromes);
use Math::RiceMath::FiniteFieldsCodes::RsDecode    qw(rs_decode rs_decode_erasures);
use Math::RiceMath::FiniteFieldsCodes::Sqfree
    qw(squarefree_factorization distinct_degree_factorization);
use Math::RiceMath::FiniteFieldsCodes::Factor  qw(equal_degree_factorization factor);
use Math::RiceMath::FiniteFieldsCodes::Weights qw(weight_distribution krawtchouk macwilliams);
our @EXPORT_OK = (
    @Math::RiceMath::FiniteFieldsCodes::Sqfree::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::Factor::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::Weights::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::Field::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::Poly::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::Bch::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::BchDecode::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::Bounds::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::Hamming::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::ReedMuller::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::ReedSolomon::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::RsDecode::EXPORT_OK,
    @Math::RiceMath::FiniteFieldsCodes::Irreducible::EXPORT_OK
);

1;

__END__

=head1 NAME

Math::RiceMath::FiniteFieldsCodes - Exact finite field, polynomial and error-correcting code functions in pure Perl

=head1 VERSION

This document describes version v0.1.2 of Math::RiceMath::FiniteFieldsCodes.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(is_prime hamming_encode singleton_bound);

    print 'prime: ', is_prime(17), "\n";
    print 'Hamming word: ', hamming_encode( 3, 5 ), "\n";
    print 'Singleton bound: ', singleton_bound( 2, 7, 3 ), "\n";

This program prints:

    prime: 1
    Hamming word: 45
    Singleton bound: 32

=head1 DESCRIPTION

This library does exact arithmetic with small number systems that wrap around.
It also builds codes that repair damaged data.
A code adds extra symbols to the data.
The receiver uses the extra symbols to find the damage and put the data right again.
For example, you can encode 4 data bits as 7 bits.
If the receiver gets one of the 7 bits wrong, the library finds the wrong bit and gives back the right 4 bits.

The library has prime fields, polynomials over a prime field, extension fields, irreducible and primitive polynomials, and polynomial factoring.
It also has Hamming, BCH, quadratic residue, Reed-Solomon and Reed-Muller codes, code bounds, and weight distributions.
All results are whole numbers, so they are always exact.

The module is pure Perl.
It needs no compiler and no module outside the Perl core.
It needs Perl 5.20 or newer.

=head1 INSTALLATION

Install the module from CPAN:

    cpanm Math::RiceMath::FiniteFieldsCodes

The module needs Perl 5.20 or newer.
To build it from the source folder, use these commands:

    perl Makefile.PL
    make
    make test
    make install

=head1 EXPORTS

The module exports nothing by default.
Each function in C<@EXPORT_OK> is available on request:

    use Math::RiceMath::FiniteFieldsCodes qw(is_prime hamming_encode);

All functions are also in their own sub-modules.
Use the full name for the two polynomial functions C<sub> and C<eval>, for example C<Math::RiceMath::FiniteFieldsCodes::Poly::sub>.
Perl can then not read them as keywords.

=head1 FUNCTIONS

Each function has its own section.
The classes C<Fp> and C<ExtField> are also described here.

=head2 Fp->new

Summary: Makes a number system that wraps around at a prime number. You need it first, before you do any other field work.

Call form:

    Math::RiceMath::FiniteFieldsCodes::Fp->new($p)

Inputs, domains and limits:

C<< p >>: Type: integer. Unit: none (a field number). Meaning: A prime number from 2 to 4294967295 (it must fit in 32 bits). Limits: a prime; from 2 to 4294967295.

Result: C<< Fp >> object, the field for arithmetic modulo C<< p >>.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< p >> is not a prime.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    print ref($f), q{ }, $f->modulus, "\n";

This example prints:

    Math::RiceMath::FiniteFieldsCodes::Fp 7

Method: It tests C<< p >> with a primality test and stores it.

=head2 Fp->modulus

Summary: Tells you the prime that the field wraps around at. You need it when you must loop over all numbers of the field.

Call form:

    $field->modulus()

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

Result: Integer. The prime C<< p >>.

Errors thrown:

None. This function does not throw an error for valid values.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    print $f->modulus, "\n";

This example prints:

    7

Method: It returns the stored value.

=head2 is_prime

Summary: Tells you if a number is a prime. You need it before you make a field.

Call form:

    is_prime($n)

Inputs, domains and limits:

C<< n >>: Type: integer. Unit: none (a count). Meaning: A whole number from 0 to 4294967295. Limits: from 0 to 4294967295.

Result: Integer, 1 for true and 0 for false.

Errors thrown:

None. This function does not throw an error for valid values.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(is_prime);

    print is_prime(97), q{ }, is_prime(91), "\n";

This example prints:

    1 0

Method: It uses a fixed set of bases in the Miller-Rabin test, which is exact for all 32-bit numbers.

=head2 degree

Summary: Tells you the highest power of C<< x >> in a polynomial. The zero polynomial has no degree.

Call form:

    degree(\@a)

Inputs, domains and limits:

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A list of coefficients. Limits: see the meaning.

Result: Integer, the highest power with a non-zero coefficient, or C<< undef >> for the zero polynomial.

Errors thrown:

None. This function does not throw an error for valid values.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(degree);

    print degree( [ 1, 2, 3 ] ), "\n";
    print defined degree( [ 0, 0 ] ) ? q{defined} : q{undef}, "\n";

This example prints:

    2
    undef

Method: It finds the last coefficient that is not zero.

=head2 add

Summary: Adds two polynomials.

Call form:

    add($field, \@a, \@b, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Lists of coefficients below C<< p >>. Limits: below C<< p >>.

C<< b >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Lists of coefficients below C<< p >>. Limits: below C<< p >>.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list to hold the answer. Limits: see the meaning.

Result: Integer. The length of the answer, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(add);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = (0) x 8;
    my $len = add( $f, [ 1, 2, 3 ], [ 5, 1 ], \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 3: 6,3,3

Method: It adds the coefficients one by one.

=head2 sub

Summary: Subtracts one polynomial from another.

Call form:

    Math::RiceMath::FiniteFieldsCodes::Poly::sub($field, \@a, \@b, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Lists of coefficients below C<< p >>. Limits: below C<< p >>.

C<< b >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Lists of coefficients below C<< p >>. Limits: below C<< p >>.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list to hold the answer. Limits: see the meaning.

Result: Integer. The length of the answer, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = (0) x 8;
    my $len = Math::RiceMath::FiniteFieldsCodes::Poly::sub( $f, [ 1, 2, 3 ], [ 5, 1 ], \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 3: 3,1,3

Method: It subtracts the coefficients one by one.

=head2 scale

Summary: Multiplies each coefficient of a polynomial by one number.

Call form:

    scale($field, \@a, $c, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A list of coefficients below C<< p >>. Limits: below C<< p >>.

C<< c >>: Type: integer. Unit: none (a field number). Meaning: A number below C<< p >>. Limits: below C<< p >>.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list to hold the answer. Limits: see the meaning.

Result: Integer. The length of the answer, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(scale);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = (0) x 8;
    my $len = scale( $f, [ 1, 2, 3 ], 3, \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 3: 3,6,2

Method: It multiplies each coefficient by C<< c >>.

=head2 mul

Summary: Multiplies two polynomials.

Call form:

    mul($field, \@a, \@b, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Lists of coefficients below C<< p >>. Limits: below C<< p >>.

C<< b >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Lists of coefficients below C<< p >>. Limits: below C<< p >>.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list to hold the answer. Limits: see the meaning.

Result: Integer. The length of the answer, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, the answer has a degree above 64, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(mul);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = (0) x 8;
    my $len = mul( $f, [ 1, 2, 3 ], [ 5, 1 ], \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 4: 5,4,3,3

Method: It uses the school method, with a sum for each power.

=head2 div_rem

Summary: Divides one polynomial by another and gives the quotient and the remainder. You need it for long division, as with whole numbers.

Call form:

    div_rem($field, \@a, \@b, \@quotient, \@remainder)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: The polynomial to divide. Limits: see the meaning.

C<< b >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: The divisor, not zero. Limits: not zero.

C<< quotient >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: Lists to hold the answers. Limits: see the meaning.

C<< remainder >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: Lists to hold the answers. Limits: see the meaning.

Result: A list of two integers: the length of the quotient and the length of the remainder. Each length counts coefficients; the zero polynomial has length 0.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< b >> is the zero polynomial, an input is not valid, or an output list is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(div_rem);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @q = (0) x 4;
    my @r = (0) x 4;
    my ( $ql, $rl ) = div_rem( $f, [ 1, 2, 3 ], [ 5, 1 ], \@q, \@r );
    print "q: ", join( q{,}, @q[ 0 .. $ql - 1 ] ), "\n";
    print "r: ", join( q{,}, @r[ 0 .. $rl - 1 ] ), "\n";

This example prints:

    q: 1,3
    r: 3

Method: It uses polynomial long division.

=head2 rem

Summary: Gives the remainder when you divide one polynomial by another.

Call form:

    rem($field, \@a, \@b, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: The polynomial to divide. Limits: see the meaning.

C<< b >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: The divisor, not zero. Limits: not zero.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list to hold the answer. Limits: see the meaning.

Result: Integer. The length of the remainder, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< b >> is the zero polynomial, an input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rem);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = (0) x 8;
    my $len = rem( $f, [ 1, 2, 3 ], [ 5, 1 ], \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 1: 3

Method: It does long division and keeps the remainder.

=head2 monic

Summary: Scales a polynomial so that its highest coefficient is 1. You need it to compare polynomials in a standard form.

Call form:

    monic($field, \@a, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A list of coefficients below C<< p >>. Limits: below C<< p >>.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list to hold the answer. Limits: see the meaning.

Result: Integer. The length of the answer, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(monic);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = (0) x 8;
    my $len = monic( $f, [ 1, 2, 3 ], \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 3: 5,3,1

Method: It multiplies by the inverse of the highest coefficient.

=head2 gcd

Summary: Finds the largest polynomial that divides two polynomials. You need it to find out if two polynomials share a factor.

Call form:

    gcd($field, \@a, \@b, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Lists of coefficients below C<< p >>. Limits: below C<< p >>.

C<< b >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Lists of coefficients below C<< p >>. Limits: below C<< p >>.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list to hold the answer. Limits: see the meaning.

Result: Integer. The length of the answer (a monic polynomial), written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(gcd);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = (0) x 8;
    my $len = gcd( $f, [ 5, 6, 1 ], [ 5, 1 ], \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 2: 5,1

Method: It uses the Euclidean algorithm.

=head2 eval

Summary: Puts a number into a polynomial and gives the result. You need it to check if a number is a root.

Call form:

    Math::RiceMath::FiniteFieldsCodes::Poly::eval($field, \@a, $x)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A list of coefficients below C<< p >>. Limits: below C<< p >>.

C<< x >>: Type: integer. Unit: none (a field number). Meaning: A number below C<< p >>. Limits: below C<< p >>.

Result: Integer. A number from 0 to C<< p >> - 1.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    print Math::RiceMath::FiniteFieldsCodes::Poly::eval( $f, [ 1, 2, 3 ], 2 ), "\n";

This example prints:

    3

Method: It uses Horner's rule.

=head2 derivative

Summary: Gives the slope polynomial of a polynomial, that is, its formal derivative. You need it to find repeated factors.

Call form:

    derivative($field, \@a, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A list of coefficients below C<< p >>. Limits: below C<< p >>.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list to hold the answer. Limits: see the meaning.

Result: Integer. The length of the answer, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(derivative);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = (0) x 8;
    my $len = derivative( $f, [ 1, 2, 3 ], \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 2: 2,6

Method: It multiplies each coefficient by its power and lowers the power by 1.

=head2 mul_mod

Summary: Multiplies two polynomials and keeps only the remainder after division by a third one. The answer stays small.

Call form:

    mul_mod($field, \@a, \@b, \@m, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Lists of coefficients below C<< p >>. Limits: below C<< p >>.

C<< b >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Lists of coefficients below C<< p >>. Limits: below C<< p >>.

C<< m >>: Type: array reference of integers. Unit: none (a count). Meaning: The modulus polynomial, not zero. Limits: not zero.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list to hold the answer. Limits: see the meaning.

Result: Integer. The length of the answer, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< m >> is the zero polynomial, an input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(mul_mod);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = (0) x 8;
    my $len = mul_mod( $f, [ 1, 2, 3 ], [ 5, 1 ], [ 1, 0, 1 ], \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 2: 2,1

Method: It multiplies and then takes the remainder.

=head2 pow_mod

Summary: Raises a polynomial to a large power and keeps only the remainder after division by another polynomial.

Call form:

    pow_mod($field, \@a, $e, \@m, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A list of coefficients below C<< p >>. Limits: below C<< p >>.

C<< e >>: Type: integer. Unit: none (a count). Meaning: The power, from 0 to 2^64 - 1. Limits: from 0 to 2^64 - 1.

C<< m >>: Type: array reference of integers. Unit: none (a count). Meaning: The modulus polynomial, not zero. Limits: not zero.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list to hold the answer. Limits: see the meaning.

Result: Integer. The length of the answer, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< m >> is the zero polynomial, an input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(pow_mod);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = (0) x 8;
    my $len = pow_mod( $f, [ 1, 1 ], 5, [ 1, 0, 1 ], \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 2: 3,3

Method: It uses repeated squaring with a remainder at each step.

=head2 ExtField->new

Summary: Makes a larger number system from a small field and a polynomial. You need it when a prime field is too small.

Call form:

    Math::RiceMath::FiniteFieldsCodes::ExtField->new($field, \@modulus)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< modulus >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A monic polynomial (highest coefficient 1) of degree 1 to 32 with coefficients below C<< p >>. Limits: below C<< p >>.

Result: C<< ExtField >> object, the extension field.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: The modulus is not monic, its degree is outside 1 to 32, a coefficient is not below C<< p >>, or the polynomial is not irreducible.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
    my $x = Math::RiceMath::FiniteFieldsCodes::ExtField->new( $f, [ 1, 0, 1 ] );
    print ref($x), q{ degree }, $x->degree, "\n";

This example prints:

    Math::RiceMath::FiniteFieldsCodes::ExtField degree 2

Method: It checks the polynomial and stores it.

=head2 ExtField->add

Summary: Adds two elements of an extension field.

Call form:

    $ext->add(\@a, \@b, \@out)

Inputs, domains and limits:

C<< ext >>: Type: C<< ExtField >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Elements of the field. Limits: see the meaning.

C<< b >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Elements of the field. Limits: see the meaning.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< m >> places. Limits: see the meaning.

Result: The sum, written to C<< out >>. The call returns C<< undef >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input has a wrong length or a coefficient that is not below C<< p >>, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
    my $x = Math::RiceMath::FiniteFieldsCodes::ExtField->new( $f, [ 1, 0, 1 ] );
    my @out = (0) x 2;
    $x->add( [ 1, 2 ], [ 2, 2 ], \@out );
    print join( q{,}, @out ), "\n";

This example prints:

    0,1

Method: It adds the coefficients one by one.

=head2 ExtField->sub

Summary: Subtracts one element of an extension field from another.

Call form:

    $ext->sub(\@a, \@b, \@out)

Inputs, domains and limits:

C<< ext >>: Type: C<< ExtField >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Elements of the field. Limits: see the meaning.

C<< b >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Elements of the field. Limits: see the meaning.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< m >> places. Limits: see the meaning.

Result: The difference, written to C<< out >>. The call returns C<< undef >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input has a wrong length or a coefficient that is not below C<< p >>, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
    my $x = Math::RiceMath::FiniteFieldsCodes::ExtField->new( $f, [ 1, 0, 1 ] );
    my @out = (0) x 2;
    $x->sub( [ 1, 2 ], [ 2, 2 ], \@out );
    print join( q{,}, @out ), "\n";

This example prints:

    2,0

Method: It subtracts the coefficients one by one.

=head2 ExtField->mul

Summary: Multiplies two elements of an extension field.

Call form:

    $ext->mul(\@a, \@b, \@out)

Inputs, domains and limits:

C<< ext >>: Type: C<< ExtField >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Elements of the field. Limits: see the meaning.

C<< b >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: Elements of the field. Limits: see the meaning.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< m >> places. Limits: see the meaning.

Result: The product, written to C<< out >>. The call returns C<< undef >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input has a wrong length or a coefficient that is not below C<< p >>, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
    my $x = Math::RiceMath::FiniteFieldsCodes::ExtField->new( $f, [ 1, 0, 1 ] );
    my @out = (0) x 2;
    $x->mul( [ 1, 2 ], [ 2, 2 ], \@out );
    print join( q{,}, @out ), "\n";

This example prints:

    1,0

Method: It multiplies the polynomials and takes the remainder by the modulus.

=head2 ExtField->inv

Summary: Finds the element that you multiply by the input to get 1. You need it to divide.

Call form:

    $ext->inv(\@a, \@out)

Inputs, domains and limits:

C<< ext >>: Type: C<< ExtField >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: An element of the field. Limits: see the meaning.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< m >> places. Limits: see the meaning.

Result: The inverse, written to C<< out >>. The call returns C<< undef >>.

Errors thrown:

C<< NoInverse >>: The value has no inverse. Do not use zero.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< a >> is zero, or an input is not valid.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
    my $x = Math::RiceMath::FiniteFieldsCodes::ExtField->new( $f, [ 1, 0, 1 ] );
    my @out = (0) x 2;
    $x->inv( [ 1, 2 ], \@out );
    print join( q{,}, @out ), "\n";

This example prints:

    2,2

Method: It uses the extended Euclidean algorithm for polynomials.

=head2 ExtField->pow

Summary: Multiplies an element by itself many times.

Call form:

    $ext->pow(\@a, $e, \@out)

Inputs, domains and limits:

C<< ext >>: Type: C<< ExtField >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: An element of the field. Limits: see the meaning.

C<< e >>: Type: integer. Unit: none (a count). Meaning: The power, from 0 to 2^64 - 1. Limits: from 0 to 2^64 - 1.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< m >> places. Limits: see the meaning.

Result: The power, written to C<< out >>. The call returns C<< undef >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
    my $x = Math::RiceMath::FiniteFieldsCodes::ExtField->new( $f, [ 1, 0, 1 ] );
    my @out = (0) x 2;
    $x->pow( [ 1, 2 ], 5, \@out );
    print join( q{,}, @out ), "\n";

This example prints:

    2,1

Method: It uses repeated squaring.

=head2 ExtField->frobenius

Summary: Raises an element to the power C<< p >>. This map keeps sums and products, and you need it to study roots of polynomials.

Call form:

    $ext->frobenius(\@a, \@out)

Inputs, domains and limits:

C<< ext >>: Type: C<< ExtField >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: An element of the field. Limits: see the meaning.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< m >> places. Limits: see the meaning.

Result: The element to the power C<< p >>, written to C<< out >>. The call returns C<< undef >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
    my $x = Math::RiceMath::FiniteFieldsCodes::ExtField->new( $f, [ 1, 0, 1 ] );
    my @out = (0) x 2;
    $x->frobenius( [ 1, 2 ], \@out );
    print join( q{,}, @out ), "\n";

This example prints:

    1,1

Method: It uses the power function with the exponent C<< p >>.

=head2 ExtField->trace

Summary: Gives one number of the small field that sums up an element of the large field.

Call form:

    $ext->trace(\@a)

Inputs, domains and limits:

C<< ext >>: Type: C<< ExtField >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: An element of the field. Limits: see the meaning.

Result: Integer. A number from 0 to C<< p >> - 1.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
    my $x = Math::RiceMath::FiniteFieldsCodes::ExtField->new( $f, [ 1, 0, 1 ] );
    print $x->trace( [ 1, 2 ] ), "\n";

This example prints:

    2

Method: It adds the element and its images under the Frobenius map.

=head2 ExtField->norm

Summary: Gives one number of the small field that is the product of an element and its conjugates.

Call form:

    $ext->norm(\@a)

Inputs, domains and limits:

C<< ext >>: Type: C<< ExtField >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: An element of the field. Limits: see the meaning.

Result: Integer. A number from 0 to C<< p >> - 1.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
    my $x = Math::RiceMath::FiniteFieldsCodes::ExtField->new( $f, [ 1, 0, 1 ] );
    print $x->norm( [ 1, 2 ] ), "\n";

This example prints:

    2

Method: It multiplies the element by its images under the Frobenius map.

=head2 ExtField->min_poly

Summary: Finds the smallest polynomial over the small field that has the element as a root. You need it to build BCH codes.

Call form:

    $ext->min_poly(\@a, \@out)

Inputs, domains and limits:

C<< ext >>: Type: C<< ExtField >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: An element of the field. Limits: see the meaning.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list that holds the polynomial. Limits: see the meaning.

Result: Integer. The length of the polynomial, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
    my $x = Math::RiceMath::FiniteFieldsCodes::ExtField->new( $f, [ 1, 0, 1 ] );
    my @poly = (0) x 3;
    my $len = $x->min_poly( [ 1, 2 ], \@poly );
    print "length $len: ", join( q{,}, @poly[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 3: 2,1,1

Method: It multiplies the factors C<< x >> minus each conjugate of the element.

=head2 ExtField->order

Summary: Tells you how many times you must multiply an element by itself to get 1.

Call form:

    $ext->order(\@a)

Inputs, domains and limits:

C<< ext >>: Type: C<< ExtField >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A non-zero element of the field. Limits: non-zero.

Result: C<< Math::BigInt >> object. A whole number.

Errors thrown:

C<< NoInverse >>: The value has no inverse. Do not use zero.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< a >> is zero, or an input is not valid.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes ();

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
    my $x = Math::RiceMath::FiniteFieldsCodes::ExtField->new( $f, [ 1, 0, 1 ] );
    print $x->order( [ 1, 2 ] ), "\n";

This example prints:

    8

Method: It starts from the size of the group and removes each prime factor that it can.

=head2 is_irreducible

Summary: Tells you if a polynomial can be split into smaller polynomials. You need it to check a modulus for an extension field.

Call form:

    is_irreducible($field, \@f)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< f >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A list of coefficients below C<< p >>, with degree from 1 to 64. Limits: below C<< p >>; from 1 to 64.

Result: Integer, 1 for true and 0 for false.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: The degree of C<< f >> is below 1, or a coefficient is not below C<< p >>.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(is_irreducible);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    print is_irreducible( $f, [ 1, 0, 1 ] ), q{ }, is_irreducible( $f, [ 6, 0, 1 ] ), "\n";

This example prints:

    1 0

Method: It uses the test of Rabin with powers of C<< x >>.

=head2 order_of_x

Summary: Tells you how many times you must multiply C<< x >> by itself, modulo a polynomial, to get 1.

Call form:

    order_of_x($field, \@f)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< f >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A polynomial with a non-zero constant coefficient. Limits: non-zero.

Result: Integer. A whole number.

Errors thrown:

C<< NoValue >>: No answer exists for these values. Change the inputs.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< x >> has no order modulo C<< f >>.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(order_of_x);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    print order_of_x( $f, [ 1, 0, 1 ] ), "\n";

This example prints:

    4

Method: It finds the order from the prime factors of the size of the group.

=head2 is_primitive

Summary: Tells you if a polynomial is irreducible and if its root makes every non-zero element. You need it for the longest codes.

Call form:

    is_primitive($field, \@f)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< f >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A list of coefficients below C<< p >>, with degree C<< m >> from 1 to 64. Limits: below C<< p >>; from 1 to 64.

Result: Integer, 1 for true and 0 for false.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(is_primitive);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    print is_primitive( $f, [ 1, 0, 1 ] ), q{ }, is_primitive( $f, [ 3, 1, 1 ] ), "\n";

This example prints:

    0 1

Method: It tests if C<< f >> is irreducible and if C<< x >> has the largest possible order.

=head2 first_irreducible

Summary: Finds the first irreducible polynomial of a given degree. You need it when you want some modulus and you do not mind which.

Call form:

    first_irreducible($field, $m, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< m >>: Type: integer. Unit: none (a count). Meaning: The degree, from 1 to 64. Limits: from 1 to 64.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of at least C<< m >> + 1 places. Limits: see the meaning.

Result: Integer. The length of the polynomial, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< m >> is outside 1 to 64, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(first_irreducible);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(2);
    my @out = (0) x 4;
    my $len = first_irreducible( $f, 3, \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 4: 1,1,0,1

Method: It tries monic polynomials in order and tests each one.

=head2 first_primitive

Summary: Finds the first primitive polynomial of a given degree.

Call form:

    first_primitive($field, $m, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< m >>: Type: integer. Unit: none (a count). Meaning: The degree, from 1 to 64. Limits: from 1 to 64.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of at least C<< m >> + 1 places. Limits: see the meaning.

Result: Integer. The length of the polynomial, written to C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< m >> is outside 1 to 64, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(first_primitive);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(2);
    my @out = (0) x 4;
    my $len = first_primitive( $f, 3, \@out );
    print "length $len: ", join( q{,}, @out[ 0 .. $len - 1 ] ), "\n";

This example prints:

    length 4: 1,1,0,1

Method: It tries monic polynomials in order and tests each one.

=head2 count_irreducible

Summary: Counts the monic irreducible polynomials of a given degree over the field.

Call form:

    count_irreducible($field, $m)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< m >>: Type: integer. Unit: none (a count). Meaning: The degree, from 1 to 64. Limits: from 1 to 64.

Result: C<< Math::BigInt >> object. The exact count. It is a decimal number.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< m >> is outside 1 to 64 (InvalidInput), or the count does not fit 128 bits (Overflow).

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(count_irreducible);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    print count_irreducible( $f, 2 ), "\n";

This example prints:

    21

Method: It sums the Moebius function over the divisors of C<< m >> with the powers of C<< p >>.

=head2 count_primitive

Summary: Counts the primitive polynomials of a given degree over the field.

Call form:

    count_primitive($field, $m)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< m >>: Type: integer. Unit: none (a count). Meaning: The degree, from 1 to 64, with C<< p^m - 1 >> below 2^64. Limits: from 1 to 64,; below 2.

Result: C<< Math::BigInt >> object. The exact count. It is a decimal number.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< m >> is outside its range (InvalidInput), or C<< p^m - 1 >> does not fit 64 bits (Overflow).

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(count_primitive);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    print count_primitive( $f, 2 ), "\n";

This example prints:

    8

Method: It uses the Euler totient of C<< p^m - 1 >>, divided by C<< m >>.

=head2 squarefree_factorization

Summary: Splits a polynomial into parts that have no repeated factor. You need it as the first step of factoring.

Call form:

    squarefree_factorization($field, \@f, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< f >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A non-zero polynomial. Limits: non-zero.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of factor entries. Limits: see the meaning.

Result: Integer: the number of entries written to C<< @out >>. Each entry is a hash reference with two fields: C<< poly >> (array reference of coefficients, lowest power first) and C<< multiplicity >> (integer). Give C<< @out >> 64 hash references.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(squarefree_factorization);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = map { {} } 1 .. 64;
    my $count = squarefree_factorization( $f, [ 1, 0, 6, 0, 0, 1 ], \@out );
    for my $i ( 0 .. $count - 1 ) {
        print $out[$i]{multiplicity}, q{ x }, join( q{,}, @{ $out[$i]{poly} } ), "\n";
    }

This example prints:

    1 x 2,5,3,1
    2 x 2,1

Method: It uses the derivative and the gcd, and takes the p-th root when needed.

=head2 distinct_degree_factorization

Summary: Groups the factors of a polynomial by their degree. You need it as the second step of factoring.

Call form:

    distinct_degree_factorization($field, \@f, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< f >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A non-zero polynomial without a repeated factor. Limits: non-zero.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of factor entries. Limits: see the meaning.

Result: Integer: the number of entries written to C<< @out >>. Each entry is a hash reference with two fields: C<< poly >> (array reference of coefficients, lowest power first) and C<< multiplicity >> (integer). For this call, C<< multiplicity >> is the degree of the factors in the group. Give C<< @out >> 64 hash references.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< f >> has a repeated factor, an input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(distinct_degree_factorization);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = map { {} } 1 .. 64;
    my $count = distinct_degree_factorization( $f, [ 6, 0, 0, 1 ], \@out );
    for my $i ( 0 .. $count - 1 ) {
        print $out[$i]{multiplicity}, q{ x }, join( q{,}, @{ $out[$i]{poly} } ), "\n";
    }

This example prints:

    1 x 6,0,0,1

Method: It takes the gcd of C<< f >> with C<< x >> to the power C<< p^d >> minus C<< x >>, for each degree C<< d >>.

=head2 equal_degree_factorization

Summary: Splits a polynomial whose factors all have the same degree into those factors. You need it as the last step of factoring.

Call form:

    equal_degree_factorization($field, \@f, $d, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< f >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A non-constant polynomial without a repeated factor. Limits: see the meaning.

C<< d >>: Type: integer. Unit: none (a count). Meaning: The degree of each factor, which divides the degree of C<< f >>. Limits: see the meaning.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of factor entries. Limits: see the meaning.

Result: Integer: the number of entries written to C<< @out >>. Each entry is a hash reference with two fields: C<< poly >> (array reference of coefficients, lowest power first) and C<< multiplicity >> (integer). Give C<< @out >> 64 hash references.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< f >> is constant, C<< d >> does not divide the degree of C<< f >>, the factors do not all have degree C<< d >>, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(equal_degree_factorization);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = map { {} } 1 .. 64;
    my $count = equal_degree_factorization( $f, [ 6, 0, 0, 1 ], 1, \@out );
    for my $i ( 0 .. $count - 1 ) {
        print $out[$i]{multiplicity}, q{ x }, join( q{,}, @{ $out[$i]{poly} } ), "\n";
    }

This example prints:

    1 x 3,1
    1 x 5,1
    1 x 6,1

Method: It uses the Cantor-Zassenhaus method with powers and gcds.

=head2 factor

Summary: Splits a polynomial into its irreducible parts, with the number of times each part occurs. It answers the question: what is this polynomial made of?

Call form:

    factor($field, \@f, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< f >>: Type: array reference of integers. Unit: coefficients, lowest power first. Meaning: A non-zero polynomial of degree at most 64. Limits: non-zero; at most 64.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of factor entries. Limits: see the meaning.

Result: Integer: the number of entries written to C<< @out >>. Each entry is a hash reference with two fields: C<< poly >> (array reference of coefficients, lowest power first) and C<< multiplicity >> (integer). Give C<< @out >> 64 hash references.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is not valid, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(factor);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = map { {} } 1 .. 64;
    my $count = factor( $f, [ 6, 0, 0, 1 ], \@out );
    for my $i ( 0 .. $count - 1 ) {
        print $out[$i]{multiplicity}, q{ x }, join( q{,}, @{ $out[$i]{poly} } ), "\n";
    }

This example prints:

    1 x 3,1
    1 x 5,1
    1 x 6,1

Method: It runs the three steps in order: square-free, distinct-degree and equal-degree.

=head2 hamming_encode

Summary: Turns a short message into a longer word with check bits. It lets the receiver find and repair one wrong bit.

Call form:

    hamming_encode($r, $message)

Inputs, domains and limits:

C<< r >>: Type: integer. Unit: none (a count). Meaning: The number of check bits, from 2 to 6. Limits: from 2 to 6.

C<< message >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number with C<< 2^r - r - 1 >> bits. Limits: see the meaning.

Result: Integer. A codeword of C<< 2^r - 1 >> bits.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< r >> is outside 2 to 6, or C<< message >> has too many bits.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(hamming_encode);

    print hamming_encode( 3, 5 ), "\n";

This example prints:

    45

Method: It places the data bits and sets each check bit to the parity of its group.

=head2 hamming_syndrome

Summary: Computes a check number for a received word. A zero means no error was found. Any other number is the place of the wrong bit.

Call form:

    hamming_syndrome($r, $word)

Inputs, domains and limits:

C<< r >>: Type: integer. Unit: none (a count). Meaning: From 2 to 6. Limits: from 2 to 6.

C<< word >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number with C<< 2^r - 1 >> bits. Limits: see the meaning.

Result: Integer. A number from 0 to C<< 2^r - 1 >>.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< r >> is outside 2 to 6, or C<< word >> has too many bits.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(hamming_syndrome);

    print hamming_syndrome( 3, 45 ), q{ }, hamming_syndrome( 3, 41 ), "\n";

This example prints:

    0 3

Method: It adds, with exclusive or, the positions of all bits that are set.

=head2 hamming_decode

Summary: Repairs a received word that has at most one wrong bit, and gives back the message.

Call form:

    hamming_decode($r, $word)

Inputs, domains and limits:

C<< r >>: Type: integer. Unit: none (a count). Meaning: From 2 to 6. Limits: from 2 to 6.

C<< word >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number with C<< 2^r - 1 >> bits. Limits: see the meaning.

Result: C<< BinaryDecoded >> object. Its fields are:

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< r >> is outside 2 to 6, or C<< word >> has too many bits.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(hamming_decode);

    my $d = hamming_decode( 3, 41 );
    print join( q{ }, $d->codeword, $d->message, $d->errors ), "\n";

This example prints:

    45 5 1

Method: It computes the syndrome and flips the bit that it points to.

=head2 extended_hamming_encode

Summary: Like the Hamming encoder, but it adds one more check bit. The receiver can then also see that two bits are wrong.

Call form:

    extended_hamming_encode($r, $message)

Inputs, domains and limits:

C<< r >>: Type: integer. Unit: none (a count). Meaning: From 2 to 6. Limits: from 2 to 6.

C<< message >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number with C<< 2^r - r - 1 >> bits. Limits: see the meaning.

Result: Integer. A codeword of C<< 2^r >> bits.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< r >> is outside 2 to 6, or C<< message >> has too many bits.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(extended_hamming_encode);

    print extended_hamming_encode( 3, 5 ), "\n";

This example prints:

    45

Method: It encodes with Hamming and adds an overall parity bit.

=head2 extended_hamming_decode

Summary: Repairs one wrong bit and reports when two bits are wrong, which it cannot repair.

Call form:

    extended_hamming_decode($r, $word)

Inputs, domains and limits:

C<< r >>: Type: integer. Unit: none (a count). Meaning: From 2 to 6. Limits: from 2 to 6.

C<< word >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number with C<< 2^r >> bits. Limits: see the meaning.

Result: C<< BinaryDecoded >> object. Its fields are:

Errors thrown:

C<< DecodingFailure >>: The word has more damage than the code can repair. Ask for the word again.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< r >> is outside 2 to 6, C<< word >> has too many bits, or two bits are wrong (a decoding failure).

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(extended_hamming_decode extended_hamming_encode);

    my $d = extended_hamming_decode( 3, extended_hamming_encode( 3, 5 ) ^ 4 );
    print join( q{ }, $d->codeword, $d->message, $d->errors ), "\n";

This example prints:

    45 5 1

Method: It compares the syndrome with the overall parity.

=head2 bch_generator

Summary: Gives the polynomial that all words of a BCH code share. You need it to build the code.

Call form:

    bch_generator($m, $prim, $t)

Inputs, domains and limits:

C<< m >>: Type: integer. Unit: none (a count). Meaning: From 2 to 6. Limits: from 2 to 6.

C<< prim >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A primitive polynomial of degree C<< m >>, written as bits. Limits: see the meaning.

C<< t >>: Type: integer. Unit: none (a count). Meaning: The number of bit errors to repair. Limits: see the meaning.

Result: Integer. The generator polynomial, written as bits.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< m >> is outside 2 to 6, C<< prim >> is not a primitive polynomial of degree C<< m >>, or the generator degree is not below C<< n >>.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(bch_generator);

    print bch_generator( 3, 11, 1 ), "\n";

This example prints:

    11

Method: It multiplies the minimal polynomials of the first C<< 2t >> powers of the root.

=head2 bch_dimension

Summary: Tells you how many message bits one word of a BCH code holds.

Call form:

    bch_dimension($m, $prim, $t)

Inputs, domains and limits:

C<< m >>: Type: integer. Unit: none (a count). Meaning: From 2 to 6. Limits: from 2 to 6.

C<< prim >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A primitive polynomial of degree C<< m >>. Limits: see the meaning.

C<< t >>: Type: integer. Unit: none (a count). Meaning: The number of errors to repair. Limits: see the meaning.

Result: Integer. The number of message bits, C<< n >> minus the degree of the generator.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: The code is not valid, as for the generator.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(bch_dimension);

    print bch_dimension( 3, 11, 1 ), "\n";

This example prints:

    4

Method: It subtracts the generator degree from C<< n >>.

=head2 bch_encode

Summary: Turns a message into a BCH codeword that can survive a few wrong bits.

Call form:

    bch_encode($m, $prim, $t, $message)

Inputs, domains and limits:

C<< m >>: Type: integer. Unit: none (a count). Meaning: From 2 to 6. Limits: from 2 to 6.

C<< prim >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: The prim argument.. Limits: see the meaning.

C<< t >>: Type: integer. Unit: none (a count). Meaning: The t argument.. Limits: see the meaning.

C<< message >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number below C<< 2^k >>, where C<< k >> is the dimension. Limits: below `2.

Result: Integer. A codeword of C<< n >> bits.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: The code is not valid, or the message is too large.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(bch_encode);

    print bch_encode( 3, 11, 1, 5 ), "\n";

This example prints:

    44

Method: It shifts the message, divides by the generator and appends the remainder.

=head2 bch_syndromes

Summary: Computes the check values of a received word. They are all zero when the word is a codeword.

Call form:

    bch_syndromes($m, $prim, $t, $word, \@out)

Inputs, domains and limits:

C<< m >>: Type: integer. Unit: none (a count). Meaning: From 2 to 6. Limits: from 2 to 6.

C<< prim >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: The prim argument.. Limits: see the meaning.

C<< t >>: Type: integer. Unit: none (a count). Meaning: The t argument.. Limits: see the meaning.

C<< word >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number below C<< 2^n >>. Limits: below `2.

C<< out >>: Type: array reference of integers. Unit: integers. Meaning: A list for C<< 2t >> values. Limits: see the meaning.

Result: The values, written to C<< out >>. The call returns C<< undef >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: The code is not valid, the word is too large, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(bch_encode bch_syndromes);

    my @out = (0) x 2;
    bch_syndromes( 3, 11, 1, bch_encode( 3, 11, 1, 5 ) ^ 4, \@out );
    print join( q{,}, @out ), "\n";

This example prints:

    4,6

Method: It puts the powers of the root into the word polynomial.

=head2 bch_decode

Summary: Repairs a received word that has up to C<< t >> wrong bits, and gives back the message.

Call form:

    bch_decode($m, $prim, $t, $word)

Inputs, domains and limits:

C<< m >>: Type: integer. Unit: none (a count). Meaning: From 2 to 6. Limits: from 2 to 6.

C<< prim >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: The prim argument.. Limits: see the meaning.

C<< t >>: Type: integer. Unit: none (a count). Meaning: The t argument.. Limits: see the meaning.

C<< word >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number below C<< 2^n >>. Limits: below `2.

Result: C<< BinaryDecoded >> object. Its fields are:

Errors thrown:

C<< DecodingFailure >>: The word has more damage than the code can repair. Ask for the word again.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: The code is not valid, the word is too large, or there are more than C<< t >> wrong bits.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(bch_decode bch_encode);

    my $d = bch_decode( 3, 11, 1, bch_encode( 3, 11, 1, 5 ) ^ 4 );
    print join( q{ }, $d->codeword, $d->message, $d->errors ), "\n";

This example prints:

    44 5 1

Method: It finds the error positions from the syndromes and flips those bits.

=head2 qr_generators

Summary: Gives the two generator polynomials of the binary quadratic-residue code of a prime length.

Call form:

    qr_generators($n)

Inputs, domains and limits:

C<< n >>: Type: integer. Unit: none (a count). Meaning: A prime from 7 to 63 with C<< n >> mod 8 equal to 1 or 7. Limits: a prime; from 7 to 63.

Result: A list of two integers (packed generators), the smaller first.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< n >> is not valid (InvalidInput), or the generators are not found (NoValue).

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(qr_generators);

    print join( q{,}, qr_generators(7) ), "\n";

This example prints:

    11,13

Method: It builds the generators from the quadratic residues modulo C<< n >>.

=head2 cyclic_encode

Summary: Encodes a message with a binary cyclic code that you describe by its generator polynomial.

Call form:

    cyclic_encode($n, $g, $message)

Inputs, domains and limits:

C<< n >>: Type: integer. Unit: none (a count). Meaning: From 2 to 63. Limits: from 2 to 63.

C<< g >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A packed generator that is not constant, has a degree below C<< n >> and divides C<< x^n + 1 >>. Limits: below C<< n >>.

C<< message >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number below C<< 2^(n - degree of g) >>. Limits: below `2.

Result: Integer. A codeword of C<< n >> bits.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< n >> or C<< g >> is not valid, or the message is too large.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(cyclic_encode);

    print cyclic_encode( 7, 11, 5 ), "\n";

This example prints:

    44

Method: It multiplies the message by C<< g >> and puts the check bits in the low places.

=head2 rs_generator

Summary: Gives the polynomial that all words of a Reed-Solomon code share.

Call form:

    rs_generator($field, $n, $k, $alpha, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< n >>: Type: integer. Unit: none (a count). Meaning: The length, from 2 to 64. Limits: from 2 to 64.

C<< k >>: Type: integer. Unit: none (a count). Meaning: The number of message symbols, from 1 to C<< n >> - 1. Limits: from 1 to C<< n >> - 1.

C<< alpha >>: Type: integer. Unit: none (a field number). Meaning: A number of order C<< n >>. Limits: see the meaning.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< n - k + 1 >> places. Limits: see the meaning.

Result: Integer, the length of the generator, written to C<< @out >> as coefficients. The generator has C<< n - k + 1 >> coefficients.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< n >> or C<< k >> is outside its range, C<< alpha >> is 0 or does not have order C<< n >>, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rs_generator);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @out = (0) x 3;
    my $len = rs_generator( $f, 6, 4, 3, \@out );
    print "length $len: ", join( q{,}, @out ), "\n";

This example prints:

    length 3: 6,2,1

Method: It multiplies the factors C<< x >> minus a power of C<< alpha >>.

=head2 rs_encode

Summary: Turns a message into a Reed-Solomon codeword. The check symbols come first, then the message.

Call form:

    rs_encode($field, $n, $k, $alpha, \@message, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< n >>: Type: integer. Unit: none (a count). Meaning: The n argument.. Limits: see the meaning.

C<< k >>: Type: integer. Unit: none (a count). Meaning: The k argument.. Limits: see the meaning.

C<< alpha >>: Type: integer. Unit: none (a field number). Meaning: The alpha argument.. Limits: see the meaning.

C<< message >>: Type: array reference of integers. Unit: field symbols. Meaning: C<< k >> symbols below C<< p >>. Limits: below C<< p >>.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< n >> places. Limits: see the meaning.

Result: The codeword, written to C<< out >>. The call returns C<< undef >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: The code is not valid, a symbol is not below C<< p >>, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rs_encode);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @cw = (0) x 6;
    rs_encode( $f, 6, 4, 3, [ 1, 2, 3, 4 ], \@cw );
    print join( q{,}, @cw ), "\n";

This example prints:

    1,3,1,2,3,4

Method: It divides the shifted message by the generator and subtracts the remainder.

=head2 rs_syndromes

Summary: Computes the check values of a received word. They are all zero when the word has no damage.

Call form:

    rs_syndromes($field, $n, $k, $alpha, \@word, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< n >>: Type: integer. Unit: none (a count). Meaning: The n argument.. Limits: see the meaning.

C<< k >>: Type: integer. Unit: none (a count). Meaning: The k argument.. Limits: see the meaning.

C<< alpha >>: Type: integer. Unit: none (a field number). Meaning: The alpha argument.. Limits: see the meaning.

C<< word >>: Type: array reference of integers. Unit: field symbols. Meaning: C<< n >> symbols below C<< p >>. Limits: below C<< p >>.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< n - k >> places. Limits: see the meaning.

Result: The values, written to C<< out >>. The call returns C<< undef >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: The code is not valid, the word has a wrong length or symbol, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rs_encode rs_syndromes);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @cw = (0) x 6;
    rs_encode( $f, 6, 4, 3, [ 1, 2, 3, 4 ], \@cw );
    my @syn = (0) x 2;
    rs_syndromes( $f, 6, 4, 3, \@cw, \@syn );
    print join( q{,}, @syn ), "\n";
    $cw[0] = ( $cw[0] + 1 ) % 7;
    rs_syndromes( $f, 6, 4, 3, \@cw, \@syn );
    print join( q{,}, @syn ), "\n";

This example prints:

    0,0
    1,1

Method: It puts the powers of C<< alpha >> into the word polynomial.

=head2 rs_decode

Summary: Repairs a received word that has up to C<< (n - k) / 2 >> wrong symbols.

Call form:

    rs_decode($field, $n, $k, $alpha, \@word, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< n >>: Type: integer. Unit: none (a count). Meaning: The n argument.. Limits: see the meaning.

C<< k >>: Type: integer. Unit: none (a count). Meaning: The k argument.. Limits: see the meaning.

C<< alpha >>: Type: integer. Unit: none (a field number). Meaning: The alpha argument.. Limits: see the meaning.

C<< word >>: Type: array reference of integers. Unit: field symbols. Meaning: C<< n >> symbols below C<< p >>. Limits: below C<< p >>.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< n >> places. Limits: see the meaning.

Result: Integer. The number of repaired symbols. The repaired word is in C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< DecodingFailure >>: The word has more damage than the code can repair. Ask for the word again.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: The code is not valid, the word is not valid, C<< out >> is too short, or there are too many wrong symbols (a decoding failure).

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rs_decode rs_encode);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @cw = (0) x 6;
    rs_encode( $f, 6, 4, 3, [ 1, 2, 3, 4 ], \@cw );
    $cw[0] = ( $cw[0] + 1 ) % 7;
    my @fixed = (0) x 6;
    my $changed = rs_decode( $f, 6, 4, 3, \@cw, \@fixed );
    print "changed $changed: ", join( q{,}, @fixed ), "\n";

This example prints:

    changed 1: 1,3,1,2,3,4

Method: It finds the error locator with the Berlekamp-Massey method, and finds the error values with the Forney method.

=head2 rs_decode_erasures

Summary: Repairs a Reed-Solomon word when you know which places are damaged. A known damaged place costs less than an unknown one.

Call form:

    rs_decode_erasures($field, $n, $k, $alpha, \@word, \@erasures, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< n >>: Type: integer. Unit: none (a count). Meaning: The n argument.. Limits: see the meaning.

C<< k >>: Type: integer. Unit: none (a count). Meaning: The k argument.. Limits: see the meaning.

C<< alpha >>: Type: integer. Unit: none (a field number). Meaning: The alpha argument.. Limits: see the meaning.

C<< word >>: Type: array reference of integers. Unit: field symbols. Meaning: C<< n >> symbols below C<< p >>. Limits: below C<< p >>.

C<< erasures >>: Type: array reference of integers. Unit: none. Meaning: A list of distinct damaged places counted from 0. Limits: see the meaning.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< n >> places. Limits: see the meaning.

Result: Integer. The number of repaired symbols. The repaired word is in C<< out >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: The code is not valid, an erasure place is repeated or out of range, 2 times the unknown errors plus the erasures is above C<< n - k >>, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rs_decode_erasures rs_encode);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(7);
    my @cw = (0) x 6;
    rs_encode( $f, 6, 4, 3, [ 1, 2, 3, 4 ], \@cw );
    $cw[0] = 0;
    my @fixed = (0) x 6;
    my $changed = rs_decode_erasures( $f, 6, 4, 3, \@cw, [0], \@fixed );
    print "changed $changed: ", join( q{,}, @fixed ), "\n";

This example prints:

    changed 1: 1,3,1,2,3,4

Method: It finds the error values from the syndromes with a locator that has the erasure places built in.

=head2 rm_dimension

Summary: Tells you how many message bits one word of a Reed-Muller code holds.

Call form:

    rm_dimension($r, $m)

Inputs, domains and limits:

C<< r >>: Type: integer. Unit: none (a count). Meaning: From 0 to C<< m >>. Limits: from 0 to C<< m >>.

C<< m >>: Type: integer. Unit: none (a count). Meaning: From 0 to C<< m >>. Limits: from 0 to C<< m >>.

Result: Integer. The number of message bits.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< m >> is outside 1 to 6, or C<< r >> is above C<< m >>.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rm_dimension);

    print rm_dimension( 1, 3 ), "\n";

This example prints:

    4

Method: It adds the binomial numbers of C<< m >> choose C<< i >>, for C<< i >> from 0 to C<< r >>.

=head2 rm_generator

Summary: Gives the rows that make up the code. Any sum of rows is a codeword.

Call form:

    rm_generator($r, $m, \@rows)

Inputs, domains and limits:

C<< r >>: Type: integer. Unit: none (a count). Meaning: The r argument.. Limits: see the meaning.

C<< m >>: Type: integer. Unit: none (a count). Meaning: The m argument.. Limits: see the meaning.

C<< rows >>: Type: array reference of integers. Unit: none. Meaning: A list of places for the rows. Limits: see the meaning.

Result: Integer, the number of rows C<< k >>. The rows are written to C<< @rows >> as integers of C<< 2^m >> bits.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< r >> or C<< m >> is outside its range, or C<< rows >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rm_generator);

    my @rows = (0) x 4;
    my $k = rm_generator( 1, 3, \@rows );
    print "$k rows: ", join( q{,}, @rows ), "\n";

This example prints:

    4 rows: 255,170,204,240

Method: It makes one row for each product of at most C<< r >> variables.

=head2 rm_encode

Summary: Turns a message into a Reed-Muller codeword.

Call form:

    rm_encode($r, $m, $message)

Inputs, domains and limits:

C<< r >>: Type: integer. Unit: none (a count). Meaning: The r argument.. Limits: see the meaning.

C<< m >>: Type: integer. Unit: none (a count). Meaning: The m argument.. Limits: see the meaning.

C<< message >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number below C<< 2^k >>. Limits: below `2.

Result: Integer. A codeword of C<< 2^m >> bits.

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< r >> or C<< m >> is outside its range, or the message is too large.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rm_encode);

    print rm_encode( 1, 3, 5 ), "\n";

This example prints:

    51

Method: It adds the rows of the generator that the message bits select.

=head2 rm_decode

Summary: Repairs a received word that has some wrong bits, and gives back the message.

Call form:

    rm_decode($r, $m, $word)

Inputs, domains and limits:

C<< r >>: Type: integer. Unit: none (a count). Meaning: The r argument.. Limits: see the meaning.

C<< m >>: Type: integer. Unit: none (a count). Meaning: The m argument.. Limits: see the meaning.

C<< word >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number below C<< 2^(2^m) >>. Limits: below `2.

Result: C<< BinaryDecoded >> object. Its fields are:

Errors thrown:

C<< DecodingFailure >>: The word has more damage than the code can repair. Ask for the word again.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< r >> or C<< m >> is outside its range, the word is too large, or there are too many wrong bits (a decoding failure).

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rm_decode rm_encode);

    my $d = rm_decode( 1, 3, rm_encode( 1, 3, 5 ) ^ 4 );
    print join( q{ }, $d->codeword, $d->message, $d->errors ), "\n";

This example prints:

    51 5 1

Method: It uses majority votes, one level after the other.

=head2 rm1_decode_ml

Summary: Repairs a first-order Reed-Muller word by trying all codewords and keeping the nearest one.

Call form:

    rm1_decode_ml($m, $word)

Inputs, domains and limits:

C<< m >>: Type: integer. Unit: none (a count). Meaning: From 1 to 6. Limits: from 1 to 6.

C<< word >>: Type: integer (packed bits). Unit: bits (bit i is coordinate i). Meaning: A number below C<< 2^(2^m) >>. Limits: below `2.

Result: C<< BinaryDecoded >> object. Its fields are:

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< m >> is outside 1 to 6 or the word is too large.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rm1_decode_ml rm_encode);

    my $d = rm1_decode_ml( 3, rm_encode( 1, 3, 5 ) ^ 4 );
    print join( q{ }, $d->codeword, $d->message, $d->errors ), "\n";

This example prints:

    51 5 1

Method: It uses a fast transform to find the codeword with the most agreements. A tie gives the least codeword.

=head2 rm1_decode_soft

Summary: Repairs a first-order Reed-Muller word from soft values. A soft value says how sure the receiver is about each bit.

Call form:

    rm1_decode_soft($m, \@soft)

Inputs, domains and limits:

C<< m >>: Type: integer. Unit: none (a count). Meaning: From 1 to 6. Limits: from 1 to 6.

C<< soft >>: Type: array reference of integers. Unit: none. Meaning: A list of C<< 2^m >> whole numbers whose absolute value is at most C<< 2^20 >>. Limits: at most C<< 2^20 >>.

Result: C<< BinaryDecoded >> object. Its fields are:

Errors thrown:

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< m >> is outside 1 to 6, the list has a wrong length or a value is too large.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(rm1_decode_soft);

    my $d = rm1_decode_soft( 3, [ -5, -4, -1, 5, -4, -5, 5, 4 ] );
    print join( q{ }, $d->codeword, $d->message, $d->errors ), "\n";

This example prints:

    51 5 1

Method: It uses a fast transform on the soft values and keeps the codeword with the highest score.

=head2 sphere_volume

Summary: Counts the words that differ from a given word in at most C<< r >> places.

Call form:

    sphere_volume($q, $n, $r)

Inputs, domains and limits:

C<< q >>: Type: integer. Unit: none (a count). Meaning: At least 2. Limits: at least 2.

C<< n >>: Type: integer. Unit: none (a count). Meaning: A length from 0. Limits: see the meaning.

C<< r >>: Type: integer. Unit: none (a count). Meaning: From 0 to C<< n >>. Limits: from 0 to C<< n >>.

Result: C<< Math::BigInt >> object. A whole number.

Errors thrown:

C<< Overflow >>: The exact result does not fit the checked size. Use smaller inputs.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: C<< q >> is below 2, C<< r >> is above C<< n >>, or the result is too large for a 128-bit number.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(sphere_volume);

    print sphere_volume( 2, 7, 1 ), "\n";

This example prints:

    8

Method: It sums C<< n >> choose C<< i >> times C<< (q - 1)^i >>, for C<< i >> from 0 to C<< r >>.

=head2 singleton_bound

Summary: Tells you the most codewords that a code of a given length and distance can have, by a simple rule.

Call form:

    singleton_bound($q, $n, $d)

Inputs, domains and limits:

C<< q >>: Type: integer. Unit: none (a count). Meaning: At least 2. Limits: at least 2.

C<< n >>: Type: integer. Unit: none (a count). Meaning: At least 1. Limits: at least 1.

C<< d >>: Type: integer. Unit: none (a count). Meaning: From 1 to C<< n >>. Limits: from 1 to C<< n >>.

Result: C<< Math::BigInt >> object. The largest number of codewords, C<< q^(n - d + 1) >>.

Errors thrown:

C<< Overflow >>: The exact result does not fit the checked size. Use smaller inputs.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is outside its range, or the result is too large.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(singleton_bound);

    print singleton_bound( 2, 7, 3 ), "\n";

This example prints:

    32

Method: It computes the power.

=head2 hamming_bound

Summary: Tells you the most codewords that a code can have if the spheres around the codewords must not overlap.

Call form:

    hamming_bound($q, $n, $d)

Inputs, domains and limits:

C<< q >>: Type: integer. Unit: none (a count). Meaning: At least 2. Limits: at least 2.

C<< n >>: Type: integer. Unit: none (a count). Meaning: At least 1. Limits: at least 1.

C<< d >>: Type: integer. Unit: none (a count). Meaning: From 1 to C<< n >>. Limits: from 1 to C<< n >>.

Result: C<< Math::BigInt >> object. The largest number of codewords.

Errors thrown:

C<< Overflow >>: The exact result does not fit the checked size. Use smaller inputs.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is outside its range, or the result is too large.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(hamming_bound);

    print hamming_bound( 2, 7, 3 ), "\n";

This example prints:

    16

Method: It divides C<< q^n >> by the sphere volume of radius C<< (d - 1) / 2 >>, rounded down.

=head2 gilbert_varshamov_bound

Summary: Tells you how many codewords a code can surely have. A code of this size always exists.

Call form:

    gilbert_varshamov_bound($q, $n, $d)

Inputs, domains and limits:

C<< q >>: Type: integer. Unit: none (a count). Meaning: At least 2. Limits: at least 2.

C<< n >>: Type: integer. Unit: none (a count). Meaning: At least 1. Limits: at least 1.

C<< d >>: Type: integer. Unit: none (a count). Meaning: From 1 to C<< n >>. Limits: from 1 to C<< n >>.

Result: C<< Math::BigInt >> object. A whole number.

Errors thrown:

C<< Overflow >>: The exact result does not fit the checked size. Use smaller inputs.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is outside its range, or the result is too large.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(gilbert_varshamov_bound);

    print gilbert_varshamov_bound( 2, 7, 3 ), "\n";

This example prints:

    5

Method: It divides C<< q^n >> by the sphere volume of radius C<< d - 1 >>, rounded up.

=head2 plotkin_bound

Summary: Tells you the most codewords of a binary code when the distance is large.

Call form:

    plotkin_bound($n, $d)

Inputs, domains and limits:

C<< n >>: Type: integer. Unit: none (a count). Meaning: At least 1. Limits: at least 1.

C<< d >>: Type: integer. Unit: none (a count). Meaning: From 1 to C<< n >>. Limits: from 1 to C<< n >>.

Result: C<< Math::BigInt >> object. The largest number of codewords.

Errors thrown:

C<< NoValue >>: No answer exists for these values. Change the inputs.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is outside its range, or the bound does not hold for these values.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(plotkin_bound);

    print plotkin_bound( 8, 5 ), "\n";

This example prints:

    4

Method: It uses the Plotkin formula for C<< 2d > n >>.

=head2 griesmer_length

Summary: Tells you the shortest length that a code with C<< k >> message symbols and distance C<< d >> can have.

Call form:

    griesmer_length($q, $k, $d)

Inputs, domains and limits:

C<< q >>: Type: integer. Unit: none (a count). Meaning: At least 2. Limits: at least 2.

C<< k >>: Type: integer. Unit: none (a count). Meaning: At least 1. Limits: at least 1.

C<< d >>: Type: integer. Unit: none (a count). Meaning: At least 1. Limits: at least 1.

Result: C<< Math::BigInt >> object. The least length.

Errors thrown:

C<< Overflow >>: The exact result does not fit the checked size. Use smaller inputs.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is outside its range, or the result is too large.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(griesmer_length);

    print griesmer_length( 2, 4, 3 ), "\n";

This example prints:

    7

Method: It sums C<< d >> divided by C<< q^i >>, rounded up, for C<< i >> from 0 to C<< k >> - 1.

=head2 weight_distribution

Summary: Counts how many codewords have each number of non-zero symbols. It shows how good a code is.

Call form:

    weight_distribution($field, $n, $k, \@generator, \@out)

Inputs, domains and limits:

C<< field >>: Type: C<< Fp >> object. Unit: none. Meaning: A field. Limits: see the meaning.

C<< n >>: Type: integer. Unit: none (a count). Meaning: From 1 to 64. Limits: from 1 to 64.

C<< k >>: Type: integer. Unit: none (a count). Meaning: From 1 to C<< n >>. Limits: from 1 to C<< n >>.

C<< generator >>: Type: array reference of integers. Unit: field symbols, row by row. Meaning: C<< k >> times C<< n >> symbols below C<< p >>. Limits: below C<< p >>.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< n + 1 >> places. Limits: see the meaning.

Result: The counts, written to C<< out >>. Place C<< i >> holds the number of codewords of weight C<< i >>. The call returns C<< undef >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< Overflow >>: The exact result does not fit the checked size. Use smaller inputs.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is outside its range, there are too many codewords, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(weight_distribution);

    my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(2);
    my @out = (0) x 4;
    weight_distribution( $f, 3, 2, [ 1, 0, 1, 0, 1, 1 ], \@out );
    print join( q{,}, @out ), "\n";

This example prints:

    1,0,3,0

Method: It makes every codeword from the generator rows and counts its weight.

=head2 krawtchouk

Summary: Computes a number that you need to move between a code and its dual code.

Call form:

    krawtchouk($q, $n, $j, $x)

Inputs, domains and limits:

C<< q >>: Type: integer. Unit: none (a count). Meaning: At least 2. Limits: at least 2.

C<< n >>: Type: integer. Unit: none (a count). Meaning: From 0 to 64. Limits: from 0 to 64.

C<< j >>: Type: integer. Unit: none (a count). Meaning: From 0 to C<< n >>. Limits: from 0 to C<< n >>.

C<< x >>: Type: integer. Unit: none (a field number). Meaning: From 0 to C<< n >>. Limits: from 0 to C<< n >>.

Result: C<< Math::BigInt >> object. A whole number, which can be negative.

Errors thrown:

C<< Overflow >>: The exact result does not fit the checked size. Use smaller inputs.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is outside its range, or the result is too large.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(krawtchouk);

    print krawtchouk( 2, 3, 1, 1 ), "\n";

This example prints:

    1

Method: It sums products of binomial numbers with signs.

=head2 macwilliams

Summary: Gives the weight counts of the dual code when you know the weight counts of the code.

Call form:

    macwilliams($q, $n, $k, \@a, \@out)

Inputs, domains and limits:

C<< q >>: Type: integer. Unit: none (a count). Meaning: At least 2. Limits: at least 2.

C<< n >>: Type: integer. Unit: none (a count). Meaning: From 0 to 64. Limits: from 0 to 64.

C<< k >>: Type: integer. Unit: none (a count). Meaning: The dimension. Limits: see the meaning.

C<< a >>: Type: array reference of integers. Unit: none. Meaning: The counts of the code, C<< n + 1 >> places. Limits: see the meaning.

C<< out >>: Type: array reference of integers. Unit: field numbers (below p). Meaning: A list of C<< n + 1 >> places. Limits: see the meaning.

Result: The counts of the dual code, written to C<< out >>. The call returns C<< undef >>.

Errors thrown:

C<< BufferTooSmall >>: An output list is too short. Make it longer.

C<< InvalidInput >>: An input is outside its range. Read the name and the reason in the error, and correct that input. Cause: An input is outside its range, C<< a >> is not a valid count list, or C<< out >> is too short.

Example:

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes qw(macwilliams);

    my @out = (0) x 4;
    macwilliams( 2, 3, 2, [ 1, 0, 3, 0 ], \@out );
    print join( q{,}, @out ), "\n";

This example prints:

    1,0,0,1

Method: It applies the MacWilliams transform with Krawtchouk numbers.

=head1 ERRORS

A call throws an object.
The object class derives from C<Math::RiceMath::FiniteFieldsCodes::Error>.
The classes are in C<Math::RiceMath::FiniteFieldsCodes::Error::*>:

=over 4

=item C<InvalidInput>

An input is outside its range.
The method C<name()> gives the argument and C<reason()> gives the cause.

=item C<BufferTooSmall>

An output list is too short.
The method C<name()> gives the list and C<needed()> gives the entries that it needs.

=item C<NoInverse>

A value has no inverse.

=item C<NoValue>

No answer exists for these values.
The method C<reason()> gives the cause.

=item C<Overflow>

The exact result does not fit the checked size.
The method C<reason()> gives the cause.

=item C<DecodingFailure>

A word has more damage than the code can repair.

=back

Every error has C<kind()>, the class name, and C<message()>, the text.
An error object turns into its message text when you print it.

To catch an error, run the call in C<eval>.
Save C<$@> at once.
Test it with C<ref> and C<isa>.
Do not read the message text to find the kind.
Do not use an output list after a failed call.

    my $ok = eval { Math::RiceMath::FiniteFieldsCodes::Fp->new(4); 1 };
    my $error = $@;
    if ( !$ok && ref $error
        && $error->isa('Math::RiceMath::FiniteFieldsCodes::Error::InvalidInput') ) {
        print 'bad argument: ', $error->name, "\n";
    }

=head1 NUMBER TYPES AND ACCURACY

=over 4

=item Small integers

Plain Perl integers.
Use them for counts, lengths, field numbers and packed words.

=item Large exact numbers

The bound functions, C<krawtchouk>, C<sphere_volume> and C<< ExtField->order >> return C<Math::BigInt> objects.
They keep the full exact value.
Do not turn them into floating-point numbers.

=item Exponents and counts above the Perl integer range

Pass a decimal string.
The function reads the string as an exact whole number.

=item True and false

1 and 0.

=item Polynomials and symbol lists

Array references of integers.

=item Factor entries

Hash references C<< { poly => [...], multiplicity => $count } >>.

=item Limits

C<Math::RiceMath::FiniteFieldsCodes::Types::MAX_DEGREE()> is 64 and C<MAX_LEN()> is 65.

=back

A decoder gives back a nearby codeword.
When the damage is beyond the correction radius, the decoder can fail, or it can give another codeword.

All results are exact whole numbers.
The module uses no floating-point number, no rounding and no tolerance.
The tests compare each result with a stored list of expected answers.
A test compares the text of each result for equality.
The largest error is 0 on every case that was compared.
These cases show agreement on the cases tried.
They are not a proof for all inputs.

=head1 SEE ALSO

L<Math::RiceMath::FiniteFieldsCodes::Field>, L<Math::RiceMath::FiniteFieldsCodes::Poly>,
L<Math::RiceMath::FiniteFieldsCodes::Ext>, L<Math::RiceMath::FiniteFieldsCodes::Irreducible>,
L<Math::RiceMath::FiniteFieldsCodes::Sqfree>, L<Math::RiceMath::FiniteFieldsCodes::Factor>,
L<Math::RiceMath::FiniteFieldsCodes::Hamming>, L<Math::RiceMath::FiniteFieldsCodes::Bch>,
L<Math::RiceMath::FiniteFieldsCodes::BchDecode>, L<Math::RiceMath::FiniteFieldsCodes::ReedSolomon>,
L<Math::RiceMath::FiniteFieldsCodes::RsDecode>, L<Math::RiceMath::FiniteFieldsCodes::ReedMuller>,
L<Math::RiceMath::FiniteFieldsCodes::Bounds>, L<Math::RiceMath::FiniteFieldsCodes::Weights>,
L<Math::RiceMath::FiniteFieldsCodes::Error>, L<Math::RiceMath::FiniteFieldsCodes::Types>,
L<Math::RiceMath>.

Full documentation: L<https://github.com/ricemath/ricemath-finite-fields-codes/blob/HEAD/docs/perl.md>.
Project home: L<https://ricemath.com/>.

=head1 SUPPORT

Report bugs and ask questions at L<https://github.com/ricemath/ricemath-finite-fields-codes/issues>.
Read the module page at L<https://metacpan.org/pod/Math::RiceMath::FiniteFieldsCodes>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) Kevin J. Rice.
See L<https://justanyone.com>.

This library is free software.
You can use it under the terms of MIT OR Apache-2.0.

=cut
