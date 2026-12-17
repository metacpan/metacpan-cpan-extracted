package Math::RiceMath::Sequences;

use strict;
use warnings;
use Exporter 'import';

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(totient mobius divisor_count divisor_sigma omega big_omega
    berlekamp_massey binomial catalan bell stirling2 stirling1
    factorial double_factorial subfactorial polygonal pyramidal polygonal_index
    euler_transform inverse_euler_transform fibonacci lucas fibonacci_into fibonacci_index
    guess_linear_recurrence linear_recurrence_nth linear_recurrence_nth_mod
    partitions_into distinct_partitions_into is_prime next_prime prev_prime primes_into nth_prime
    binomial_transform inverse_binomial_transform mobius_transform inverse_mobius_transform);

use Math::RiceMath::Sequences::Error ();
use Math::RiceMath::Sequences::Uint  ();
use Math::RiceMath::Sequences::Arithmetic
    qw(totient mobius divisor_count divisor_sigma omega big_omega);
use Math::RiceMath::Sequences::BerlekampMassey qw(berlekamp_massey);
use Math::RiceMath::Sequences::Combinatorial   qw(binomial catalan bell stirling2 stirling1);

use Math::RiceMath::Sequences::Elementary
    qw(factorial double_factorial subfactorial polygonal pyramidal polygonal_index);
use Math::RiceMath::Sequences::EulerTransform   qw(euler_transform inverse_euler_transform);
use Math::RiceMath::Sequences::Fibonacci        qw(fibonacci lucas fibonacci_into fibonacci_index);
use Math::RiceMath::Sequences::Guess            qw(guess_linear_recurrence);
use Math::RiceMath::Sequences::LinearRecurrence qw(linear_recurrence_nth linear_recurrence_nth_mod);

use Math::RiceMath::Sequences::Partitions qw(partitions_into distinct_partitions_into);
use Math::RiceMath::Sequences::Primes     qw(is_prime next_prime prev_prime primes_into nth_prime);
use Math::RiceMath::Sequences::Transform
    qw(binomial_transform inverse_binomial_transform mobius_transform inverse_mobius_transform);

1;

__END__

=head1 NAME

Math::RiceMath::Sequences - exact integer sequences, counting functions and recurrences

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Sequences qw(fibonacci binomial totient);
    print fibonacci(20), "\n";      # 6765
    print binomial(12, 5), "\n";    # 792
    print totient(12), "\n";        # 4

=head1 DESCRIPTION

This library calculates integer sequences, counting functions and prime numbers. It also
transforms sequences and finds or evaluates linear recurrences. Every successful result is
exact. Results have fixed integer ranges. The library is pure Perl. It has no runtime dependency
outside the Perl core.

=head1 INSTALLATION

Use Perl 5.20 or later. Install from CPAN with:

    cpanm Math::RiceMath::Sequences

To build from a source distribution, run:

    perl Makefile.PL
    make
    make test
    make install

Tests require L<Test2::V0>. Runtime use needs no compiler or native library.

=head1 EXPORTS

Nothing is exported by default. Request names from C<@EXPORT_OK>:

    use Math::RiceMath::Sequences qw(fibonacci binomial);

All names under L</FUNCTIONS> are in C<@EXPORT_OK>.
You can also call a function with its full package name.

=head1 FUNCTIONS

The call forms below use the full package name. Import a name to omit the prefix.
All quantities are dimensionless integers. See L</NUMBER TYPES AND ACCURACY>
for the integer ranges and storage rules. In the error notes, C<Error::>
means C<Math::RiceMath::Sequences::Error::>.

=head2 fibonacci

Tells you the n-th Fibonacci number.

B<Call:> C<< Math::RiceMath::Sequences::fibonacci($n) >>.

B<Inputs:> C<n> is a u32 index, from 0 to 2^32 - 1. F(0) is 0 and F(1) is 1. Terms through
n = 186 fit u128.

B<Result:> decimal string (u128): the exact unsigned term. This is the Fibonacci number F(n).

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. C<< Error::Overflow >>: A result or checked intermediate value is outside its integer
range.

    print Math::RiceMath::Sequences::fibonacci(20), "\n";

Output: C<< 6765 >>.

=head2 lucas

Tells you the n-th Lucas number.

B<Call:> C<< Math::RiceMath::Sequences::lucas($n) >>.

B<Inputs:> C<n> is a u32 index, from 0 to 2^32 - 1. L(0) is 2 and L(1) is 1. The result
uses u128.

B<Result:> decimal string (u128): the exact unsigned term. This is the Lucas number L(n).

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. C<< Error::Overflow >>: A result or checked intermediate value is outside its integer
range.

    print Math::RiceMath::Sequences::lucas(10), "\n";

Output: C<< 123 >>.

=head2 fibonacci_into

Fills a list with the first Fibonacci numbers.

B<Call:> C<< Math::RiceMath::Sequences::fibonacci_into(\@out) >>.

B<Inputs:> C<out> is an array reference of u128 decimal strings. Its length is the number
of terms. Empty is valid. At most 187 terms fit.

B<Result:> No scalar result. out holds the terms in order. C<< out[i] >> holds F(i) for each
place i.

B<Errors:> C<< Error::Overflow >>: A result or checked intermediate value is outside its
integer range.

    my @out = (0) x 5;
    Math::RiceMath::Sequences::fibonacci_into( \@out );
    print join( q{ }, @out ), "\n";

Output: C<< 0 1 1 2 3 >>.

=head2 fibonacci_index

Tells you if a number is a Fibonacci number, and which one.

B<Call:> C<< Math::RiceMath::Sequences::fibonacci_index($x) >>.

B<Inputs:> C<x> is a u128 integer, from 0 to 2^128 - 1.

B<Result:> integer or undef: the first matching index, or undef; one maps to index one. The
function returns the matching index when x is the Fibonacci number F(n), and no match otherwise.

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. Supply an exact integer in range.

    print Math::RiceMath::Sequences::fibonacci_index(55), "\n";

Output: C<< 10 >>.

=head2 binomial

Tells you how many ways exist to pick k things from n things when the order does not matter.

B<Call:> C<< Math::RiceMath::Sequences::binomial($n, $k) >>.

B<Inputs:> C<n> and C<k> are u64 integers, from 0 to 2^64 - 1. C<n> is the number of
things. C<k> is the number to pick. When k exceeds n, the result is zero.

B<Result:> decimal string (u128): the number of choices. This is the binomial coefficient C(n,
k).

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. C<< Error::Overflow >>: A result or checked intermediate value is outside its integer
range.

    print Math::RiceMath::Sequences::binomial(12, 5), "\n";

Output: C<< 792 >>.

=head2 catalan

Tells you the n-th Catalan number.

B<Call:> C<< Math::RiceMath::Sequences::catalan($n) >>.

B<Inputs:> C<n> is a u32 index, from 0 to 2^32 - 1. Values above 1000 always overflow.

B<Result:> decimal string (u128): the exact unsigned term. This is the Catalan number C(n).

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. C<< Error::Overflow >>: A result or checked intermediate value is outside its integer
range.

    print Math::RiceMath::Sequences::catalan(5), "\n";

Output: C<< 42 >>.

=head2 bell

Tells you how many ways exist to split a set of n things into groups.

B<Call:> C<< Math::RiceMath::Sequences::bell($n) >>.

B<Inputs:> C<n> is a u32 set size, from 0 to 2^32 - 1. Values of 64 or more always
overflow.

B<Result:> decimal string (u128): the exact unsigned term. This is the Bell number B(n).

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. C<< Error::Overflow >>: A result or checked intermediate value is outside its integer
range.

    print Math::RiceMath::Sequences::bell(5), "\n";

Output: C<< 52 >>.

=head2 stirling2

Tells you how many ways exist to split n things into exactly k non-empty groups.

B<Call:> C<< Math::RiceMath::Sequences::stirling2($n, $k) >>.

B<Inputs:> C<n> is the number of things, from 0 to 65535. C<k> is a u32 number of groups,
from 0 to 2^32 - 1. When k exceeds n, the result is zero.

B<Result:> decimal string (u128): the exact count. This is the Stirling number of the second
kind S(n, k).

B<Errors:> C<< Error::InvalidInput >>: n is above 65535. Use n <= 65535. A scalar outside
its stated integer range also gives this error. C<< Error::Overflow >>: A result or checked
intermediate value is outside its integer range.

    print Math::RiceMath::Sequences::stirling2(6, 3), "\n";

Output: C<< 90 >>.

=head2 stirling1

Tells you how many ways exist to seat n people at k round tables.

B<Call:> C<< Math::RiceMath::Sequences::stirling1($n, $k) >>.

B<Inputs:> C<n> is the number of things, from 0 to 65535. C<k> is a u32 number of cycles,
from 0 to 2^32 - 1. When k exceeds n, the result is zero.

B<Result:> decimal string (u128): the exact count. This is the unsigned Stirling number of the
first kind c(n, k).

B<Errors:> C<< Error::InvalidInput >>: n is above 65535. Use n <= 65535. A scalar outside
its stated integer range also gives this error. C<< Error::Overflow >>: A result or checked
intermediate value is outside its integer range.

    print Math::RiceMath::Sequences::stirling1(6, 3), "\n";

Output: C<< 225 >>.

=head2 factorial

Tells you the product of all whole numbers from 1 up to n.

B<Call:> C<< Math::RiceMath::Sequences::factorial($n) >>.

B<Inputs:> C<n> is a u32 integer, from 0 to 2^32 - 1. 0! is 1. The last fit is 34! for
u128.

B<Result:> decimal string (u128): the exact unsigned term. n!

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. C<< Error::Overflow >>: A result or checked intermediate value is outside its integer
range.

    print Math::RiceMath::Sequences::factorial(10), "\n";

Output: C<< 3628800 >>.

=head2 double_factorial

Tells you the product of n, n-2, n-4 and so on, down to 1 or 2.

B<Call:> C<< Math::RiceMath::Sequences::double_factorial($n) >>.

B<Inputs:> C<n> is a u32 integer, from 0 to 2^32 - 1. 0!! is 1.

B<Result:> decimal string (u128): the exact unsigned term. n!!

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. C<< Error::Overflow >>: A result or checked intermediate value is outside its integer
range.

    print Math::RiceMath::Sequences::double_factorial(9), "\n";

Output: C<< 945 >>.

=head2 subfactorial

Tells you how many ways exist to put n things in a new order so that none stays in its old
place.

B<Call:> C<< Math::RiceMath::Sequences::subfactorial($n) >>.

B<Inputs:> C<n> is a u32 integer, from 0 to 2^32 - 1.

B<Result:> decimal string (u128): the exact unsigned term. This is the subfactorial !n.

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. C<< Error::Overflow >>: A result or checked intermediate value is outside its integer
range.

    print Math::RiceMath::Sequences::subfactorial(6), "\n";

Output: C<< 265 >>.

=head2 polygonal

Tells you the n-th number of a polygon family.

B<Call:> C<< Math::RiceMath::Sequences::polygonal($s, $n) >>.

B<Inputs:> C<s> is a u32 number of sides, from 3 to 2^32 - 1. C<n> is a u64 index, from 0
to 2^64 - 1.

B<Result:> decimal string (u128): the exact dot count. This is the n-th s-gonal number.

B<Errors:> C<< Error::InvalidInput >>: s is below 3. Use at least three sides. A scalar
outside its stated integer range also gives this error. C<< Error::Overflow >>: A result or
checked intermediate value is outside its integer range.

    print Math::RiceMath::Sequences::polygonal(4, 5), "\n";

Output: C<< 25 >>.

=head2 pyramidal

Tells you how many dots stand in a pyramid with n layers when each layer is a polygon.

B<Call:> C<< Math::RiceMath::Sequences::pyramidal($s, $n) >>.

B<Inputs:> C<s> is a u32 number of sides, from 3 to 2^32 - 1. C<n> is a u64 number of
layers, from 0 to 2^64 - 1. Zero layers give zero.

B<Result:> decimal string (u128): the exact dot count. This is the s-gonal pyramidal number.

B<Errors:> C<< Error::InvalidInput >>: s is below 3. Use at least three sides. A scalar
outside its stated integer range also gives this error. C<< Error::Overflow >>: A result or
checked intermediate value is outside its integer range.

    print Math::RiceMath::Sequences::pyramidal(4, 5), "\n";

Output: C<< 55 >>.

=head2 polygonal_index

Tells you if a number is a polygon number for a given number of sides, and which one.

B<Call:> C<< Math::RiceMath::Sequences::polygonal_index($s, $x) >>.

B<Inputs:> C<s> is a u32 number of sides, from 3 to 2^32 - 1. C<x> is a u64 number to test,
from 0 to 2^64 - 1.

B<Result:> decimal index string or undef: the matching index, or undef; zero maps to zero. The
function returns the matching index when x is the n-th s-gonal number, and no match otherwise.

B<Errors:> C<< Error::InvalidInput >>: s is below 3. Use at least three sides. A scalar
outside its stated integer range also gives this error.

    print Math::RiceMath::Sequences::polygonal_index(4, 25), "\n";

Output: C<< 5 >>.

=head2 partitions_into

Fills a list with the number of ways to write each whole number as a sum of smaller whole
numbers.

B<Call:> C<< Math::RiceMath::Sequences::partitions_into(\@out) >>.

B<Inputs:> C<out> is an array reference of u128 decimal strings. Its length is the number
of terms, so the largest n is length minus 1. Empty is valid. At most 1459 terms
fit u128.

B<Result:> No scalar result. out holds the terms in order. C<< out[n] >> holds p(n), the number
of partitions of n.

B<Errors:> C<< Error::Overflow >>: A result or checked intermediate value is outside its
integer range.

    my @out = (0) x 5;
    Math::RiceMath::Sequences::partitions_into( \@out );
    print join( q{ }, @out ), "\n";

Output: C<< 1 1 2 3 5 >>.

=head2 distinct_partitions_into

Fills a list with the number of ways to write each whole number as a sum of different whole
numbers.

B<Call:> C<< Math::RiceMath::Sequences::distinct_partitions_into(\@out) >>.

B<Inputs:> C<out> is an array reference of u128 decimal strings. Its length is the number
of terms. Empty is valid. At most 2822 terms fit u128.

B<Result:> No scalar result. out holds the terms in order. C<< out[n] >> holds q(n), the number
of partitions of n into different parts.

B<Errors:> C<< Error::Overflow >>: A result or checked intermediate value is outside its
integer range.

    my @out = (0) x 5;
    Math::RiceMath::Sequences::distinct_partitions_into( \@out );
    print join( q{ }, @out ), "\n";

Output: C<< 1 1 1 2 2 >>.

=head2 is_prime

Tells you if a number is prime.

B<Call:> C<< Math::RiceMath::Sequences::is_prime($n) >>.

B<Inputs:> C<< n >>: C<< u64 integer >>; number to test; 0 to 2^64 - 1. C<< n >>: any u64 value.
Numbers below 2 are not prime.

B<Result:> boolean scalar: true for a prime, false otherwise. A true or false scalar. The answer
is exact for every u64.

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. Supply an exact integer in range.

    print Math::RiceMath::Sequences::is_prime(97), "\n";

Output: C<< 1 >>.

=head2 next_prime

Tells you the first prime above a number.

B<Call:> C<< Math::RiceMath::Sequences::next_prime($n) >>.

B<Inputs:> C<< n >>: C<< u64 integer >>; number to test; 0 to 2^64 - 1. C<< n >>: any u64 value.
The answer is above n, also when n is prime.

B<Result:> decimal string (u64): the strict neighboring prime. This is the smallest prime above
n.

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. C<< Error::Overflow >>: No larger prime fits u64. Use n below 18446744073709551557.

    print Math::RiceMath::Sequences::next_prime(100), "\n";

Output: C<< 101 >>.

=head2 prev_prime

Tells you the last prime below a number.

B<Call:> C<< Math::RiceMath::Sequences::prev_prime($n) >>.

B<Inputs:> C<< n >>: C<< u64 integer >>; number to test; 0 to 2^64 - 1. C<< n >>: a u64 value of
at least 3.

B<Result:> decimal string (u64): the strict neighboring prime. This is the largest prime below
n.

B<Errors:> C<< Error::InvalidInput >>: A scalar argument is not an integer in its stated
range. C<< Error::NoValue >>: n is 2 or less. Use n >= 3 to get a prime below n.

    print Math::RiceMath::Sequences::prev_prime(100), "\n";

Output: C<< 97 >>.

=head2 primes_into

Fills a list with the first primes in order.

B<Call:> C<< Math::RiceMath::Sequences::primes_into(\@out) >>.

B<Inputs:> C<< out >>: C<< array reference of u64 integers >>; output buffer; empty is allowed;
length is the number of terms. C<< out >>: a buffer that you give. Its length is the number of
primes, not a limit on their size.

B<Result:> No scalar result. out holds the terms in order. C<< out[i] >> holds the (i+1)-th
prime, so C<< out[0] >> is 2.

B<Errors:> No errors for inputs of the stated types.

    my @out = (0) x 5;
    Math::RiceMath::Sequences::primes_into( \@out );
    print join( q{ }, @out ), "\n";

Output: C<< 2 3 5 7 11 >>.

=head2 nth_prime

Tells you the n-th prime.

B<Call:> C<< Math::RiceMath::Sequences::nth_prime($n) >>.

B<Inputs:> C<< n >>: C<< u32 integer >>; prime index, starting at one; 1 to 2^32 - 1. C<< n >>:
the place, 1 to 2^32 - 1.

B<Result:> decimal string (u64): the prime at index n. This is the n-th prime.

B<Errors:> C<< Error::InvalidInput >>: n is zero. Use a one-based index of at least 1. A
scalar outside its stated integer range also gives this error. C<< Error::Overflow >>: A
result or checked intermediate value is outside its integer range.

    print Math::RiceMath::Sequences::nth_prime(10), "\n";

Output: C<< 29 >>.

=head2 totient

Tells you how many numbers from 1 to n share no factor with n.

B<Call:> C<< Math::RiceMath::Sequences::totient($n) >>.

B<Inputs:> C<< n >>: C<< u64 integer >>; number to factor; 1 to 2^64 - 1. C<< n >>: 1 to 2^64 -
1. totient(1) is 1.

B<Result:> decimal string (u64): the count. Euler's totient of n.

B<Errors:> C<< Error::InvalidInput >>: n is zero. Use a positive integer n. A scalar outside
its stated integer range also gives this error.

    print Math::RiceMath::Sequences::totient(12), "\n";

Output: C<< 4 >>.

=head2 mobius

Tells you 0 if a square divides n.

B<Call:> C<< Math::RiceMath::Sequences::mobius($n) >>.

B<Inputs:> C<< n >>: C<< u64 integer >>; number to factor; 1 to 2^64 - 1. C<< n >>: 1 to 2^64 -
1.

B<Result:> integer: the Moebius value, -1, 0, or 1. This is the Moebius value: -1, 0 or 1.

B<Errors:> C<< Error::InvalidInput >>: n is zero. Use a positive integer n. A scalar outside
its stated integer range also gives this error.

    print Math::RiceMath::Sequences::mobius(12), "\n";

Output: C<< 0 >>.

=head2 divisor_count

Tells you how many numbers divide n with no remainder.

B<Call:> C<< Math::RiceMath::Sequences::divisor_count($n) >>.

B<Inputs:> C<< n >>: C<< u64 integer >>; number to factor; 1 to 2^64 - 1. C<< n >>: 1 to 2^64 -
1.

B<Result:> decimal string (u64): the count. This is the number of divisors of n.

B<Errors:> C<< Error::InvalidInput >>: n is zero. Use a positive integer n. A scalar outside
its stated integer range also gives this error.

    print Math::RiceMath::Sequences::divisor_count(12), "\n";

Output: C<< 6 >>.

=head2 divisor_sigma

Tells you the sum of the k-th powers of all divisors of n.

B<Call:> C<< Math::RiceMath::Sequences::divisor_sigma($k, $n) >>.

B<Inputs:> C<< k >>: C<< u32 integer >>; power of each divisor; 0 to 2^32 - 1. C<< n >>: C<< u64
integer >>; number to factor; 1 to 2^64 - 1. C<< k >>: the power, 0 to 2^32 - 1. C<< n >>: 1 to
2^64 - 1.

B<Result:> decimal string (u128): the sum of divisor powers. This is the sum of d to the power
k, over all divisors d of n.

B<Errors:> C<< Error::InvalidInput >>: n is zero. Use a positive integer n. A scalar outside
its stated integer range also gives this error. C<< Error::Overflow >>: A result or checked
intermediate value is outside its integer range.

    print Math::RiceMath::Sequences::divisor_sigma(1, 12), "\n";

Output: C<< 28 >>.

=head2 omega

Tells you how many different primes divide n.

B<Call:> C<< Math::RiceMath::Sequences::omega($n) >>.

B<Inputs:> C<< n >>: C<< u64 integer >>; number to factor; 1 to 2^64 - 1. C<< n >>: 1 to 2^64 -
1.

B<Result:> integer: the prime-factor count. This is the number of different prime factors.

B<Errors:> C<< Error::InvalidInput >>: n is zero. Use a positive integer n. A scalar outside
its stated integer range also gives this error.

    print Math::RiceMath::Sequences::omega(12), "\n";

Output: C<< 2 >>.

=head2 big_omega

Tells you how many prime factors n has when you count repeats.

B<Call:> C<< Math::RiceMath::Sequences::big_omega($n) >>.

B<Inputs:> C<< n >>: C<< u64 integer >>; number to factor; 1 to 2^64 - 1. C<< n >>: 1 to 2^64 -
1.

B<Result:> integer: the prime-factor count. This is the number of prime factors with repeats.

B<Errors:> C<< Error::InvalidInput >>: n is zero. Use a positive integer n. A scalar outside
its stated integer range also gives this error.

    print Math::RiceMath::Sequences::big_omega(12), "\n";

Output: C<< 3 >>.

=head2 binomial_transform

Turns one list of numbers into another with binomial weights.

B<Call:> C<< Math::RiceMath::Sequences::binomial_transform(\@a, \@out) >>.

B<Inputs:> C<< a >>: C<< array reference of i128 integers >>; input terms; N is their count;
each term is i128; N <= 128. C<< out >>: C<< array reference of i128 integers >>; output terms;
length >= N. C<< a >>: the input terms, at most 128 whole numbers (i128). C<< out >>: a buffer
that is at least as long as C<< a >>.

B<Result:> No scalar result. The first N entries of out hold signed i128 terms. C<< out >> holds
the transformed terms.

B<Errors:> C<< Error::InvalidInput >>: a has more than 128 terms, or out is too short. Use
at most 128 terms and an output buffer of length N. C<< Error::Overflow >>: A result or
checked intermediate value is outside its integer range.

    my @out = (0) x 4;
    Math::RiceMath::Sequences::binomial_transform( [ 1, 1, 1, 1 ], \@out );
    print join( q{ }, @out ), "\n";

Output: C<< 1 2 4 8 >>.

=head2 inverse_binomial_transform

Undoes the binomial transform.

B<Call:> C<< Math::RiceMath::Sequences::inverse_binomial_transform(\@a, \@out) >>.

B<Inputs:> C<< a >>: C<< array reference of i128 integers >>; input terms; N is their count;
each term is i128; N <= 128. C<< out >>: C<< array reference of i128 integers >>; output terms;
length >= N. C<< a >>: the input terms, at most 128 whole numbers (i128). C<< out >>: a buffer
that is at least as long as C<< a >>.

B<Result:> No scalar result. The first N entries of out hold signed i128 terms. C<< out >> holds
the original terms.

B<Errors:> C<< Error::InvalidInput >>: a has more than 128 terms, or out is too short. Use
at most 128 terms and an output buffer of length N. C<< Error::Overflow >>: A result or
checked intermediate value is outside its integer range.

    my @out = (0) x 4;
    Math::RiceMath::Sequences::inverse_binomial_transform( [ 1, 2, 4, 8 ], \@out );
    print join( q{ }, @out ), "\n";

Output: C<< 1 1 1 1 >>.

=head2 mobius_transform

Turns a list into a new list by a signed sum over the divisors of each place.

B<Call:> C<< Math::RiceMath::Sequences::mobius_transform(\@a, \@out) >>.

B<Inputs:> C<< a >>: C<< array reference of i128 integers >>; input terms; N is their count;
each term is i128. C<< out >>: C<< array reference of i128 integers >>; output terms; length >=
N. C<< a >>: the input terms, indexed from 1 (C<< a[0] >> is the first term). C<< out >>: a
buffer that is at least as long as C<< a >>.

B<Result:> No scalar result. The first N entries of out hold signed i128 terms. C<< out >> holds
the transformed terms.

B<Errors:> C<< Error::InvalidInput >>: out is too short. Give it at least N entries. C<<
Error::Overflow >>: A result or checked intermediate value is outside its integer range.

    my @out = (0) x 4;
    Math::RiceMath::Sequences::mobius_transform( [ 1, 1, 1, 1 ], \@out );
    print join( q{ }, @out ), "\n";

Output: C<< 1 0 0 0 >>.

=head2 inverse_mobius_transform

Turns a list into a new list by adding the terms at the divisors of each place.

B<Call:> C<< Math::RiceMath::Sequences::inverse_mobius_transform(\@a, \@out) >>.

B<Inputs:> C<< a >>: C<< array reference of i128 integers >>; input terms; N is their count;
each term is i128. C<< out >>: C<< array reference of i128 integers >>; output terms; length >=
N. C<< a >>: the input terms, indexed from 1. C<< out >>: a buffer that is at least as long as
C<< a >>.

B<Result:> No scalar result. The first N entries of out hold signed i128 terms. C<< out >> holds
the summed terms.

B<Errors:> C<< Error::InvalidInput >>: out is too short. Give it at least N entries. C<<
Error::Overflow >>: A result or checked intermediate value is outside its integer range.

    my @out = (0) x 4;
    Math::RiceMath::Sequences::inverse_mobius_transform( [ 1, 1, 1, 1 ], \@out );
    print join( q{ }, @out ), "\n";

Output: C<< 1 2 2 3 >>.

=head2 euler_transform

Turns a list of counts into the list of counts of the whole.

B<Call:> C<< Math::RiceMath::Sequences::euler_transform(\@a, \@out, \@work) >>.

B<Inputs:> C<< a >>: C<< array reference of i128 integers >>; input terms; N is their count;
each term is i128. C<< out >>: C<< array reference of i128 integers >>; output terms; length >=
N. C<< work >>: C<< array reference of i128 integers >>; scratch buffer; length >= N. C<< a >>:
the input terms, indexed from 1 (C<< a[0] >> is the first term). C<< out >>: a buffer at least
as long as C<< a >>. C<< work >>: a scratch buffer at least as long as C<< a >>.

B<Result:> No scalar result. The first N entries of out hold signed i128 terms. C<< out[0] >>
holds the first output term (index 1).

B<Errors:> C<< Error::InvalidInput >>: out or work is too short. Give each at least N
entries. C<< Error::Overflow >>: A result or checked intermediate value is outside its
integer range.

    my @out = (0) x 4;
    my @work = (0) x 4;
    Math::RiceMath::Sequences::euler_transform( [ 1, 1, 1, 1 ], \@out, \@work );
    print join( q{ }, @out ), "\n";

Output: C<< 1 2 3 5 >>.

=head2 inverse_euler_transform

Undoes the Euler transform.

B<Call:> C<< Math::RiceMath::Sequences::inverse_euler_transform(\@b, \@out, \@work) >>.

B<Inputs:> C<< b >>: C<< array reference of i128 integers >>; input terms; N is their count;
each term is i128. C<< out >>: C<< array reference of i128 integers >>; output terms; length >=
N. C<< work >>: C<< array reference of i128 integers >>; scratch buffer; length >= N. C<< b >>:
the input terms, indexed from 1. C<< out >>: a buffer at least as long as C<< b >>. C<< work >>:
a scratch buffer at least as long as C<< b >>.

B<Result:> No scalar result. The first N entries of out hold signed i128 terms. C<< out[0] >>
holds the first recovered term (index 1).

B<Errors:> C<< Error::InvalidInput >>: out or work is too short. Give each at least N
entries. C<< Error::Overflow >>: A result or checked intermediate value is outside its
integer range.

    my @out = (0) x 4;
    my @work = (0) x 4;
    Math::RiceMath::Sequences::inverse_euler_transform( [ 1, 2, 3, 5 ], \@out, \@work );
    print join( q{ }, @out ), "\n";

Output: C<< 1 1 1 1 >>.

=head2 berlekamp_massey

Finds the shortest rule that makes a list of remainders.

B<Call:> C<< Math::RiceMath::Sequences::berlekamp_massey(\@seq, $p, \@out, \@work) >>.

B<Inputs:> C<< seq >>: C<< array reference of u64 integers >>; input terms; N is their count;
each term < p. C<< p >>: C<< u64 integer >>; prime modulus; prime, 2 to 2^64 - 1. C<< out >>:
C<< array reference of u64 integers >>; output coefficients; length >= N. C<< work >>: C<< array
reference of u64 integers >>; scratch buffer; length >= 2*N + 2. C<< seq >>: the terms, each
from 0 up to below C<< p >>. C<< p >>: a prime from 2 to 2^64 - 1. C<< out >>: a buffer with at
least as many places as C<< seq >>. C<< work >>: a scratch buffer of at least 2 times the length
of C<< seq >>, plus 2.

B<Result:> integer: order L; out holds L coefficients, each below p. This is the length L of the
rule. The first L places of C<< out >> hold its coefficients.

B<Errors:> C<< Error::InvalidInput >>: p is not prime, a term is outside 0 through p-1, or a
buffer is too short. Use a prime p, terms below p, out length >= N, and work length >=
2*N+2.

    my @seq = ( 0, 1, 1, 2, 3, 5 );
    my @out = (0) x 6;
    my @work = (0) x 14;
    my $order = Math::RiceMath::Sequences::berlekamp_massey( \@seq, 101, \@out, \@work );
    print $order, q{ }, join( q{ }, @out[ 0 .. $order - 1 ] ), "\n";

Output: C<< 2 1 1 >>.

=head2 guess_linear_recurrence

Guesses a rule with whole-number coefficients that makes a list of whole numbers.

B<Call:> C<< Math::RiceMath::Sequences::guess_linear_recurrence(\@seq, \@out, \@work) >>.

B<Inputs:> C<< seq >>: C<< array reference of i128 integers >>; input terms; N is their count;
each term is i128. C<< out >>: C<< array reference of i128 integers >>; output coefficients;
length >= N. C<< work >>: C<< array reference of u64 integers >>; scratch buffer; length >= 5*N
+ 2. C<< seq >>: the terms (i128). C<< out >>: a buffer with at least as many places as C<< seq
>>. C<< work >>: a scratch buffer of at least 5 times the length of C<< seq >>, plus 2.

B<Result:> integer or undef: order L, or undef when no rule passes the check; out holds L signed
i128 coefficients. The function returns an order when it finds a rule of length L with 2 times L
at most the length of C<< seq >>. The first L places of C<< out >> hold the coefficients. It
gives no match when no such rule exists.

B<Errors:> C<< Error::InvalidInput >>: out or work is too short. Use out length >= N and
work length >= 5*N+2. Keep every input term in the i128 range. C<< Error::Overflow >>: A
result or checked intermediate value is outside its integer range.

    my @seq = ( 0, 1, 1, 2, 3, 5 );
    my @out = (0) x 6;
    my @work = (0) x 32;
    my $order = Math::RiceMath::Sequences::guess_linear_recurrence( \@seq, \@out, \@work );
    print $order, q{ }, join( q{ }, @out[ 0 .. $order - 1 ] ), "\n";

Output: C<< 2 1 1 >>.

=head2 linear_recurrence_nth

Tells you the n-th term of a sequence that follows a rule on its earlier terms.

B<Call:> C<< Math::RiceMath::Sequences::linear_recurrence_nth(\@coeffs, \@init, $n, \@work) >>.

B<Inputs:> C<< coeffs >>: C<< array reference of i128 integers >>; coefficients; L is their
count; L >= 1; each term is i128. C<< init >>: C<< array reference of i128 integers >>; first L
terms, starting at index zero; length = L; each term is i128. C<< n >>: C<< u64 integer >>; term
index, starting at zero; 0 to 2^64 - 1; takes n steps. C<< work >>: C<< array reference of i128
integers >>; scratch buffer; length >= L. C<< coeffs >>: the coefficients, at least 1, with the
one for the previous term first. C<< init >>: the first terms, as many as C<< coeffs >>. C<< n
>>: the index, from 0. C<< work >>: a scratch buffer at least as long as C<< coeffs >>. It takes
n steps, so a very large n is slow.

B<Result:> signed decimal string (i128): the signed i128 term at index n. This is the exact term
a(n) as an i128.

B<Errors:> C<< Error::InvalidInput >>: coeffs is empty, init has a different length, or work
is too short. Use L >= 1, init length L, and work length >= L. C<< Error::Overflow >>: A
result or checked intermediate value is outside its integer range.

    my @work = (0) x 2;
    print Math::RiceMath::Sequences::linear_recurrence_nth( [ 1, 1 ], [ 0, 1 ], 20, \@work ), "\n";

Output: C<< 6765 >>.

=head2 linear_recurrence_nth_mod

Tells you the remainder of the n-th term of a sequence that follows a rule.

B<Call:> C<< Math::RiceMath::Sequences::linear_recurrence_nth_mod(\@coeffs, \@init, $n, $p,
\@work) >>.

B<Inputs:> C<< coeffs >>: C<< array reference of u64 integers >>; coefficients; L is their
count; L >= 1; each term < p. C<< init >>: C<< array reference of u64 integers >>; first L
terms, starting at index zero; length = L; each term < p. C<< n >>: C<< u64 integer >>; term
index, starting at zero; 0 to 2^64 - 1. C<< p >>: C<< u64 integer >>; modulus; may be composite;
2 to 2^64 - 1. C<< work >>: C<< array reference of u64 integers >>; scratch buffer; length >=
4*L. C<< coeffs >>: the coefficients, each below C<< p >>. C<< init >>: the first terms, each
below C<< p >>, as many as C<< coeffs >>. C<< n >>: the index, from 0. C<< p >>: the modulus, 2
or more. C<< work >>: a scratch buffer of at least 4 times the length of C<< coeffs >>.

B<Result:> decimal string (u64): the term modulo p, from zero to p-1. This is the term a(n)
modulo C<< p >>.

B<Errors:> C<< Error::InvalidInput >>: p is below 2, coeffs is empty, a coefficient or
initial value is outside 0 through p-1, init has a different length, or work is too short.
Use p >= 2, L >= 1, residues below p, init length L, and work length >= 4*L.

    my @work = (0) x 8;
    print Math::RiceMath::Sequences::linear_recurrence_nth_mod( [ 1, 1 ], [ 0, 1 ], 20, 101, \@work ), "\n";

Output: C<< 99 >>.

=head1 ERRORS

Calls throw objects derived from L<Math::RiceMath::Sequences::Error>.

=over 4

=item L<Math::RiceMath::Sequences::Error::InvalidInput>

An argument is outside its domain, or a buffer is too short. Fields C<name> and C<reason>
identify the argument and the cause.

=item L<Math::RiceMath::Sequences::Error::Overflow>

A result or a required intermediate value is outside its checked range. The C<reason> field
describes the cause.

=item L<Math::RiceMath::Sequences::Error::NoValue>

C<prev_prime> has no prime to return when C<n E<lt>= 2>. The C<reason> field describes the
cause.

=back

The inherited methods C<kind>, C<name>, C<reason> and C<message> expose details. C<name> is
undefined when the error has no argument name. Stringification gives a readable message. C<new>
constructs an error object. C<throw> constructs and throws one. There is no global error state.
Catch an error with C<eval>. Save C<$@> immediately. Check its class with C<isa>.

    eval { Math::RiceMath::Sequences::prev_prime(2) };
    my $error = $@;
    if (ref $error && $error->isa('Math::RiceMath::Sequences::Error::NoValue')) {
        print $error->message, "\n";
    }

After a failed fill, treat output and scratch contents as unspecified. An absent membership
index or integer recurrence guess is C<undef>, a successful absence.

=head1 NUMBER TYPES AND ACCURACY

C<u32>, C<u64> and C<u128> are unsigned integers below C<2**32>, C<2**64> and C<2**128>. C<i128>
is C<-2**127> through C<2**127-1>. Unsigned sequence results use u128. Prime results use u64.
Quote large input integers as decimal strings to prevent rounding by Perl. Keep large results as
decimal strings. Use core L<Math::BigInt> for later arithmetic. Results are bounded integers.
They are not unbounded big integers. No function uses floating point. There are no float
precision variants.

Arrays are references. Allocate output and scratch lengths before the call. Keep input, output
and scratch arrays separate. Empty prefix arrays are valid. Fills return no value. Transforms
write only the input-length prefix. Unused output tails stay unchanged. Membership returns an
index or C<undef>. Use C<defined> to test membership because index zero is valid. Discovery
returns order zero for an empty or zero sequence. The coefficient order is C<a(i) = c(1)*a(i-1)
+ ... + c(L)*a(i-L)>. Initial terms start at index zero. A Berlekamp-Massey rule is unique when
C<2*L E<lt>= N>. An integer guess must pass this length check and match all terms. Binomial
transforms start at index zero. Moebius and Euler transforms start at mathematical index one,
stored at offset zero. Euler division truncates toward zero.

Every successful result is exact. There is no rounding tolerance. Products and partial sums have
range checks. An intermediate step can overflow before cancellation, even when the final
mathematical result would fit. Tests compare exact values, identities, inverse pairs, membership
and boundary errors.

=head1 SEE ALSO

L<Math::RiceMath::Sequences::Arithmetic>; L<Math::RiceMath::Sequences::BerlekampMassey>;
L<Math::RiceMath::Sequences::Combinatorial>; L<Math::RiceMath::Sequences::Elementary>;
L<Math::RiceMath::Sequences::Error::InvalidInput>; L<Math::RiceMath::Sequences::Error::NoValue>;
L<Math::RiceMath::Sequences::Error::Overflow>; L<Math::RiceMath::Sequences::Error>;
L<Math::RiceMath::Sequences::EulerTransform>; L<Math::RiceMath::Sequences::Fibonacci>;
L<Math::RiceMath::Sequences::Guess>; L<Math::RiceMath::Sequences::LinearRecurrence>;
L<Math::RiceMath::Sequences::Partitions>; L<Math::RiceMath::Sequences::Primes>;
L<Math::RiceMath::Sequences::Transform>; L<Math::RiceMath::Sequences::Uint>.

L<Math::RiceMath>,
L<Perl guide|https://github.com/ricemath/ricemath-sequences/blob/HEAD/docs/perl.md>,
L<https://ricemath.com/>.

=head1 SUPPORT

Report problems at L<https://github.com/ricemath/ricemath-sequences/issues>.
Read the module page at L<https://metacpan.org/pod/Math::RiceMath::Sequences>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice.
Licensed under MIT OR Apache-2.0, at your choice.
See the distribution's LICENSE file for the license texts.
L<https://justanyone.com> is the author's home page.

=cut
