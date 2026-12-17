package Math::RiceMath::Uncertain;
use strict;
use warnings;
use Exporter 'import';
our $VERSION = 'v0.1.2';
use Math::RiceMath::Uncertain::Error;
use Math::RiceMath::Uncertain::Uncertain
    qw(covariance correlation covariance_matrix correlated_values erf erfc gamma);
use Math::RiceMath::Uncertain::Mc    qw(monte_carlo);
use Math::RiceMath::Uncertain::Fixed ();
our @EXPORT_OK
    = qw(UncertainN McResult monte_carlo VarId Uncertain UncertainError covariance correlation covariance_matrix correlated_values erf erfc gamma);
sub UncertainN     { return 'Math::RiceMath::Uncertain::UncertainN' }
sub McResult       { return 'Math::RiceMath::Uncertain::McResult' }
sub VarId          { return 'Math::RiceMath::Uncertain::VarId' }
sub Uncertain      { return 'Math::RiceMath::Uncertain::Uncertain' }
sub UncertainError { return 'Math::RiceMath::Uncertain::UncertainError' }
1;
__END__

=head1 NAME

Math::RiceMath::Uncertain - calculate with measured values and their uncertainties

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Uncertain qw(Uncertain covariance correlation);

    my $x = Uncertain()->new( 2, 0.5 );
    printf "x: %.1f +- %.1f\n", $x->nominal(), $x->std_dev();
    printf "covariance: %.2f\n", covariance( $x, $x );
    printf "correlation: %.1f\n", correlation( $x, $x );

=head1 DESCRIPTION

This pure-Perl library propagates measurement uncertainty with first-order derivatives.
Values from shared inputs keep their covariance. Monte Carlo can check nonlinear formulas.
There are no non-core runtime dependencies. Values use Perl native floating point.

=head1 INSTALLATION

Use Perl 5.20 or newer. Install the distribution with:

    cpanm Math::RiceMath::Uncertain

=head1 EXPORTS

Nothing is exported by default. Select names from C<@EXPORT_OK>:

    use Math::RiceMath::Uncertain qw(Uncertain covariance);

Class name functions take no arguments. They return class name strings without errors.

=head1 FUNCTIONS

Examples assume their names were imported. Use consistent units.

=head2 Uncertain

C<Uncertain()> returns C<Math::RiceMath::Uncertain::Uncertain>, the measured-value class.
C<new($nominal, $std_dev)> creates an independent object. The nominal can be any number.
The deviation must be nonnegative and not NaN; infinity is accepted.
Invalid deviations throw C<InvalidStdDev>. Exhausted identities throw C<VarIdExhausted>.

    my $x = Uncertain()->new( 4.00, 0.02 );

=head2 UncertainN

C<UncertainN()> returns C<Math::RiceMath::Uncertain::UncertainN>, the indexed-input class.
C<input($n, $index, $nominal, $std_dev)> returns an object or undef for invalid input.
Use an integer size C<$n E<gt>= 0> and an index from 0 to C<$n - 1>. Nominals can be any number.
Deviations must be nonnegative and not NaN. Reuse an index only for the same input and deviation.
No library errors are thrown by C<input>.

    my $p = UncertainN()->input( 2, 0, 3, 0.1 );

=head2 VarId

C<VarId()> returns C<Math::RiceMath::Uncertain::VarId>, the independent input identity class.
C<new()> takes no arguments. It returns an object with an unsigned decimal string C<value>.
It throws C<VarIdExhausted> when the counter is exhausted.

    my $id = VarId()->new();

=head2 UncertainError

C<UncertainError()> returns C<Math::RiceMath::Uncertain::UncertainError>, the error base class.
C<new($kind)> takes a kind from L</ERRORS> and returns an object without throwing a library error.
C<kind()> and C<message()> read string fields. C<throw($kind)> throws the object.

    my $err = UncertainError()->new('InvalidStdDev');

=head2 covariance

C<covariance($a, $b)> measures shared input contributions between two C<Uncertain> objects.
There are no further domain limits. It returns a number in the product of the value units.
Independent inputs give zero. NaN contributions can give NaN. Valid objects cause no library error.

    my $cov = covariance( Uncertain()->new( 2, 0.5 ), Uncertain()->new( 1, 0.1 ) );

=head2 correlation

C<correlation($a, $b)> returns scaled covariance for two C<Uncertain> objects.
There are no further domain limits. The result is dimensionless, from -1 to 1 for finite spreads.
Zero uncertainty or NaN contributions can give NaN. Valid objects cause no library error.

    my $x = Uncertain()->new( 2, 0.5 );
    my $rho = correlation( $x, $x );

=head2 covariance_matrix

C<covariance_matrix($values)> calculates every pair's covariance.
The input is an array reference of C<Uncertain> objects; it can be empty.
It returns an array reference of rows, with one row and column per value.
Entries have the product of the value units. Valid objects cause no library error.

    my $m = covariance_matrix( [ Uncertain()->new( 2, 0.5 ) ] );

=head2 correlated_values

C<correlated_values($nominals, $cov)> makes measured values from a covariance table.
Nominals are an array reference of numbers; it can be empty. Covariance is an array of rows.
Its dimensions must match the nominals. Entries must be finite, symmetric and positive semidefinite.
Symmetry and negative residuals use tolerance C<1e-12> times the largest absolute entry.
It returns an array reference of C<Uncertain> objects. Entries have the product of the value units.
Invalid matrices throw C<DimensionMismatch>, C<NonFiniteCovariance>, C<NotSymmetric>, or
C<NotPositiveSemidefinite>. Allocation can throw C<VarIdExhausted>.

    my $v = correlated_values( [ 1, 2 ], [ [ 0.04, 0.01 ], [ 0.01, 0.09 ] ] );

=head2 erf

C<erf($value)> calculates the error function with propagated uncertainty.
Input is a dimensionless C<Uncertain> object with any real nominal. Output is C<Uncertain>.
It throws no library error. NaN can give NaN results or uncertainty.

    my $r = erf( Uncertain()->new( 2, 0.5 ) );

=head2 erfc

C<erfc($value)> calculates one minus the error function with propagated uncertainty.
Input is a dimensionless C<Uncertain> object with any real nominal. Output is C<Uncertain>.
It throws no library error. NaN can give NaN results or uncertainty.

    my $r = erfc( Uncertain()->new( 2, 0.5 ) );

=head2 gamma

C<gamma($value)> extends the factorial to real numbers with propagated uncertainty.
Input is a dimensionless C<Uncertain> object. Output is C<Uncertain>.
For a finite defined value, the nominal must not be zero or a negative whole number.
It throws no library error. Outside the domain, results can be NaN or infinite.
Undefined active derivatives give NaN uncertainty.

    my $r = gamma( Uncertain()->new( 2, 0.5 ) );

=head2 monte_carlo

C<monte_carlo($inputs, $f, $samples, $seed)> tries normal draws through a formula.
Inputs are an array reference of C<Uncertain> objects; it can be empty. Correlations are preserved.
The callback takes an array reference of numbers and returns one number.
Use a nonnegative integer sample count and an unsigned 64-bit seed. Perl integers must be 64-bit.
The same seed gives the same stream. It returns a C<McResult> object.
Fields are C<samples>, C<mean>, C<std_dev>, C<low>, and C<high>.
The spread uses divisor C<samples - 1>; quantiles use nearest ranks 2.5 and 97.5 percent.
Zero samples or covariance that cannot be factored give NaN summary fields without callbacks.
One sample gives NaN spread. It throws no library error. Callback exceptions propagate unchanged.

    my $x = Uncertain()->new( 2, 0.5 );
    my $mc = monte_carlo( [$x], sub { 2 * $_[0][0] }, 1000, 7 );

=head2 McResult

C<McResult()> returns C<Math::RiceMath::Uncertain::McResult>, the summary class.
C<new(%fields)> returns a hash-based object. It stores supplied fields without validation.
It throws no library error. Normally, obtain it from C<monte_carlo>.

    my $mc = McResult()->new( samples => 3, mean => 0, std_dev => 2, low => -2, high => 2 );

=head1 ERRORS

Catch exceptions with C<eval>. All errors inherit from C<UncertainError()> and
C<Math::RiceMath::Uncertain::Error>. C<kind()> and C<message()> read matching string fields.
String conversion gives the message. C<new($kind)> constructs a base error.
Subclasses infer an omitted kind. C<throw(@args)> constructs and throws an object.

The subclasses below have prefix C<Math::RiceMath::Uncertain::Error::>:

C<InvalidStdDev>: C<Uncertain-E<gt>new> received a negative or NaN deviation.

C<DimensionMismatch>: C<correlated_values> received the wrong table dimensions.

C<NonFiniteCovariance>: C<correlated_values> received an infinite or NaN entry.

C<NotSymmetric>: C<correlated_values> found asymmetry beyond the tolerance.

C<NotPositiveSemidefinite>: C<correlated_values> found a negative residual beyond tolerance,
an inconsistent zero pivot, or a non-finite intermediate result.

C<VarIdExhausted>: C<VarId-E<gt>new> cannot allocate another identity.
C<Uncertain-E<gt>new> and C<correlated_values> can also throw it.

=head1 NUMBER TYPES AND ACCURACY

Values use native floating point (64-bit C<f64> on supported Perl), including C<UncertainN>.
There is no single precision form. C<exact> means zero uncertainty, not exact integer arithmetic.
Numeric strings use normal Perl conversion, not arbitrary precision measurement arithmetic.
Input identities are decimal strings allocated with core C<Math::BigInt>.
Seeds are unsigned 64-bit integers. Floating conversion can lose their low bits.

Tests replay Rust reference rows at their stated tolerances. The calculation steps match Rust.
The Monte Carlo integer stream matches Rust. Host transcendental results can differ from C<libm>.
First-order propagation is a local linear approximation. Use Monte Carlo to check nonlinearity.

=head1 SEE ALSO

L<Math::RiceMath::Uncertain::Uncertain>, L<Math::RiceMath::Uncertain::Fixed>,
L<Math::RiceMath::Uncertain::Mc>, L<Math::RiceMath::Uncertain::Error>, L<Math::RiceMath>.

L<Perl guide|https://github.com/ricemath/ricemath-uncertain/blob/HEAD/docs/perl.md> and
L<RiceMath|https://ricemath.com/>.

=head1 SUPPORT

Report a fault or ask a question on the L<issue
tracker|https://github.com/ricemath/ricemath-uncertain/issues>. See the L<MetaCPAN
page|https://metacpan.org/pod/Math::RiceMath::Uncertain>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option. See the distribution's LICENSE file.

L<https://justanyone.com>

=cut
