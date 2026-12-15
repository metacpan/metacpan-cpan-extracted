package Math::RiceMath::Algebras;

use 5.020;
use strict;
use warnings;

use Exporter qw(import);

use Math::RiceMath::Algebras::Error  qw(invalid no_value fit);
use Math::RiceMath::Algebras::Scalar qw(scalar_type);

use Math::RiceMath::Algebras::Signature ();
use Math::RiceMath::Algebras::Cd        qw(basis_product mul conj norm);
use Math::RiceMath::Algebras::Division  qw(inverse div_right div_left commutator associator
    moufang_left moufang_right moufang_middle);
use Math::RiceMath::Algebras::Dual qw(dual_sin dual_cos dual_tan dual_sinh dual_cosh dual_tanh
    dual_atan dual_sqrt dual_powf dual_asin dual_acos dual_asinh dual_acosh dual_atanh dual_exp_m1
    dual_ln_1p);
use Math::RiceMath::Algebras::ExpLog qw(exp ln powf sin cos sinh cosh);
use Math::RiceMath::Algebras::Matrix qw(left_mul_matrix right_mul_matrix cross7
    two_term_zero_divisors is_zero_divisor_pair);
use Math::RiceMath::Algebras::Properties qw(is_commutative is_associative is_alternative
    is_flexible is_composition);
use Math::RiceMath::Algebras::SplitComplex qw(split_polar split_from_polar to_null_basis
    from_null_basis split_sqrt split_sin split_cos);
use Math::RiceMath::Algebras::SplitQuaternion qw(split_quaternion_to_matrix
    split_quaternion_from_matrix split_quaternion_kind);
sub Signature { return 'Math::RiceMath::Algebras::Signature' }

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(invalid no_value fit scalar_type Signature basis_product mul conj norm
    inverse div_right div_left commutator associator moufang_left moufang_right moufang_middle dual_sin dual_cos dual_tan dual_sinh dual_cosh dual_tanh
    dual_atan dual_sqrt dual_powf dual_asin dual_acos dual_asinh dual_acosh dual_atanh dual_exp_m1
    dual_ln_1p exp ln powf sin cos sinh cosh left_mul_matrix right_mul_matrix cross7
    two_term_zero_divisors is_zero_divisor_pair is_commutative is_associative is_alternative
    is_flexible is_composition split_polar split_from_polar to_null_basis from_null_basis
    split_sqrt split_sin split_cos split_quaternion_to_matrix split_quaternion_from_matrix
    split_quaternion_kind);

1;

__END__

=head1 NAME

Math::RiceMath::Algebras - Checked arithmetic for Cayley-Dickson algebras and dual numbers

=head1 VERSION

Version v0.1.1.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Algebras qw(Signature mul norm);

    my $q = Signature()->QUATERNION;
    my @product = (0) x 4;
    mul( $q, [ 0, 1, 0, 0 ], [ 0, 0, 1, 0 ], \@product );
    print "i * j = [@product]\n";
    print 'norm = ', norm( $q, \@product ), "\n";

This prints C<i * j = [0 0 0 1]> and C<norm = 1> on separate lines.

=head1 DESCRIPTION

This library calculates products, norms, inverses and elementary functions in Cayley-Dickson algebras. It supports real numbers, complex numbers, quaternions, octonions, sedenions, split algebras and dual numbers. It also checks algebra properties, builds multiplication matrices and searches for two-term zero divisors. The implementation is pure Perl. It needs no compiler and no runtime dependencies outside the Perl core. A signature has at most six doubling parameters. Each parameter is -1, 0 or 1. The dimension is at most 64. Coefficients are in basis order, with the real coefficient first. Coefficients have no unit. Angles are in radians.

=head1 INSTALLATION

Use Perl 5.20 or later. Tests require C<Test2::V0>. Install with C<cpanm Math::RiceMath::Algebras>.

=head1 EXPORTS

Nothing is exported by default. Import the functions you need with C<use Math::RiceMath::Algebras qw(Signature mul inverse);>. C<@Math::RiceMath::Algebras::EXPORT_OK> contains all names documented under L</FUNCTIONS>. Each name can be imported on request. There is no export tag for all functions.

=head1 FUNCTIONS

An optional argument is shown in square brackets. C<$t> is a scalar object from C<scalar_type>. Where supported, it is the last argument and defaults to C<scalar_type('f64')>. Supply coefficients already converted to the chosen type. See L</NUMBER TYPES AND ACCURACY>. Use a valid signature object from C<Signature()> wherever C<$sig> is required. An input element has exactly C<$sig-E<gt>dim> coefficients. Most functions with an output array write into existing slots and return no value. C<two_term_zero_divisors> returns a count. Extra output slots stay intact. An error can occur after some output slots have changed. Error names below refer to classes under C<Math::RiceMath::Algebras::Error>; see L</ERRORS>. Import each example function as shown in L</EXPORTS>. Add C<use strict;> and C<use warnings;> to each program.

=head2 Signature

Picks the algebra you work in. Functions on general algebra elements take a signature as their first argument. B<Call:> C<Signature()> gives the class name. Then C<Signature()-E<gt>QUATERNION> or C<Signature()-E<gt>new(\@gammas)>. B<Inputs:> C<gammas>: array ref of -1, 0 or 1; One entry for each doubling. -1 gives complex-like, 1 split-like, 0 dual-like doubling. 0 to 6 entries. B<Returns:> C<Signature()> returns the class name C<Math::RiceMath::Algebras::Signature>. Its constructors return signature objects. Methods: C<dim>, C<levels>, C<gammas>, C<gamma($index)>, C<weight($index)>. Constants: C<REAL>, C<COMPLEX>, C<QUATERNION>, C<OCTONION>, C<SEDENION>, C<SPLIT_COMPLEX>, C<DUAL>, C<SPLIT_QUATERNION>, C<SPLIT_OCTONION>. B<Errors:> C<InvalidInput> when a gamma is not -1, 0 or 1, or when there are more than 6 entries. B<Example:> C<my $q = Signature()-E<gt>QUATERNION; print 'dim = ', $q-E<gt>dim, "\n"; my $split = Signature()-E<gt>new( [ 1 ] ); print 'dim = ', $split-E<gt>dim, "\n";>

=head2 scalar_type

Picks the number type for a call: exact whole numbers, single precision or double precision. B<Call:> C<scalar_type($kind)> B<Inputs:> C<kind>: string; The number type. C<'i64'>, C<'f32'> or C<'f64'>. B<Returns:> A scalar object. It has C<kind>, C<zero>, C<one>, C<from_f64>, C<to_f64>, C<is_finite> and checked arithmetic methods. B<Errors:> C<InvalidInput> when C<kind> is not one of the three names. B<Example:> C<my $t = scalar_type('f32'); print $t-E<gt>kind, "\n";>

=head2 invalid

Builds an error object for a bad argument. Use it when you write code that wraps this library. B<Call:> C<invalid($name, $reason)> B<Inputs:> C<name>: string; The argument that is wrong. Any text. C<reason>: string; Why it is wrong. Any text. B<Returns:> An C<InvalidInput> object. It does not throw until you call C<-E<gt>throw>. B<Errors:> None. This function constructs an object. B<Example:> C<my $ok = eval { invalid( 'a', 'too short' )-E<gt>throw; 1 }; print ref($@), ': ', $@-E<gt>message, "\n";>

=head2 no_value

Builds an error object for a result that does not exist. Use it when you write code that wraps this library. B<Call:> C<no_value($reason)> B<Inputs:> C<reason>: string; Why there is no value. Any text. B<Returns:> A C<NoValue> object. It does not throw until you call C<-E<gt>throw>. B<Errors:> None. This function constructs an object. B<Example:> C<my $ok = eval { no_value('overflow')-E<gt>throw; 1 }; print ref($@), ': ', $@-E<gt>message, "\n";>

=head2 fit

Turns a missing value into a C<NoValue> error and passes any other value through. B<Call:> C<fit($value)> B<Inputs:> C<value>: number or C<undef>; A value that may be missing. Any. B<Returns:> The same value. B<Errors:> C<NoValue> when C<value> is C<undef>. B<Example:> C<print fit(3.5), "\n"; my $ok = eval { fit(undef); 1 }; print ref($@), "\n";>

=head2 basis_product

Tells you what you get when you multiply two basic building blocks of an algebra. B<Call:> C<basis_product($sig, $i, $j)> B<Inputs:> C<sig> selects the algebra. C<i>: integer; Index of the first basis block. 0 to C<dim - 1>. C<j>: integer; Index of the second basis block. 0 to C<dim - 1>. B<Returns:> Array ref C<[sign, index]>. The sign is 1, -1 or 0. B<Errors:> C<i> or C<j> is outside its range (C<InvalidInput>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my $r = basis_product( $q, 1, 2 ); print "sign = $r-E<gt>[0], index = $r-E<gt>[1]\n";>

=head2 mul

Multiplies two elements of the same algebra. B<Call:> C<mul($sig, \@a, \@b, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<b> is an element array reference. C<out> holds at least C<dim> slots. C<t> accepts all three scalar types. B<Returns:> Nothing. The answer is written into C<out>. B<Errors:> An input has the wrong length, or holds NaN or infinity, or C<out> is too short (C<InvalidInput>); or a number gets too big for the type, or a step gives no finite number (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; mul( $q, [ 0, 1, 0, 0 ], [ 0, 0, 1, 0 ], \@out ); print "@out\n";>

=head2 conj

Flips the sign of every part of an element except its real part. B<Call:> C<conj($sig, \@a, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<out> holds at least C<dim> slots. C<t> accepts all three scalar types. B<Returns:> Nothing. The answer is written into C<out>. B<Errors:> C<a> has the wrong length or holds NaN or infinity, or C<out> is too short (C<InvalidInput>); an C<i64> part is the smallest C<i64> and cannot change sign (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; conj( $q, [ 1, 2, 3, 4 ], \@out ); print "@out\n";>

=head2 norm

Tells you the squared size of an element. It is the number that you divide by when you invert an element. B<Call:> C<norm($sig, \@a [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<t> accepts all three scalar types. B<Returns:> One number: the quadratic norm C<a * conj(a)>, real part. It can be zero or negative in split algebras. It is not a square root. B<Errors:> C<a> has the wrong length or holds NaN or infinity (C<InvalidInput>); a square or a sum gets too big (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; print norm( $q, [ 1, 2, 3, 4 ] ), "\n";>

=head2 inverse

Tells you the element that undoes C<a>, the same as 1 divided by C<a>. B<Call:> C<inverse($sig, \@a, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<out> holds at least C<dim> slots. C<t> must use C<f32> or C<f64>. B<Returns:> Nothing. Writes C<a*/N(a)>. The answer is written into C<out>. B<Errors:> An input is invalid or C<out> is too short (C<InvalidInput>); C<a> is zero, its norm is zero, or a step gives no finite number (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; inverse( $q, [ 0, 0, 0, 2 ], \@out ); print "@out\n";>

=head2 div_right

Divides C<a> by C<b> when C<b> stands on the right. B<Call:> C<div_right($sig, \@a, \@b, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<b>: array ref of numbers; The divisor. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<out> holds at least C<dim> slots. C<t> must use C<f32> or C<f64>. B<Returns:> Nothing. Writes C<a inverse(b)>. The answer is written into C<out>. B<Errors:> An input is invalid or C<out> is too short (C<InvalidInput>); C<b> has no inverse or a step gives no finite number (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; div_right( $q, [ 1, 2, 3, 4 ], [ 2, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 div_left

Divides C<a> by C<b> when C<b> stands on the left. B<Call:> C<div_left($sig, \@a, \@b, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<b>: array ref of numbers; The divisor. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<out> holds at least C<dim> slots. C<t> must use C<f32> or C<f64>. B<Returns:> Nothing. Writes C<inverse(b) a>. The answer is written into C<out>. B<Errors:> An input is invalid or C<out> is too short (C<InvalidInput>); C<b> has no inverse or a step gives no finite number (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; div_left( $q, [ 1, 2, 3, 4 ], [ 2, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 commutator

Tells you how much the order of two elements changes their product. The answer is zero when order does not matter. B<Call:> C<commutator($sig, \@a, \@b, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<b> is an element array reference. C<out> holds at least C<dim> slots. C<t> accepts all three scalar types. B<Returns:> Nothing. Writes C<a b - b a>. The answer is written into C<out>. B<Errors:> An input has the wrong length, or holds NaN or infinity, or C<out> is too short (C<InvalidInput>); or a number gets too big for the type, or a step gives no finite number (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; commutator( $q, [ 0, 1, 0, 0 ], [ 0, 0, 1, 0 ], \@out ); print "@out\n";>

=head2 associator

Tells you how much the grouping of three elements changes their product. The answer is zero when grouping does not matter. B<Call:> C<associator($sig, \@a, \@b, \@c, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<b> is an element array reference. C<c>: array ref of numbers; An element of the algebra. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<out> holds at least C<dim> slots. C<t> accepts all three scalar types. B<Returns:> Nothing. Writes C<(a b) c - a (b c)>. The answer is written into C<out>. B<Errors:> An input has the wrong length, or holds NaN or infinity, or C<out> is too short (C<InvalidInput>); or a number gets too big for the type, or a step gives no finite number (C<NoValue>). B<Example:> C<my $o = Signature()-E<gt>OCTONION; my @out = (0) x 8; associator( $o, [ 0, 1, 0, 0, 0, 0, 0, 0 ], [ 0, 0, 1, 0, 0, 0, 0, 0 ], [ 0, 0, 0, 0, 1, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 moufang_left

Measures how far three elements are from a Moufang identity. The result is the zero element in an alternative algebra, such as the octonions. B<Call:> C<moufang_left($sig, \@x, \@y, \@z, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<x>: array ref of numbers; An element of the algebra. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<y>: array ref of numbers; An element of the algebra. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<z>: array ref of numbers; An element of the algebra. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<out> holds at least C<dim> slots. C<t> accepts all three scalar types. B<Returns:> Nothing. Writes C<z (x (z y)) - ((z x) z) y>. The answer is written into C<out>. B<Errors:> C<InvalidInput> when an input has the wrong length or holds NaN or infinity, or C<out> is too short. C<NoValue> when a step gives no finite number. B<Example:> C<my $o = Signature()-E<gt>OCTONION; my @out = (0) x 8; moufang_left( $o, [ 1, 2, 0, 0, 0, 0, 0, 0 ], [ 0, 1, 3, 0, 0, 0, 0, 0 ], [ 0, 0, 1, 1, 0, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 moufang_right

Measures how far three elements are from a Moufang identity. The result is the zero element in an alternative algebra, such as the octonions. B<Call:> C<moufang_right($sig, \@x, \@y, \@z, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<x>: array ref of numbers; An element of the algebra. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<y>: array ref of numbers; An element of the algebra. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<z>: array ref of numbers; An element of the algebra. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<out> holds at least C<dim> slots. C<t> accepts all three scalar types. B<Returns:> Nothing. Writes C<x (z (y z)) - ((x z) y) z>. The answer is written into C<out>. B<Errors:> C<InvalidInput> when an input has the wrong length or holds NaN or infinity, or C<out> is too short. C<NoValue> when a step gives no finite number. B<Example:> C<my $o = Signature()-E<gt>OCTONION; my @out = (0) x 8; moufang_right( $o, [ 1, 2, 0, 0, 0, 0, 0, 0 ], [ 0, 1, 3, 0, 0, 0, 0, 0 ], [ 0, 0, 1, 1, 0, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 moufang_middle

Measures how far three elements are from a Moufang identity. The result is the zero element in an alternative algebra, such as the octonions. B<Call:> C<moufang_middle($sig, \@x, \@y, \@z, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<x>: array ref of numbers; An element of the algebra. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<y>: array ref of numbers; An element of the algebra. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<z>: array ref of numbers; An element of the algebra. Exactly C<$sig-E<gt>dim> finite numbers, real coefficient first. C<out> holds at least C<dim> slots. C<t> accepts all three scalar types. B<Returns:> Nothing. Writes C<(z x) (y z) - (z (x y)) z>. The answer is written into C<out>. B<Errors:> C<InvalidInput> when an input has the wrong length or holds NaN or infinity, or C<out> is too short. C<NoValue> when a step gives no finite number. B<Example:> C<my $o = Signature()-E<gt>OCTONION; my @out = (0) x 8; moufang_middle( $o, [ 1, 2, 0, 0, 0, 0, 0, 0 ], [ 0, 1, 3, 0, 0, 0, 0, 0 ], [ 0, 0, 1, 1, 0, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 exp

Gives C<e> raised to an element. B<Call:> C<exp($sig, \@a, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<out> holds at least C<dim> slots. C<t> must use C<f32> or C<f64>. B<Returns:> Nothing. The answer is written into C<out>. B<Errors:> An input has the wrong length, or holds NaN or infinity, or C<out> is too short (C<InvalidInput>); or a step gives no finite number (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; exp( $q, [ 1, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 ln

Gives the natural logarithm of an element, the opposite of C<exp>. B<Call:> C<ln($sig, \@a, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<out> holds at least C<dim> slots. C<t> must use C<f32> or C<f64>. Logarithm domain: zero and negative real elements are excluded. A hyperbolic vector needs a real part larger than its size. A null vector needs a positive real part. B<Returns:> Nothing. The answer is written into C<out>. B<Errors:> C<a> has the wrong length or holds NaN or infinity, or C<out> is too short (C<InvalidInput>); C<a> is zero, a negative real number, or outside the set where the logarithm exists, or a step gives no finite number (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; ln( $q, [ 2, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 powf

Raises an element to a real power, such as 0.5 for a square root. B<Call:> C<powf($sig, \@a, $p, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<p>: number; The power. Finite. C<out> holds at least C<dim> slots. C<t> must use C<f32> or C<f64>. Logarithm domain: zero and negative real elements are excluded. A hyperbolic vector needs a real part larger than its size. A null vector needs a positive real part. This also applies when C<p = 0>. B<Returns:> Nothing. The answer is written into C<out>. B<Errors:> C<a> or C<p> is invalid, or C<out> is too short (C<InvalidInput>); C<ln> fails for C<a>, or a step gives no finite number (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; powf( $q, [ 4, 0, 0, 0 ], 0.5, \@out ); print "@out\n";>

=head2 sin

Gives the sine of an element, as a power series in the element. For a real element it equals the usual sine. B<Call:> C<sin($sig, \@a, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<out> holds at least C<dim> slots. C<t> must use C<f32> or C<f64>. B<Returns:> Nothing. The answer is written into C<out>. B<Errors:> C<InvalidInput> when the input has the wrong length or holds NaN or infinity, or C<out> is too short. C<NoValue> when a step gives no finite number. B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; sin( $q, [ 1, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 cos

Gives the cosine of an element, as a power series in the element. For a real element it equals the usual cosine. B<Call:> C<cos($sig, \@a, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<out> holds at least C<dim> slots. C<t> must use C<f32> or C<f64>. B<Returns:> Nothing. The answer is written into C<out>. B<Errors:> C<InvalidInput> when the input has the wrong length or holds NaN or infinity, or C<out> is too short. C<NoValue> when a step gives no finite number. B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; cos( $q, [ 1, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 sinh

Gives the hyperbolic sine of an element, as a power series in the element. For a real element it equals the usual hyperbolic sine. B<Call:> C<sinh($sig, \@a, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<out> holds at least C<dim> slots. C<t> must use C<f32> or C<f64>. B<Returns:> Nothing. The answer is written into C<out>. B<Errors:> C<InvalidInput> when the input has the wrong length or holds NaN or infinity, or C<out> is too short. C<NoValue> when a step gives no finite number. B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; sinh( $q, [ 1, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 cosh

Gives the hyperbolic cosine of an element, as a power series in the element. For a real element it equals the usual hyperbolic cosine. B<Call:> C<cosh($sig, \@a, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<out> holds at least C<dim> slots. C<t> must use C<f32> or C<f64>. B<Returns:> Nothing. The answer is written into C<out>. B<Errors:> C<InvalidInput> when the input has the wrong length or holds NaN or infinity, or C<out> is too short. C<NoValue> when a step gives no finite number. B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 4; cosh( $q, [ 1, 0, 0, 0 ], \@out ); print "@out\n";>

=head2 dual_sin

Gives the sine of a number and its slope. Use it when you need the sine and its derivative in one call. B<Call:> C<dual_sin(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_sin( [ 0, 1 ] ); print "@{$r}\n";>

=head2 dual_cos

Gives the cosine of a number and its slope. B<Call:> C<dual_cos(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_cos( [ 0, 1 ] ); print "@{$r}\n";>

=head2 dual_tan

Gives the tangent of a number and its slope. B<Call:> C<dual_tan(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers; the value is not a pole of tangent. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_tan( [ 0, 1 ] ); print "@{$r}\n";>

=head2 dual_sinh

Gives the hyperbolic sine of a number and its slope. B<Call:> C<dual_sinh(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_sinh( [ 0, 1 ] ); print "@{$r}\n";>

=head2 dual_cosh

Gives the hyperbolic cosine of a number and its slope. B<Call:> C<dual_cosh(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_cosh( [ 1, 1 ] ); print "@{$r}\n";>

=head2 dual_tanh

Gives the hyperbolic tangent of a number and its slope. B<Call:> C<dual_tanh(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_tanh( [ 0, 1 ] ); print "@{$r}\n";>

=head2 dual_atan

Gives the angle whose tangent is the number, and its slope. B<Call:> C<dual_atan(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_atan( [ 1, 1 ] ); print "@{$r}\n";>

=head2 dual_sqrt

Gives the square root of a number and its slope. Use it for a positive value only. B<Call:> C<dual_sqrt(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers; value > 0. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_sqrt( [ 4, 1 ] ); print "@{$r}\n";>

=head2 dual_powf

Raises a positive number to a real power and gives its slope. Use it when the power is not a whole number. B<Call:> C<dual_powf(\@x, $p)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers; value > 0. C<p>: number; The power. Finite. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient or exponent. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_powf( [ 2, 1 ], 3 ); print "@{$r}\n";>

=head2 dual_asin

Gives the arcsine of a number and its slope. Use it when you need the value and its derivative in one call. B<Call:> C<dual_asin(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers; abs(value) < 1. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_asin( [ 0, 1 ] ); print "@{$r}\n";>

=head2 dual_acos

Gives the arccosine of a number and its slope. Use it when you need the value and its derivative in one call. B<Call:> C<dual_acos(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers; abs(value) < 1. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_acos( [ 0, 1 ] ); print "@{$r}\n";>

=head2 dual_asinh

Gives the inverse hyperbolic sine of a number and its slope. Use it when you need the value and its derivative in one call. B<Call:> C<dual_asinh(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_asinh( [ 0, 1 ] ); print "@{$r}\n";>

=head2 dual_acosh

Gives the inverse hyperbolic cosine of a number and its slope. Use it when you need the value and its derivative in one call. B<Call:> C<dual_acosh(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers; value > 1. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_acosh( [ 2, 1 ] ); print "@{$r}\n";>

=head2 dual_atanh

Gives the inverse hyperbolic tangent of a number and its slope. Use it when you need the value and its derivative in one call. B<Call:> C<dual_atanh(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers; abs(value) < 1. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_atanh( [ 0, 1 ] ); print "@{$r}\n";>

=head2 dual_exp_m1

Gives the exp(x) - 1 of a number and its slope. Use it when you need the value and its derivative in one call. B<Call:> C<dual_exp_m1(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_exp_m1( [ 0, 1 ] ); print "@{$r}\n";>

=head2 dual_ln_1p

Gives the ln(1 + x) of a number and its slope. Use it when you need the value and its derivative in one call. B<Call:> C<dual_ln_1p(\@x)> B<Inputs:> C<x>: array ref C<[value, slope]>; A dual number: a value and its slope. Two finite numbers; value > -1. B<Returns:> New array ref C<[f(value), f'(value) * slope]>, two numbers, no unit. B<Errors:> C<InvalidInput> for a wrong length or a NaN or infinite coefficient. C<NoValue> outside the real domain or when a step or result is not finite. The domain applies even when the slope is zero. B<Example:> C<my $r = dual_ln_1p( [ 0, 1 ] ); print "@{$r}\n";>

=head2 left_mul_matrix

Gives the matrix that multiplies by C<a> on the left. B<Call:> C<left_mul_matrix($sig, \@a, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<out>: array ref; Room for the matrix. At least C<dim * dim> slots. C<t> accepts all three scalar types. B<Returns:> Nothing. The row-major C<dim * dim> matrix is written into C<out>. B<Errors:> C<a> has the wrong length or holds NaN or infinity, or C<out> is too short (C<InvalidInput>); a number gets too big for the type (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 16; left_mul_matrix( $q, [ 0, 1, 0, 0 ], \@out ); print "@out\n";>

=head2 right_mul_matrix

Gives the matrix that multiplies by C<a> on the right. B<Call:> C<right_mul_matrix($sig, \@a, \@out [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<out>: array ref; Room for the matrix. At least C<dim * dim> slots. C<t> accepts all three scalar types. B<Returns:> Nothing. The row-major C<dim * dim> matrix is written into C<out>. B<Errors:> C<a> has the wrong length or holds NaN or infinity, or C<out> is too short (C<InvalidInput>); a number gets too big for the type (C<NoValue>). B<Example:> C<my $q = Signature()-E<gt>QUATERNION; my @out = (0) x 16; right_mul_matrix( $q, [ 0, 1, 0, 0 ], \@out ); print "@out\n";>

=head2 cross7

Gives a vector at a right angle to two vectors in seven dimensions. B<Call:> C<cross7($u, $v [, $t])> B<Inputs:> C<u>: array ref of numbers; First vector. Exactly 7 finite numbers. C<v>: array ref of numbers; Second vector. Exactly 7 finite numbers. C<t> accepts all three scalar types. B<Returns:> New array ref of 7 numbers, no unit. B<Errors:> C<InvalidInput> for wrong lengths or nonfinite coefficients. C<NoValue> for overflow in a product or sum. B<Example:> C<my $r = cross7( [ 1, 0, 0, 0, 0, 0, 0 ], [ 0, 1, 0, 0, 0, 0, 0 ] ); print "@{$r}\n";>

=head2 is_zero_divisor_pair

Tells you whether two nonzero elements multiply to exactly zero. B<Call:> C<is_zero_divisor_pair($sig, \@a, \@b [, $t])> B<Inputs:> C<sig> selects the algebra. C<a> is an element array reference. C<b> is an element array reference. C<t> accepts all three scalar types. B<Returns:> A boolean: true when both are nonzero and C<a b> is exactly zero. B<Errors:> C<InvalidInput> when an input has the wrong length or holds NaN or infinity. C<NoValue> when a step gives no finite number. B<Example:> C<my $s = Signature()-E<gt>SPLIT_COMPLEX; print is_zero_divisor_pair( $s, [ 1, 1 ], [ 1, -1 ] ) ? 'yes' : 'no', "\n";>

=head2 two_term_zero_divisors

Lists pairs of two-term elements that multiply to zero in an algebra such as the sedenions. B<Call:> C<two_term_zero_divisors($sig, \@out)> B<Inputs:> C<sig> selects the algebra. C<out>: array ref; Room for entries of 6 numbers C<[i, j, s, k, l, t]>. Any size; extra entries are counted but not stored. B<Returns:> The total count of pairs. The entries that fit are written into C<out>. Each entry C<[i,j,s,k,l,t]> describes C<(e_i + s e_j)(e_k + t e_l) = 0>. Indices satisfy C<i E<lt> j> and C<k E<lt> l>. Signs are 1 or -1. The search follows i, j, s, k, l, t order. An empty output still gives the full count. Unused slots stay intact. B<Errors:> No arithmetic errors for a valid signature and output array reference. B<Example:> C<my $s = Signature()-E<gt>SEDENION; my @out = (0) x 12; print two_term_zero_divisors( $s, \@out ), "\n";>

=head2 is_commutative

Tells you if the order of a product never matters in this algebra. The real and complex numbers pass; the quaternions do not. B<Call:> C<is_commutative($sig)> B<Inputs:> C<sig> selects the algebra. B<Returns:> A boolean: true when all elements commute. B<Errors:> None for a valid signature. The test uses exact basis signs and takes no scalar type. B<Example:> C<my $q = Signature()-E<gt>QUATERNION; print is_commutative( $q ) ? 'yes' : 'no', "\n";>

=head2 is_associative

Tells you if the grouping of a product never matters in this algebra. The quaternions pass; the octonions do not. B<Call:> C<is_associative($sig)> B<Inputs:> C<sig> selects the algebra. B<Returns:> A boolean: true when all elements associate. B<Errors:> None for a valid signature. The test uses exact basis signs and takes no scalar type. B<Example:> C<my $q = Signature()-E<gt>QUATERNION; print is_associative( $q ) ? 'yes' : 'no', "\n";>

=head2 is_alternative

Tells you if regrouping a product that repeats one element is safe in this algebra. The octonions pass; the sedenions do not. B<Call:> C<is_alternative($sig)> B<Inputs:> C<sig> selects the algebra. B<Returns:> A boolean: true when both alternative laws hold. B<Errors:> None for a valid signature. The test uses exact basis signs and takes no scalar type. B<Example:> C<my $q = Signature()-E<gt>QUATERNION; print is_alternative( $q ) ? 'yes' : 'no', "\n";>

=head2 is_flexible

Tells you if C<(a*b)*a> equals C<a*(b*a)> in this algebra. B<Call:> C<is_flexible($sig)> B<Inputs:> C<sig> selects the algebra. B<Returns:> A boolean: true when the flexible law holds. B<Errors:> None for a valid signature. The test uses exact basis signs and takes no scalar type. B<Example:> C<my $q = Signature()-E<gt>QUATERNION; print is_flexible( $q ) ? 'yes' : 'no', "\n";>

=head2 is_composition

Tells you if the size of a product always equals the product of the sizes in this algebra. B<Call:> C<is_composition($sig)> B<Inputs:> C<sig> selects the algebra. B<Returns:> A boolean: true when the norm is multiplicative. B<Errors:> None for a valid signature. The test uses exact basis signs and takes no scalar type. B<Example:> C<my $s = Signature()-E<gt>SEDENION; print is_composition( $s ) ? 'yes' : 'no', "\n";>

=head2 split_polar

Turns a split-complex number into a radius and a boost size (rapidity). B<Call:> C<split_polar(\@z [, $t])> B<Inputs:> C<z>: array ref of numbers; A split-complex number C<[x, y]>. Two finite numbers with C<x E<gt> abs(y)>. C<t> must use C<f32> or C<f64>. B<Returns:> New array ref C<[rho, phi]>: the radius (no unit) and the hyperbolic angle (no unit). B<Errors:> C<z> holds NaN or infinity (C<InvalidInput>); C<z0 E<lt>= |z1|>, or a step gives no finite number (C<NoValue>). A wrong coefficient count throws C<InvalidInput>. B<Example:> C<my $r = split_polar( [ 5, 3 ] ); printf "%.6f %.6f\n", @{$r};>

=head2 split_from_polar

Builds a split-complex number from a radius and a rapidity. It is the reverse of C<split_polar>. B<Call:> C<split_from_polar($rho, $phi [, $t])> B<Inputs:> C<rho>: number; The radius. At least 0. C<phi>: number; The hyperbolic angle. Finite. C<t> must use C<f32> or C<f64>. B<Returns:> New array ref C<[rho cosh(phi), rho sinh(phi)]>. B<Errors:> C<rho> is negative, or C<rho> or C<phi> is NaN or infinity (C<InvalidInput>); C<phi> is so large that the result overflows (C<NoValue>). B<Example:> C<my $r = split_from_polar( 4, 0.693147 ); printf "%.4f %.4f\n", @{$r};>

=head2 to_null_basis

Rewrites a split-complex number with two independent parts, one for each light-like direction. In these parts a product is a plain product of two numbers. B<Call:> C<to_null_basis(\@z [, $t])> B<Inputs:> C<z>: array ref of numbers; A split-complex number C<[a, b]>. Two finite numbers. C<t> accepts all three scalar types. B<Returns:> New array ref C<[a + b, a - b]>. B<Errors:> C<z> holds NaN or infinity (C<InvalidInput>); a sum gets too big for the type (C<NoValue>). A wrong coefficient count throws C<InvalidInput>. B<Example:> C<my $r = to_null_basis( [ 3, 1 ] ); print "@{$r}\n";>

=head2 from_null_basis

Turns the two light-like parts back into the usual two parts. It is the reverse of C<to_null_basis>. B<Call:> C<from_null_basis(\@p [, $t])> B<Inputs:> C<p>: array ref of numbers; The two null coordinates. Two finite numbers. C<t> must use C<f32> or C<f64>. B<Returns:> New array ref: half the sum and half the difference. B<Errors:> C<p> holds NaN or infinity (C<InvalidInput>); a step gives no finite number (C<NoValue>). A wrong coefficient count throws C<InvalidInput>. B<Example:> C<my $r = from_null_basis( [ 4, 2 ] ); print "@{$r}\n";>

=head2 split_sqrt

Gives the principal square root of a split-complex number in the right sector. B<Call:> C<split_sqrt(\@z [, $t])> B<Inputs:> C<z>: array ref of numbers; A split-complex number C<[x, y]>. Two finite numbers with C<x E<gt>= abs(y)>. C<t> must use C<f32> or C<f64>. B<Returns:> New array ref: the principal split-complex square root. B<Errors:> C<InvalidInput> when an input is NaN or infinity. C<NoValue> when C<z> is outside the right sector. A wrong coefficient count throws C<InvalidInput>. A nonfinite step throws C<NoValue>. B<Example:> C<my $r = split_sqrt( [ 5, 3 ] ); print "@{$r}\n";>

=head2 split_sin

Gives the sine of a split-complex number. B<Call:> C<split_sin(\@z [, $t])> B<Inputs:> C<z>: array ref of numbers; A split-complex number. Two finite numbers. C<t> must use C<f32> or C<f64>. B<Returns:> New array ref: the split-complex sine. B<Errors:> C<InvalidInput> when an input is NaN or infinity. C<NoValue> when a step gives no finite number. A wrong coefficient count throws C<InvalidInput>. B<Example:> C<my $r = split_sin( [ 0, 1 ] ); print "@{$r}\n";>

=head2 split_cos

Gives the cosine of a split-complex number. B<Call:> C<split_cos(\@z [, $t])> B<Inputs:> C<z>: array ref of numbers; A split-complex number. Two finite numbers. C<t> must use C<f32> or C<f64>. B<Returns:> New array ref: the split-complex cosine. B<Errors:> C<InvalidInput> when an input is NaN or infinity. C<NoValue> when a step gives no finite number. A wrong coefficient count throws C<InvalidInput>. B<Example:> C<my $r = split_cos( [ 0, 1 ] ); print "@{$r}\n";>

=head2 split_quaternion_to_matrix

Writes a split quaternion as a 2 by 2 matrix. B<Call:> C<split_quaternion_to_matrix(\@q [, $t])> B<Inputs:> C<q>: array ref of numbers; A split quaternion C<[r, e, h, m]>. Four finite numbers. C<t> accepts all three scalar types. B<Returns:> New array ref of 4 numbers, the row-major 2 by 2 matrix C<[r+m, e+h, h-e, r-m]>. B<Errors:> C<q> holds NaN or infinity (C<InvalidInput>); a sum or difference gets too big for the type (C<NoValue>). A wrong coefficient count throws C<InvalidInput>. B<Example:> C<my $r = split_quaternion_to_matrix( [ 1, 2, 3, 4 ] ); print "@{$r}\n";>

=head2 split_quaternion_from_matrix

Reads a 2 by 2 matrix back as a split quaternion. It is the reverse of C<split_quaternion_to_matrix>. B<Call:> C<split_quaternion_from_matrix(\@m [, $t])> B<Inputs:> C<m>: array ref of numbers; A 2 by 2 matrix, row-major. Four finite numbers. C<t>: scalar object, optional; The number type. C<'f32'> or C<'f64'> (default). Use a float type. B<Returns:> New array ref of 4 split-quaternion coefficients. B<Errors:> C<m> holds NaN or infinity (C<InvalidInput>); a step gives no finite number (C<NoValue>). A wrong coefficient count throws C<InvalidInput>. B<Example:> C<my $r = split_quaternion_from_matrix( [ 5, 5, 2, -3 ] ); print "@{$r}\n";>

=head2 split_quaternion_kind

Tells you what kind the vector part of a split quaternion is: 1 for elliptic, 0 for parabolic (also when the vector part is zero) and -1 for hyperbolic. B<Call:> C<split_quaternion_kind(\@q [, $t])> B<Inputs:> C<q>: array ref of numbers; A split quaternion. Four finite numbers. C<t> accepts all three scalar types. B<Returns:> An integer: 1 elliptic, 0 parabolic, -1 hyperbolic, from the sign of the vector norm. B<Errors:> C<q> holds NaN or infinity (C<InvalidInput>); a square or a subtraction gets too big for the type (C<NoValue>). A wrong coefficient count throws C<InvalidInput>. B<Example:> C<print split_quaternion_kind( [ 1, 2, 3, 4 ] ), "\n";>

=head1 ERRORS

Errors are objects derived from L<Math::RiceMath::Algebras::Error>. Catch a call with C<eval>. Copy C<$@> at once. Use C<ref> and C<isa> to check its class. Pass on errors you do not expect. C<Math::RiceMath::Algebras::Error::InvalidInput> stores C<name> and C<reason> fields. It reports a wrong length, a short output array, a nonfinite float input or an unknown scalar kind. C<name()> gives the argument name. C<kind()> returns C<InvalidInput>. C<message()> returns C<invalid input NAME: REASON>. C<Math::RiceMath::Algebras::Error::NoValue> stores a C<reason> field. It reports overflow, a nonfinite intermediate result or a value outside a function's real domain. A zero norm prevents inversion. C<kind()> returns C<NoValue>. C<message()> returns C<no value: REASON>. Both classes inherit C<new(%fields)> and C<throw(%fields)>. A class call to C<throw> constructs an object and dies with it. An object call dies with that object. Printing either object uses C<message>. The reason is a stored field; there is no C<reason()> accessor. A checked step can overflow even when a different order of steps would fit.

=head1 NUMBER TYPES AND ACCURACY

C<scalar_type('f64')> is the default. It uses native Perl double precision arithmetic. C<scalar_type('f32')> rounds each arithmetic step to single precision. Convert input coefficients first with C<$t-E<gt>from_f64($value)>. Float inputs must be finite. Overflow or a nonfinite checked result throws C<NoValue>. C<scalar_type('i64')> uses checked exact integer arithmetic. Its range is -9223372036854775808 to 9223372036854775807. Pass whole numbers. Use decimal strings for large integers so the input does not first lose digits in a floating conversion. The implementation uses core C<Math::BigInt> for checked steps and returns native Perl numeric values. A Perl with 64-bit integers is needed to retain the full range exactly. Do not convert integer strings through C<from_f64> for exact work. Integer arithmetic is available for products, conjugates, norms, identity defects, multiplication matrices, cross products, C<to_null_basis>, and split-quaternion conversion to matrices and classification. Use floating types for inverses, quotients, element elementary functions, polar conversion, C<from_null_basis>, split square roots and trigonometric functions, and matrix conversion back to split quaternions. C<from_null_basis> uses half-sums, so use a float type. C<basis_product>, the property checks and C<two_term_zero_divisors> use exact basis signs and take no scalar type. Dual functions take no scalar type and use native Perl floating arithmetic. They return C<[f(a), b f'(a)]> for C<[a,b]>. The Perl module uses the Rust formulas and coefficient order. Its tests check exact results and generated reference values. A separate error measurement for Perl does not exist. The Rust accuracy measurements are not a Perl error guarantee. Results of Perl elementary functions depend on Perl and its platform math functions.

=head1 SEE ALSO

L<Math::RiceMath::Algebras::Signature>, L<Math::RiceMath::Algebras::Scalar>, L<Math::RiceMath::Algebras::Error>, L<Math::RiceMath::Algebras::Cd>, L<Math::RiceMath::Algebras::Division>, L<Math::RiceMath::Algebras::Dual>, L<Math::RiceMath::Algebras::ExpLog>, L<Math::RiceMath::Algebras::Matrix>, L<Math::RiceMath::Algebras::Properties>, L<Math::RiceMath::Algebras::SplitComplex>, L<Math::RiceMath::Algebras::SplitQuaternion>, L<Math::RiceMath>. The Perl guide is at L<https://github.com/ricemath/ricemath-algebras/blob/HEAD/docs/perl.md>. The project site is L<https://ricemath.com/>.

=head1 SUPPORT

Report problems at L<https://github.com/ricemath/ricemath-algebras/issues>. The CPAN documentation page is L<https://metacpan.org/pod/Math::RiceMath::Algebras>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 COPYRIGHT AND LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See the LICENSE file in this distribution. See also L<https://justanyone.com>.

=cut
