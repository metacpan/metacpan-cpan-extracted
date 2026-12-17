package Math::RiceMath::Expmath;

use 5.020;
use strict;
use warnings;

use Exporter qw(import);

our $VERSION = 'v0.1.2';
use Math::RiceMath::Expmath::Error;
use Math::RiceMath::Expmath::Contfrac qw(cf_terms convergents cf_value);
use Math::RiceMath::Expmath::Lll @Math::RiceMath::Expmath::Lll::EXPORT_OK;
use Math::RiceMath::Expmath::Pade @Math::RiceMath::Expmath::Pade::EXPORT_OK;
use Math::RiceMath::Expmath::Pslq     qw(pslq);
use Math::RiceMath::Expmath::Identify qw(find_poly identify_linear);
use Math::RiceMath::Expmath::Quadratic @Math::RiceMath::Expmath::Quadratic::EXPORT_OK;
use Math::RiceMath::Expmath::Rational @Math::RiceMath::Expmath::Rational::EXPORT_OK;
our @EXPORT_OK = (
    qw(pslq find_poly identify_linear),             qw(cf_terms convergents cf_value),
    @Math::RiceMath::Expmath::Lll::EXPORT_OK,       @Math::RiceMath::Expmath::Pade::EXPORT_OK,
    @Math::RiceMath::Expmath::Quadratic::EXPORT_OK, @Math::RiceMath::Expmath::Rational::EXPORT_OK
);

1;

__END__

=head1 NAME

Math::RiceMath::Expmath - Continued fractions, integer relations, lattices and power series

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Expmath qw(best_rational pell cf_value);

    my ( $p, $q ) = best_rational( 0.75, 100 );
    print "fraction=$p/$q\n";
    my ( $x, $y ) = pell(61);
    print "pell: x=$x y=$y\n";
    print 'continued fraction=', cf_value( [ 1, 2, 2, 2 ] ), "\n";

=head1 DESCRIPTION

This library finds simple patterns in numbers. It calculates continued fractions, rational approximations and Pell solutions. It searches for integer relations and polynomial roots. It also reduces small integer lattices and calculates normal forms, integer solutions and power series. The module is pure Perl. It has no runtime dependencies outside the Perl core. Integer work uses Math::BigInt. It has no mathematical constants.

=head1 INSTALLATION

Use Perl 5.20 or later. Install from CPAN with:

    cpanm Math::RiceMath::Expmath

=head1 EXPORTS

Nothing is exported by default. Request names from C<@EXPORT_OK>:

    use Math::RiceMath::Expmath qw(best_rational pell);

C<@EXPORT_OK> contains these names:

    cf_terms convergents cf_value best_rational rational_within farey_neighbors simplest_between sqrt_cf pell quadratic_cf pell_negative pell_nth pell_general pell_general_next pade pade_eval series_reciprocal series_exp series_log pslq find_poly identify_linear lll_reduce hermite_normal_form smith_normal_form integer_kernel solve_integer

=head1 FUNCTIONS

Output buffers are array references. Set their lengths before the call. Use list context for functions that return lists. Integer results are exact within the stated ranges. See L</NUMBER TYPES AND ACCURACY> for storage types. The examples below use C<say>; enable it with C<use feature 'say'>. Import the function named in each example from Math::RiceMath::Expmath. Error names below refer to the classes in L</ERRORS>.

=head2 cf_terms

Writes a number as a continued fraction, a list of whole numbers. Call: C<my ($n, $complete) = cf_terms($x, \@terms);>.

Inputs: C<x> (number): The number to expand. Finite. 0, or from 2^-62 up to (not including) 2^62 in size. C<terms> (array ref): Output list that the function fills. At least 1 entry. Returns: A list C<(n, complete)>: the count of terms written, and a true value if the list holds the whole expansion. Errors: InvalidInput: nonfinite x or an empty buffer. NoValue: x outside the stated range or a term outside signed 64-bit range.

    my @terms = (0) x 8; my ( $n, $complete ) = cf_terms( 0.75, \@terms ); say "n=$n complete=$complete terms=@terms[0 .. $n - 1]";

=head2 convergents

Turns a list of continued-fraction terms into the simple fractions that they give. Call: C<convergents(\@terms, \@p, \@q);>.

Inputs: C<terms> (array ref): The continued-fraction terms. At least 1 entry. After the first, each term is 1 or more. Terms are signed 64-bit integers. C<p> (array ref): Output list for the numerators. Same length as C<terms>. C<q> (array ref): Output list for the denominators. Same length as C<terms>. Returns: Nothing. The lists C<p> and C<q> hold the fractions p/q. Errors: InvalidInput: invalid terms or unequal output lengths. NoValue: a signed 64-bit product or sum overflows.

    my @p = (0) x 4; my @q = (0) x 4; convergents( [ 3, 7, 15, 1 ], \@p, \@q ); say "p=@p q=@q";

=head2 cf_value

Gives the number that a list of continued-fraction terms stands for. Call: C<my $value = cf_value(\@terms);>.

Inputs: C<terms> (array ref): The continued-fraction terms. At least 1 entry. After the first, each term is 1 or more. Terms are signed 64-bit integers. Returns: A double-precision number. Errors: InvalidInput: invalid terms. NoValue: the evaluated value is not finite.

    say cf_value( [ 3, 7, 15, 1 ] );

=head2 best_rational

Finds the fraction that is closest to a number when the bottom of the fraction may not be too big. Call: C<my ($p, $q) = best_rational($x, $max_den);>.

Inputs: C<x>: Finite. 0, or from 2^-30 up to (not including) 2^30 in size. C<max_den> (integer): The largest denominator that you accept. From 1 up to 2^31. Returns: A list C<(p, q)>: the numerator and the denominator. The integers are decimal strings. Errors: InvalidInput: nonfinite x or max_den outside 1..2^31. NoValue: x outside the stated range or a result outside its integer type.

    my ( $p, $q ) = best_rational( 3.141592653589793, 1000 ); say "$p/$q";

=head2 rational_within

Finds the fraction with the smallest bottom number that is still close enough to a number. Call: C<my ($p, $q) = rational_within($x, $tol);>.

Inputs: C<x>: Finite. 0, or from 2^-30 up to (not including) 2^30 in size. C<tol> (number): The largest error that you accept. Finite, from 2^-30 to 2^30. Returns: A list C<(p, q)>: the numerator and the denominator. The integers are decimal strings. Errors: InvalidInput: nonfinite x or tol, or tol outside its range. NoValue: x outside the stated range or a result outside its integer type.

    my ( $p, $q ) = rational_within( 0.3333, 0.001 ); say "$p/$q";

=head2 farey_neighbors

Finds the two fractions that stand next to a fraction in the Farey list. The Farey list holds all reduced fractions with a denominator up to a limit C<n>. Call: C<my ($lp, $lq, $rp, $rq) = farey_neighbors($p, $q, $n);>.

Inputs: C<p> (integer): The numerator of the fraction. Reduced with C<q>. Size up to 2^31. C<q> (integer): The denominator of the fraction. Positive integer, at most 2^32 minus 1. C<n> (integer): The largest denominator allowed in the list. From C<q> up to 2^31. Returns: A list C<(lp, lq, rp, rq)>: the left neighbor lp/lq and the right neighbor rp/rq. The integers are decimal strings. Errors: InvalidInput: q is not a positive u32 integer; p is not reduced with q or has magnitude above 2^31; n is outside q..2^31. NoValue: a result exceeds its integer type.

    my ( $lp, $lq, $rp, $rq ) = farey_neighbors( 1, 2, 5 ); say "$lp/$lq $rp/$rq";

=head2 simplest_between

Finds the fraction with the smallest denominator that lies strictly between two fractions. Call: C<my ($p, $q) = simplest_between($p1, $q1, $p2, $q2);>.

Inputs: C<p1> (integer): The numerator of the lower end. Size up to 2^31. C<q1> (integer): The denominator of the lower end. Positive integer, at most 2^32 minus 1. C<p2> (integer): The numerator of the upper end. Size up to 2^31. C<q2> (integer): The denominator of the upper end. Positive integer, at most 2^32 minus 1. The first endpoint must be below the second. Returns: A list C<(p, q)>. The integers are decimal strings. Errors: InvalidInput: a denominator is not a positive u32 integer, a numerator has magnitude above 2^31, or the endpoints are not ordered. NoValue: a result exceeds its integer type.

    my ( $p, $q ) = simplest_between( 1, 3, 1, 2 ); say "$p/$q";

=head2 sqrt_cf

Gives the continued fraction of the square root of a whole number. The terms repeat after a while. Call: C<my ($root, $period) = sqrt_cf($n, \@terms);>.

Inputs: C<n> (integer): The whole number. 0 to 2^64 minus 1. C<terms> (array ref): Output list for the repeating terms. May be empty or short. Returns: A list C<(root, period)>: the first term and the length of the repeating part. The root and written terms are decimal strings. The period is a count. Errors: No structured error for inputs in the stated domain. A short buffer is allowed. A square has period zero.

    my @terms = (0) x 4; my ( $root, $period ) = sqrt_cf( 23, \@terms ); say "root=$root period=$period terms=@terms";

=head2 pell

Solves the Pell equation: it finds the smallest whole numbers x and y with x times x minus n times y times y equal to 1. Call: C<my ($x, $y) = pell($n);>.

Inputs: C<n>: 0 to 2^64 minus 1. Not a perfect square. Use an unsigned 64-bit integer. Returns: A list C<(x, y)>: the smallest solution with y above 0. The integers are decimal strings. Errors: InvalidInput: n is a perfect square, including 0 and 1. NoValue: x or y exceeds the unsigned 64-bit range.

    my ( $x, $y ) = pell(61); say "x=$x y=$y";

=head2 quadratic_cf

Gives the continued fraction of (p + the square root of d) divided by q. The terms have a start part and then repeat. Call: C<my ($pre, $per) = quadratic_cf($p, $q, $d, \@terms);>.

Inputs: C<p> (integer): The whole number added to the root. Size up to 2^20. C<q> (integer): The divisor. Not 0. Size up to 2^20. It must divide d minus p times p. C<d> (integer): The number under the root. Not a perfect square. Up to 2^40. Positive. C<terms> (array ref): Output list for the terms. May be short. The function writes the part that fits. Returns: A list C<(preperiod, period)>. The terms go into C<terms>. Counts are Perl integers. Written terms are decimal strings. Errors: InvalidInput: d is square or above 2^40, p or q exceeds its bound, q is zero, or q does not divide d - p*p. NoValue: a term exceeds the signed 64-bit range.

    my @terms = (0) x 6; my ( $pre, $per ) = quadratic_cf( 0, 1, 7, \@terms ); say "pre=$pre per=$per terms=@terms";

=head2 pell_negative

Solves the negative Pell equation: it finds the smallest whole numbers x and y with x times x minus n times y times y equal to -1. Not every n has a solution. Call: C<my ($x, $y) = pell_negative($n);>.

Inputs: C<n>: Not a perfect square. Use an unsigned 64-bit integer. Returns: A list C<(x, y)>: the smallest solution. The integers are decimal strings. Errors: InvalidInput: n is square. NoValue: the period is even, so there is no solution, or a result exceeds the unsigned 64-bit range.

    my ( $x, $y ) = pell_negative(13); say "x=$x y=$y";

=head2 pell_nth

Gives the k-th solution of the Pell equation, counted from the smallest. Call: C<my ($x, $y) = pell_nth($n, $k);>.

Inputs: C<n>: Not a perfect square. Use an unsigned 64-bit integer. C<k> (integer): Which solution you want. 1 or more. Returns: A list C<(x, y)> as decimal strings. Errors: InvalidInput: n is square or k is zero. NoValue: a result exceeds the unsigned 64-bit range.

    my ( $x, $y ) = pell_nth( 2, 3 ); say "x=$x y=$y";

=head2 pell_general

Lists the basic whole-number solutions of x times x minus n times y times y equal to c, for a small c. Call: C<my $count = pell_general($n, $c, \@out);>.

Inputs: C<n>: Not a perfect square. At least 2. Use an unsigned 64-bit integer. C<c> (integer): The right side. Not 0. The square of c is below n. C<out> (array ref): Output list of C<[x, y]> pairs. May be short. The function writes the part that fits. Returns: The full count of solutions. C<out> holds C<[x, y]> pairs. Pair entries are decimal strings. Errors: InvalidInput: n is square or below 2, or c does not satisfy 0 < c*c < n. NoValue: an integer result exceeds the unsigned 64-bit range.

    my @out = ( [ 0, 0 ] ) x 4; my $count = pell_general( 13, 3, \@out ); say "count=$count first=@{ $out[0] }";

=head2 pell_general_next

Gives the next solution of a Pell equation from a known solution. Call: C<my ($x, $y) = pell_general_next($n, $x0, $y0);>.

Inputs: C<n>: Not a perfect square. At least 2. Use an unsigned 64-bit integer. C<x> (integer): The x of the known solution. The function does not check it. C<y> (integer): The y of the known solution. Above 0. Returns: A list C<(x, y)> as decimal strings. Errors: InvalidInput: n is square or below 2, or y is zero. NoValue: an integer result exceeds the unsigned 64-bit range.

    my ( $x, $y ) = pell_general_next( 2, 3, 2 ); say "x=$x y=$y";

=head2 pade

Turns the first terms of a power series into a fraction of two short polynomials. Call: C<pade(\@c, \@num, \@den, \@work);>.

Inputs: C<c> (array ref): The series factors, from the lowest power up. At least L + M + 1 entries, all finite. L is the length of C<num> minus 1. M is the length of C<den> minus 1. C<num> (array ref): Output list for the top polynomial. Not empty. C<den> (array ref): Output list for the bottom polynomial. Not empty. C<work> (array ref): A scratch list. At least M times (M + 1) entries. Returns: Nothing. C<num> and C<den> hold the factors from the lowest power up. The first entry of C<den> is 1. Errors: InvalidInput: empty outputs, too few finite used c entries, or short work. NoValue: a singular system or nonfinite output. Extra c and work entries are ignored.

    my @c    = ( 1, 1, 0.5, 1 / 6, 1 / 24 ); my @num  = (0) x 3; my @den  = (0) x 3; my @work = (0) x 6; pade( \@c, \@num, \@den, \@work ); say join q{ }, map { sprintf '%.4f', $_ } @num, @den;

=head2 pade_eval

Gives the value of a fraction of two polynomials at one point. Call: C<my $value = pade_eval(\@num, \@den, $x);>.

Inputs: C<num> (array ref): The top polynomial factors, from the lowest power up. Finite. Not empty. C<den> (array ref): The bottom polynomial factors, from the lowest power up. Finite. Not empty. C<x> (number): The point. Finite. Returns: A double-precision number: the top divided by the bottom at C<x>. Errors: InvalidInput: empty or nonfinite coefficient arrays, or nonfinite x. NoValue: a zero or undefined denominator, or nonfinite quotient.

    say pade_eval( [ 1, 1 ], [ 1, -1 ], 0.5 );

=head2 series_reciprocal

Gives the power series of one divided by a power series. Call: C<series_reciprocal(\@f, \@out);>.

Inputs: C<f> (array ref): The factors of the series, from the lowest power up. Finite. The first factor is not 0. C<out> (array ref): Output list for the factors of 1/f. 1 to 32 entries. The function reads that many factors of C<f>. Returns: Nothing. C<out> holds the factors from the lowest power up. Errors: InvalidInput: out has a length outside 1..32, f is too short, a used entry is nonfinite, or f[0] is zero. NoValue: nonfinite output. Extra f entries are ignored.

    my @out = (0) x 5; series_reciprocal( [ 1, -1, 0, 0, 0 ], \@out ); say join q{ }, map { sprintf '%.4f', $_ } @out;

=head2 series_exp

Gives the power series of the exponential of a power series. Call: C<series_exp(\@f, \@out);>.

Inputs: C<f> (array ref): The factors of the series, from the lowest power up. Finite. C<out> (array ref): Output list for the factors of exp(f). 1 to 32 entries. The function reads that many factors of C<f>. Returns: Nothing. C<out> holds the factors from the lowest power up. Errors: InvalidInput: out has a length outside 1..32, f is too short, or a used entry is nonfinite. NoValue: nonfinite output. Extra f entries are ignored.

    my @out = (0) x 5; series_exp( [ 0, 1, 0, 0, 0 ], \@out ); say join q{ }, map { sprintf '%.4f', $_ } @out;

=head2 series_log

Gives the power series of the natural logarithm of a power series. Call: C<series_log(\@f, \@out);>.

Inputs: C<f> (array ref): The factors of the series, from the lowest power up. Finite. The first factor is above 0. C<out> (array ref): Output list for the factors of log(f). 1 to 32 entries. The function reads that many factors of C<f>. Returns: Nothing. C<out> holds the factors from the lowest power up. Errors: InvalidInput: out has a length outside 1..32, f is too short, a used entry is nonfinite, or f[0] is not positive. NoValue: nonfinite output. Extra f entries are ignored.

    my @out = (0) x 5; series_log( [ 1, 1, 0, 0, 0 ], \@out ); say join q{ }, map { sprintf '%.4f', $_ } @out;

=head2 pslq

Looks for whole numbers that combine a list of numbers into zero. Call: C<my $steps = pslq(\@x, $max_coeff, $max_iter, \@rel);>.

Inputs: C<x> (array ref): The numbers. 2 to 8 entries, all finite. C<max_coeff> (integer): The largest factor that you accept. 1 or more. C<max_iter> (integer): The most steps that the search may take. Any whole number. C<rel> (array ref): Output list for the answer. One entry for each number in C<x>. Returns: The count of steps. C<rel> holds the whole-number factors. Errors: InvalidInput: invalid vector lengths, nonfinite entries, or max_coeff below 1. NoValue: no relation within the coefficient, norm or iteration bounds, integer overflow, or numerical failure. The tolerance is 2^-39. The first nonzero factor is positive. A zero input gives its unit vector with zero steps.

    my @x   = ( log(2), log(3), log(6) ); my @rel = (0) x 3; my $steps = pslq( \@x, 100, 1000, \@rel ); say "steps=$steps rel=@rel";

=head2 lll_reduce

Makes the vectors of a lattice short and nearly at right angles, and it keeps the same lattice. Call: C<my $swaps = lll_reduce(\@basis, $dim);>.

Inputs: C<basis> (array ref): The vectors, one after the other. Each entry has a size up to 2^20. 1 to 8 vectors that do not depend on each other. C<dim> (integer): The length of each vector. From 1 to 8. Returns: The count of swaps. C<basis> holds the reduced vectors. Errors: InvalidInput: invalid shape, dim or entry bounds. NoValue: dependent vectors, a zero vector, integer overflow or numerical failure.

    my @basis = ( 201, 37, 1648, 297 ); my $swaps = lll_reduce( \@basis, 2 ); say "swaps=$swaps basis=@basis";

=head2 hermite_normal_form

Turns a whole-number matrix into its row Hermite form, a standard stair-step form. Call: C<my $rank = hermite_normal_form(\@a, $cols);>.

Inputs: C<a> (array ref): The matrix, row by row. The function changes it. Each entry has magnitude at most 2^20. There are 1 to 8 rows. C<cols> (integer): The count of columns. From 1 to 8. It divides the length of C<a>. Returns: The rank. C<a> holds the Hermite form. Errors: InvalidInput: invalid matrix shape or entry bounds. NoValue: signed 64-bit overflow.

    my @a = ( 2, 4, 6, 4, 8, 12, 1, 1, 1 ); my $rank = hermite_normal_form( \@a, 3 ); say "rank=$rank a=@a";

=head2 smith_normal_form

Finds the Smith form of a whole-number matrix: a list of factors where each one divides the next. Call: C<my $rank = smith_normal_form(\@a, $cols, \@diag);>.

Inputs: C<a> (array ref): The matrix, row by row. The function uses it as work space. Each entry has magnitude at most 2^20. There are 1 to 8 rows. C<cols> (integer): The count of columns. From 1 to 8. C<diag> (array ref): Output list for the factors. At least the smaller of the row count and the column count. Returns: The rank. C<diag> holds the factors. Errors: InvalidInput: invalid matrix shape, entry bounds or short diag. NoValue: signed 64-bit overflow. The diag tail is unchanged.

    my @a    = ( 2, 4, 4, -6, 6, 12, 10, -4, 16 ); my @diag = (0) x 3; my $rank = smith_normal_form( \@a, 3, \@diag ); say "rank=$rank diag=@diag";

=head2 integer_kernel

Finds whole-number vectors that a matrix sends to zero. Call: C<my $n = integer_kernel(\@a, $cols, \@kernel);>.

Inputs: C<a> (array ref): The matrix, row by row. Rows plus columns is at most 8. C<cols> (integer): The count of columns. 1 or more. C<kernel> (array ref): Output list for the vectors, one after the other. At least C<cols> times C<cols> entries. Returns: The count of vectors. C<kernel> holds them, and the rest is zero. Errors: InvalidInput: invalid shape, entry bounds or short kernel. NoValue: signed 64-bit overflow. Rows and columns must be positive. Each input magnitude is at most 2^20.

    my @a      = ( 1, 2, 3, 4, 5, 6 ); my @kernel = (0) x 9; my $n = integer_kernel( \@a, 3, \@kernel ); say "n=$n kernel=@kernel";

=head2 solve_integer

Finds a whole-number solution of A x = b. Call: C<solve_integer(\@a, $cols, \@b, \@x);>.

Inputs: C<a> (array ref): The matrix, row by row. Rows plus columns is at most 8. C<cols> (integer): The count of columns. 1 or more. C<b> (array ref): The right side. One entry for each row. C<x> (array ref): Output list for the solution. At least C<cols> entries. Returns: Nothing. C<x> holds the solution. Free values are 0. Errors: InvalidInput: invalid shapes or entry bounds. NoValue: signed 64-bit overflow or no integer solution. Rows and columns must be positive. Each a and b entry has magnitude at most 2^20. The x tail is set to zero.

    my @x = (0) x 2; solve_integer( [ 2, 0, 0, 3 ], 2, [ 4, 9 ], \@x ); say "x=@x";

=head2 find_poly

Looks for a polynomial with whole-number factors that has your number as a root. Call: C<find_poly($x, $max_coeff, $max_iter, \@coeffs);>.

Inputs: C<x> (number): The number. Finite. C<max_coeff> (integer): The largest factor that you accept. 1 or more. C<max_iter> (integer): The most steps that the search may take. Any whole number. C<coeffs> (array ref): Output list for the factors, from the lowest power up. 2 to 8 entries. The length sets the highest power plus 1. Returns: Nothing. C<coeffs> holds the factors. Errors: InvalidInput: nonfinite x, invalid output length, max_coeff below 1, or nonfinite powers of x. NoValue: PSLQ fails within its bounds or overflows. The last nonzero coefficient is positive. The result is a candidate, not a proof.

    my @coeffs = (0) x 3; find_poly( sqrt(2), 100, 1000, \@coeffs ); say "coeffs=@coeffs";

=head2 identify_linear

Looks for a simple rule that ties your number to known numbers, such as pi. Call: C<identify_linear($x, \@basis, $max_coeff, $max_iter, \@coeffs);>.

Inputs: C<x> (number): The number. Finite. C<basis> (array ref): The known numbers. Add 1 to the list if the relation may have a constant part. 1 to 7 entries, all finite. C<max_coeff> (integer): The largest factor that you accept. 1 or more. C<max_iter> (integer): The most steps that the search may take. Any whole number. C<coeffs> (array ref): Output list for the factors. One entry for C<x> and one for each known number: 2 to 8 entries. Returns: Nothing. C<coeffs> holds the factor of C<x> first, then the factor of each known number. Errors: InvalidInput: nonfinite x or basis, invalid lengths, or max_coeff below 1. NoValue: PSLQ fails within its bounds, overflows, or finds a relation that does not use x. The first coefficient is positive. The result is a candidate, not a proof.

    my $pi     = 4 * atan2( 1, 1 ); my @coeffs = (0) x 3; identify_linear( 0.5 + 2 * $pi, [ 1, $pi ], 100, 1000, \@coeffs ); say "coeffs=@coeffs";

=head1 ERRORS

Failures throw objects. Both error classes inherit from L<Math::RiceMath::Expmath::Error>. Catch an error with C<eval>:

    my $ok = eval { pell(49); 1 };
    my $error = $@;
    if (!$ok && ref $error && $error->isa('Math::RiceMath::Expmath::Error')) {
        print $error->kind, ': ', $error->reason, "\n";
    }

=over 4

=item Math::RiceMath::Expmath::Error::InvalidInput

An argument is invalid. The fields are C<name> and C<reason>. The C<name> method returns the argument name. The C<reason> method explains its fault. C<kind> returns C<InvalidInput>. C<message> returns C<invalid input NAME: REASON>.

=item Math::RiceMath::Expmath::Error::NoValue

No result can be returned within the method's bounds. This includes overflow, search limits and equations without a solution. The field is C<reason>. C<reason> returns the explanation. C<name> is undefined because no argument name is stored. C<kind> returns C<NoValue>. C<message> returns C<no value: REASON>.

=back

Both classes inherit C<new> and C<throw>. Each takes named fields. C<new> returns an object. C<throw> constructs and throws an object. Printing an object gives its message. Output buffers keep any prefix written before an error. Correct the named input or adjust the search bounds.

=head1 NUMBER TYPES AND ACCURACY

Float inputs and results use Perl double-precision numbers (float64). There is no public single-precision mode. All values have no unit. Coefficients start with the lowest power. Matrices use one flat array, with each row after the previous row.

Integer calculations use core Math::BigInt with its pure-Perl Calc backend. Pass large integer inputs as decimal strings to preserve their digits. Integer results can be decimal strings, including Pell solutions and rational numerators and denominators. Counts and flags are ordinary Perl scalars. Do not convert a large result to a float if you need its exact value. Signed 64-bit values range from -2^63 through 2^63 minus 1. Unsigned 64-bit values range from 0 through 2^64 minus 1. A u32 value ranges from 0 through 2^32 minus 1. These are fixed-range methods despite their use of Math::BigInt.

The tests compare integer results with exact answers. Their largest difference is zero. Float test rows each have an error bound. The results stay within those bounds. Double operations follow the Rust operation order, but results can differ from Rust in the last bits. There is no general extra precision guarantee. PSLQ and recognition give candidates, not proofs.

=head1 SEE ALSO

L<Math::RiceMath::Expmath::Contfrac>, L<Math::RiceMath::Expmath::Rational>, L<Math::RiceMath::Expmath::Quadratic>, L<Math::RiceMath::Expmath::Pade>, L<Math::RiceMath::Expmath::Pslq>, L<Math::RiceMath::Expmath::Identify>, L<Math::RiceMath::Expmath::Lll>, L<Math::RiceMath::Expmath::Error>, and L<Math::RiceMath>.

L<Perl guide|https://github.com/ricemath/ricemath-expmath/blob/HEAD/docs/perl.md> and L<RiceMath|https://ricemath.com/>.

=head1 SUPPORT

Report faults at L<https://github.com/ricemath/ricemath-expmath/issues>. Read the CPAN documentation at L<https://metacpan.org/pod/Math::RiceMath::Expmath>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See the LICENSE file in the distribution. L<https://justanyone.com> is the author's home page.

=cut
