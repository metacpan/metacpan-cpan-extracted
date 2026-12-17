package Math::RiceMath::Gum;

use strict;
use warnings;

our $VERSION = 'v0.1.2';

use Math::RiceMath::Gum::Error;
use Math::RiceMath::Gum::Scalar;
use Math::RiceMath::Gum::Combine;
use Math::RiceMath::Gum::Dual;
use Math::RiceMath::Gum::Jet;
use Math::RiceMath::Gum::Normal;
use Math::RiceMath::Gum::Sampling;
use Math::RiceMath::Gum::SecondOrder;
use Math::RiceMath::Gum::StudentT;
use Math::RiceMath::Gum::Coverage;
use Math::RiceMath::Gum::Summary;
use Math::RiceMath::Gum::Welch;
use Math::RiceMath::Gum::Budget;
use Exporter 'import';
our @EXPORT_OK = qw(
    effective_degrees_of_freedom type_b_degrees_of_freedom type_b_rectangular type_b_triangular type_b_arcsine type_b_trapezoidal type_b_curvilinear_trapezoidal
    uncertainty_budget uncertainty_contributions contribution_shares relative_uncertainty_power_model
    combined_standard_uncertainty combined_standard_uncertainty_correlated
    combined_standard_uncertainty_covariance output_covariance output_correlation
    normal_cdf normal_quantile uniform_open sample second_order_standard_uncertainty
    sensitivity_coefficients mixed_derivatives
    student_t_cdf student_t_quantile
    coverage_factor_trapezoidal coverage_probability_trapezoidal coverage_factor_arcsine
    coverage_factor expanded_uncertainty coverage_probability
    coverage_region_probability coverage_region_factor
    type_a_evaluation type_a_covariance_of_means type_a_correlation mc_summary
    gum_validation mc_multivariate_summary mc_coverage_region_factor
);

{
    my @summary_names = qw(
        type_a_evaluation type_a_covariance_of_means type_a_correlation mc_summary
        gum_validation mc_multivariate_summary mc_coverage_region_factor
    );
    my @coverage_names = qw(
        coverage_factor_trapezoidal coverage_probability_trapezoidal coverage_factor_arcsine
        coverage_factor expanded_uncertainty coverage_probability
        coverage_region_probability coverage_region_factor
    );
    my %home = (
        (   map { $_ => 'Welch' }
                qw(effective_degrees_of_freedom type_b_degrees_of_freedom type_b_rectangular type_b_triangular type_b_arcsine type_b_trapezoidal type_b_curvilinear_trapezoidal)
        ),
        (   map { $_ => 'Budget' }
                qw(uncertainty_budget uncertainty_contributions contribution_shares relative_uncertainty_power_model)
        ),
        (   map { $_ => 'MonteCarlo' }
                qw(monte_carlo_fixed monte_carlo_fixed_correlated monte_carlo_adaptive)
        ),

        sensitivity_coefficients          => 'Dual',
        mixed_derivatives                 => 'Jet',
        normal_cdf                        => 'Normal',
        normal_quantile                   => 'Normal',
        uniform_open                      => 'Sampling',
        sample                            => 'Sampling',
        second_order_standard_uncertainty => 'SecondOrder',
        student_t_cdf                     => 'StudentT',
        student_t_quantile                => 'StudentT',
        ( map { $_ => 'Summary' } @summary_names ),
        ( map { $_ => 'Coverage' } @coverage_names ),
    );

    for my $name (@EXPORT_OK) {
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- re-export
        *{$name} = \&{ 'Math::RiceMath::Gum::' . ( $home{$name} || 'Combine' ) . "::$name" };
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::Gum - propagation of measurement uncertainty (GUM) and coverage statistics, in pure Perl

=head1 VERSION

This document describes version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Gum qw(
        combined_standard_uncertainty normal_quantile coverage_factor
        type_b_rectangular
    );

    printf "Combined standard uncertainty: %.6f\n",
        combined_standard_uncertainty( [ 3, 2 ], [ 0.1, 0.2 ] );
    printf "Normal quantile at 0.975: %.6f\n", normal_quantile(0.975);
    printf "Coverage factor at p=0.95, nu=10: %.6f\n", coverage_factor( 0.95, 10 );
    printf "Rectangular standard uncertainty: %.6f\n", type_b_rectangular(0.3);

=head1 DESCRIPTION

This module calculates the propagation of uncertainty as the Guide to the
Expression of Uncertainty in Measurement (GUM) describes it. It gives
combined and expanded uncertainties, Type A and Type B evaluations, degrees of
freedom, coverage factors, normal and Student t functions, uncertainty
budgets, and Monte Carlo summaries. It is a port of the public functions of
the Rust crate of this library.

The module is pure Perl. It needs no module outside the Perl core. The tests
need C<Test2::V0>.

=head1 INSTALLATION

Install the module from CPAN:

    cpanm Math::RiceMath::Gum

The module needs Perl 5.20 or newer, with 64-bit integers.

=head1 EXPORTS

The module exports nothing by default. Name each function that you want in
the C<use> line. Every function in C<@EXPORT_OK> is listed under
L</FUNCTIONS>.

    use Math::RiceMath::Gum qw(combined_standard_uncertainty);

=head1 FUNCTIONS

Matrices are flat array references, row by row. Lists are array references.
See L<Math::RiceMath::Gum::Combine> and the other submodules for the code
behind each function.

Single precision: put C<< local $Math::RiceMath::Gum::Combine::PRECISION = 32; >> before a call. The port then rounds each step to 32 bits.

Every function can also throw C<< Math::RiceMath::Gum::Error::NoValue >> (field C<< reason >>) when the inputs are valid but the result does not exist or is not a finite number. Change the inputs so that the result is finite.

=head2 effective_degrees_of_freedom

Tells you how much data supports the final uncertainty. You need it to choose the right coverage factor when some inputs come from few measurements.

Call: C<< my $result = effective_degrees_of_freedom(\@c, \@u, \@nu); >> Import it with C<< use Math::RiceMath::Gum qw(effective_degrees_of_freedom); >>.

Inputs:
C<< c >>. Type: array reference of numbers. Meaning: the sensitivity coefficients, in the unit of the result per unit of each input. Limits: Each must be finite.

C<< u >>. Type: array reference of numbers. Meaning: the standard uncertainties, in the unit of each input. Limits: Each must be finite and not negative.

C<< nu >>. Type: array reference of numbers. Meaning: the degrees of freedom of each input, with no unit. Limits: Each must be greater than 0. Infinity is allowed.

Result: The effective degrees of freedom, with no unit. It can be infinity.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: an input is not finite (except infinity in C<< nu >>), a standard uncertainty is negative, a degrees-of-freedom value is zero or negative, a list is empty or has the wrong length, or all contributions are zero. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(effective_degrees_of_freedom);
    printf "%.6g\n", effective_degrees_of_freedom( [1, 1, 1], [0.5, 0.3, 0.2], [5, 10, 20] );

Method: It uses the Welch-Satterthwaite formula, which divides the fourth power of the combined uncertainty by the sum of each contribution to the fourth power over its degrees of freedom.

=head2 type_b_degrees_of_freedom

Tells you how many degrees of freedom to use for an uncertainty that does not come from repeated measurements. You say how sure you are of that uncertainty.

Call: C<< my $result = type_b_degrees_of_freedom($relative_uncertainty); >> Import it with C<< use Math::RiceMath::Gum qw(type_b_degrees_of_freedom); >>.

Inputs:
C<< relative_uncertainty >>. Type: number. Meaning: how uncertain the uncertainty itself is, as a fraction with no unit. Limits: It must be finite and not negative. A value of 0.25 means 25 percent.

Result: The degrees of freedom, with no unit. A value of 0 gives infinity.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: the input is not finite or is negative, or the result is too large to store. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(type_b_degrees_of_freedom);
    printf "%.6g\n", type_b_degrees_of_freedom( 0.25 );

Method: It divides 1 by two times the square of the relative uncertainty.

=head2 type_b_rectangular

Turns the limits of a value into a standard uncertainty when every value between the limits is equally likely.

Call: C<< my $result = type_b_rectangular($half_width); >> Import it with C<< use Math::RiceMath::Gum qw(type_b_rectangular); >>.

Inputs:
C<< half_width >>. Type: number. Meaning: the distance from the centre to a limit, in the unit of the quantity. Limits: It must be finite and not negative.

Result: The standard uncertainty, in the unit of the half-width.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: the half-width is not finite or is negative. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(type_b_rectangular);
    printf "%.6g\n", type_b_rectangular( 0.3 );

Method: It divides the half-width by the square root of 3.

=head2 type_b_triangular

Turns the limits of a value into a standard uncertainty when values near the centre are more likely than values near the limits.

Call: C<< my $result = type_b_triangular($half_width); >> Import it with C<< use Math::RiceMath::Gum qw(type_b_triangular); >>.

Inputs:
C<< half_width >>. Type: number. Meaning: the distance from the centre to a limit, in the unit of the quantity. Limits: It must be finite and not negative.

Result: The standard uncertainty, in the unit of the half-width.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: the half-width is not finite or is negative. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(type_b_triangular);
    printf "%.6g\n", type_b_triangular( 0.3 );

Method: It divides the half-width by the square root of 6.

=head2 type_b_arcsine

Turns the limits of a value into a standard uncertainty when the value swings between the limits and is most often near them.

Call: C<< my $result = type_b_arcsine($half_width); >> Import it with C<< use Math::RiceMath::Gum qw(type_b_arcsine); >>.

Inputs:
C<< half_width >>. Type: number. Meaning: the distance from the centre to a limit, in the unit of the quantity. Limits: It must be finite and not negative.

Result: The standard uncertainty, in the unit of the half-width.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: the half-width is not finite or is negative. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(type_b_arcsine);
    printf "%.6g\n", type_b_arcsine( 0.3 );

Method: It divides the half-width by the square root of 2.

=head2 type_b_trapezoidal

Turns the limits of a value into a standard uncertainty when the distribution is a trapezoid: flat in the middle and sloped at the ends.

Call: C<< my $result = type_b_trapezoidal($half_width, $beta); >> Import it with C<< use Math::RiceMath::Gum qw(type_b_trapezoidal); >>.

Inputs:
C<< half_width >>. Type: number. Meaning: the distance from the centre to a limit, in the unit of the quantity. Limits: It must be finite and not negative.

C<< beta >>. Type: number. Meaning: the ratio of the flat half-width to the full half-width, with no unit. Limits: It must be from 0 to 1.

Result: The standard uncertainty, in the unit of the half-width.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: the half-width or C<< beta >> is not finite, the half-width is negative, or C<< beta >> is outside 0 to 1. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(type_b_trapezoidal);
    printf "%.6g\n", type_b_trapezoidal( 0.3, 0.5 );

Method: It multiplies the half-width by the square root of (1 + beta squared) over 6.

=head2 type_b_curvilinear_trapezoidal

Turns the limits of a value into a standard uncertainty when the limits themselves are not exact, as for a volume that depends on temperature.

Call: C<< my $result = type_b_curvilinear_trapezoidal($half_width, $d); >> Import it with C<< use Math::RiceMath::Gum qw(type_b_curvilinear_trapezoidal); >>.

Inputs:
C<< half_width >>. Type: number. Meaning: the half-width of the outer limits, in the unit of the quantity. Limits: It must be finite and not negative.

C<< d >>. Type: number. Meaning: how much the limits can move, in the same unit. Limits: It must be from 0 to the half-width.

Result: The standard uncertainty, in the unit of the half-width.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: a value is not finite, the half-width is negative, or C<< d >> is outside 0 to the half-width. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(type_b_curvilinear_trapezoidal);
    printf "%.6g\n", type_b_curvilinear_trapezoidal( 0.3, 0.1 );

Method: It takes the square root of a squared over 3 plus d squared over 9, where a is the half-width.

=head2 uncertainty_budget

Does the whole job in one call. It finds the result, its uncertainty and the range to report. Use it when you want one answer and not each step.

Call: C<< my $result = uncertainty_budget($model, \@x, \@u, \@nu, \@r, $p, \@work, \@c); >> Import it with C<< use Math::RiceMath::Gum qw(uncertainty_budget); >>.

Inputs:
C<< model >>. Type: C<< Model >> object. Meaning: your model, written with the C<< Model >> trait. Limits: none

C<< x >>. Type: array reference of numbers. Meaning: the input values, in their own units. Limits: Each must be finite. The list must have at least one value.

C<< u >>. Type: array reference of numbers. Meaning: the standard uncertainties, in the unit of each input. Limits: Each must be finite and not negative.

C<< nu >>. Type: array reference of numbers. Meaning: the degrees of freedom of each input, with no unit. Limits: Each must be greater than 0. Infinity is allowed.

C<< r >>. Type: array reference of numbers. Meaning: the correlation matrix, or none. Limits: If you give it, every C<< nu >> must be infinity.

C<< p >>. Type: number. Meaning: the coverage probability, with no unit. Limits: It must be finite and strictly between 0 and 1.

C<< work >>. Type: array reference of numbers. Meaning: a work list of dual numbers, as long as C<< x >>. Limits: none

C<< c >>. Type: array reference of numbers. Meaning: an output list, as long as C<< x >>, for the sensitivity coefficients. Limits: none

Result: A budget with the result C<< y >>, the combined standard uncertainty, the effective degrees of freedom, the coverage factor and the expanded uncertainty.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: any step below it fails, or when you give a correlation matrix and a finite degrees-of-freedom value. Correct the input that C<< name >> gives, and call again.

C<< Math::RiceMath::Gum::Error::NoConvergence >> (field C<< reason >>): an iterative search did not end within its limit. Check that the inputs are in the usual range, then call again.

Example:

    use Math::RiceMath::Gum qw(uncertainty_budget);
    my $model = Math::RiceMath::Gum::Model->new( eval => sub { $_[0][0] * $_[0][1] } );
    my @c = (0, 0);
    my $b = uncertainty_budget( $model, [2, 3], [0.1, 0.2], [10, 10], undef, 0.95, [ 0, 0 ], \@c );
    printf "y = %.6g, uc = %.6g, nu_eff = %.6g, k = %.6g, U = %.6g\n", @{$b}{qw(y combined_standard_uncertainty effective_degrees_of_freedom coverage_factor expanded_uncertainty)};

Method: It runs the sensitivity, combination, degrees-of-freedom and coverage steps in this order.

=head2 uncertainty_contributions

Tells you how much each input adds to the combined uncertainty, in the unit of the result.

Call: C<< my $result = uncertainty_contributions(\@c, \@u, \@out); >> Import it with C<< use Math::RiceMath::Gum qw(uncertainty_contributions); >>.

Inputs:
C<< c >>. Type: array reference of numbers. Meaning: the sensitivity coefficients, in the unit of the result per unit of each input. Limits: Each must be finite.

C<< u >>. Type: array reference of numbers. Meaning: the standard uncertainties of the inputs, in the unit of each input. Limits: Each must be finite and not negative.

C<< out >>. Type: array reference of numbers. Meaning: the buffer for the answer. Limits: It must be as long as C<< c >>.

Result: The combined standard uncertainty, in the unit of the result. It also writes the absolute contribution of each input into C<< out >>.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: a value is not finite, an uncertainty is negative, a list is empty, or the lists have different lengths. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(uncertainty_contributions);
    my @out = (0, 0);
    my $uc = uncertainty_contributions( [3, 2], [0.1, 0.2], \@out );
    printf "uc = %.6g, out = %s\n", $uc, join q{ }, map { sprintf q{%.6g}, $_ } @out;

Method: It writes the absolute value of each coefficient times its uncertainty, and returns the root of the sum of their squares.

=head2 contribution_shares

Tells you what share of the total variance each input causes, so you can see which input to improve first.

Call: C<< my $result = contribution_shares(\@c, \@u, \@out); >> Import it with C<< use Math::RiceMath::Gum qw(contribution_shares); >>.

Inputs:
C<< c >>. Type: array reference of numbers. Meaning: the sensitivity coefficients, in the unit of the result per unit of each input. Limits: Each must be finite.

C<< u >>. Type: array reference of numbers. Meaning: the standard uncertainties of the inputs, in the unit of each input. Limits: Each must be finite and not negative.

C<< out >>. Type: array reference of numbers. Meaning: the buffer for the answer. Limits: It must be as long as C<< c >>.

Result: The combined standard uncertainty, in the unit of the result. It also writes the share of each input into C<< out >>, with no unit. The shares add up to 1.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: a value is not finite, an uncertainty is negative, a list is empty, the lists have different lengths, or the combined uncertainty is zero. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(contribution_shares);
    my @out = (0, 0);
    my $uc = contribution_shares( [3, 2], [0.1, 0.2], \@out );
    printf "uc = %.6g, out = %s\n", $uc, join q{ }, map { sprintf q{%.6g}, $_ } @out;

Method: It divides the square of each contribution by the sum of all squares.

=head2 relative_uncertainty_power_model

Gives the relative uncertainty of a result that is a product of inputs, each raised to a power. Use it for rules such as area = length times width.

Call: C<< my $result = relative_uncertainty_power_model(\@p, \@x, \@u); >> Import it with C<< use Math::RiceMath::Gum qw(relative_uncertainty_power_model); >>.

Inputs:
C<< p >>. Type: array reference of numbers. Meaning: the exponent of each input, with no unit. Limits: Each must be finite.

C<< x >>. Type: array reference of numbers. Meaning: the values of the inputs, in their own units. Limits: Each must be finite and not zero.

C<< u >>. Type: array reference of numbers. Meaning: the standard uncertainties of the inputs, in the unit of each input. Limits: Each must be finite and not negative.

Result: The relative uncertainty of the result, with no unit.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: a value is not finite, an input value is zero, an uncertainty is negative, or the lists have different lengths. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(relative_uncertainty_power_model);
    printf "%.6g\n", relative_uncertainty_power_model( [1, 1], [2, 3], [0.1, 0.2] );

Method: It takes the root of the sum of the squares of each exponent times the relative uncertainty of its input.

=head2 combined_standard_uncertainty

Tells you how uncertain a result is when you know how uncertain each input is and how much each input changes the result. Use it when the inputs are not linked to each other.

Call: C<< my $result = combined_standard_uncertainty(\@c, \@u); >> Import it with C<< use Math::RiceMath::Gum qw(combined_standard_uncertainty); >>.

Inputs:
C<< c >>. Type: array reference of numbers. Meaning: the sensitivity coefficients, in the unit of the result per unit of each input. Limits: Each must be finite. The list must have at least one value.

C<< u >>. Type: array reference of numbers. Meaning: the standard uncertainties of the inputs, in the unit of each input. Limits: Each must be finite and not negative. The list must be as long as C<< c >>.

Result: The combined standard uncertainty, in the unit of the result.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: an input is not finite (NaN or infinity), a standard uncertainty is negative, a list is empty, or the lists have different lengths. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(combined_standard_uncertainty);
    printf "%.6g\n", combined_standard_uncertainty( [3, 2], [0.1, 0.2] );

Method: It adds the squares of each coefficient times its uncertainty and takes the square root.

=head2 combined_standard_uncertainty_correlated

Tells you how uncertain a result is when some inputs are linked to each other. You give the strength of each link as a correlation number.

Call: C<< my $result = combined_standard_uncertainty_correlated(\@c, \@u, \@r); >> Import it with C<< use Math::RiceMath::Gum qw(combined_standard_uncertainty_correlated); >>.

Inputs:
C<< c >>. Type: array reference of numbers. Meaning: the sensitivity coefficients, in the unit of the result per unit of each input. Limits: Each must be finite.

C<< u >>. Type: array reference of numbers. Meaning: the standard uncertainties, in the unit of each input. Limits: Each must be finite and not negative.

C<< r >>. Type: array reference of numbers. Meaning: the correlation matrix, with no unit, as a flat list row by row. Limits: It must hold n times n values. Each value is from -1 to 1, the matrix is symmetric, and the diagonal is 1.

Result: The combined standard uncertainty, in the unit of the result.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: an input is not finite, a list is empty or has the wrong length, the matrix is not symmetric, a diagonal value is not 1, a value is outside -1 to 1, or the matrix gives a negative variance. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(combined_standard_uncertainty_correlated);
    printf "%.6g\n", combined_standard_uncertainty_correlated( [1, 1], [0.1, 0.1], [1, 0.5, 0.5, 1] );

Method: It adds the products of two coefficients, two uncertainties and their correlation for every pair of inputs, then takes the square root.

=head2 combined_standard_uncertainty_covariance

Tells you how uncertain a result is when you know the covariance table of the inputs. Use it when you have covariances and not correlations.

Call: C<< my $result = combined_standard_uncertainty_covariance(\@c, \@v); >> Import it with C<< use Math::RiceMath::Gum qw(combined_standard_uncertainty_covariance); >>.

Inputs:
C<< c >>. Type: array reference of numbers. Meaning: the sensitivity coefficients, in the unit of the result per unit of each input. Limits: Each must be finite.

C<< v >>. Type: array reference of numbers. Meaning: the covariance matrix as a flat list row by row, in the product of the units of the two inputs. Limits: It must hold n times n values. It is symmetric, and the diagonal values are not negative.

Result: The combined standard uncertainty, in the unit of the result.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: an input is not finite, a list is empty or has the wrong length, the matrix is not symmetric, a diagonal value is negative, or the matrix gives a negative variance. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(combined_standard_uncertainty_covariance);
    printf "%.6g\n", combined_standard_uncertainty_covariance( [1, 1], [0.01, 0.005, 0.005, 0.01] );

Method: It adds the products of two coefficients and their covariance for every pair of inputs, then takes the square root.

=head2 output_covariance

Tells you how several results vary together, when you know how each result changes with each input and how the inputs vary together.

Call: C<< output_covariance(\@c, $m, \@v, \@out); >> Import it with C<< use Math::RiceMath::Gum qw(output_covariance); >>.

Inputs:
C<< c >>. Type: array reference of numbers. Meaning: the sensitivity matrix: C<< m >> rows, one row for each result, in the unit of the result per unit of each input. Limits: Each value must be finite.

C<< m >>. Type: integer. Meaning: the number of results, with no unit. Limits: It must be 1 or more.

C<< v >>. Type: array reference of numbers. Meaning: the covariance matrix of the inputs, in the product of the input units. Limits: It must be square and symmetric.

C<< out >>. Type: array reference of numbers. Meaning: the buffer for the answer. Limits: It must hold C<< m*m >> values.

Result: No value. It writes the output covariance matrix into C<< out >>, row by row, in the product of the result units.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: a value is not finite, C<< m >> is 0, or a buffer has the wrong length. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(output_covariance);
    my @out = (0) x 4;
    output_covariance( [1, 2, 3, 4], 2, [0.01, 0, 0, 0.04], \@out );
    print join( ' ', map { sprintf '%.6g', $_ } @out ), "\n";

Method: It computes the matrix product c times v times the transpose of c.

=head2 output_correlation

Turns a covariance matrix of results into a correlation matrix, so you can see how strongly the results are linked.

Call: C<< output_correlation(\@u_y, $m, \@out); >> Import it with C<< use Math::RiceMath::Gum qw(output_correlation); >>.

Inputs:
C<< u_y >>. Type: array reference of numbers. Meaning: the covariance matrix of the results, in the product of the result units. Limits: It must be square, with C<< m*m >> values and no negative diagonal value.

C<< m >>. Type: integer. Meaning: the number of results, with no unit. Limits: It must be 1 or more.

C<< out >>. Type: array reference of numbers. Meaning: the buffer for the answer. Limits: It must hold C<< m*m >> values.

Result: No value. It writes the correlation matrix into C<< out >>, with no unit. Each value is between -1 and 1.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: a value is not finite, C<< m >> is 0, a diagonal value is negative or zero, or a buffer has the wrong length. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(output_correlation);
    my @out = (0) x 4;
    output_correlation( [0.04, 0.02, 0.02, 0.09], 2, \@out );
    print join( ' ', map { sprintf '%.6g', $_ } @out ), "\n";

Method: It divides each covariance by the square root of the two variances that belong to it.

=head2 normal_cdf

Tells you how likely it is that a normal value is at or below a given number. The number is counted in standard deviations from the mean.

Call: C<< my $result = normal_cdf($z); >> Import it with C<< use Math::RiceMath::Gum qw(normal_cdf); >>.

Inputs:
C<< z >>. Type: number. Meaning: the value, in standard deviations, with no unit. Limits: It can be any number, and it can be infinity. It cannot be NaN.

Result: The cumulative probability, from 0 to 1.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< z >> is NaN. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(normal_cdf);
    printf "%.6g\n", normal_cdf( 1.96 );

Method: It evaluates the normal distribution function with the error function.

=head2 normal_quantile

Tells you which value has a given share of the normal values below it. It is the opposite of C<< normal_cdf >>.

Call: C<< my $result = normal_quantile($p); >> Import it with C<< use Math::RiceMath::Gum qw(normal_quantile); >>.

Inputs:
C<< p >>. Type: number. Meaning: the cumulative probability, with no unit. Limits: It must be finite and strictly between 0 and 1.

Result: The value, in standard deviations, with no unit.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< p >> is not finite, or is 0 or 1 or outside that range. Correct the input that C<< name >> gives, and call again.

C<< Math::RiceMath::Gum::Error::NoConvergence >> (field C<< reason >>): an iterative search did not end within its limit. Check that the inputs are in the usual range, then call again.

Example:

    use Math::RiceMath::Gum qw(normal_quantile);
    printf "%.6g\n", normal_quantile( 0.975 );

Method: It inverts the normal distribution function with a rational approximation and a refinement step.

=head2 uniform_open

Turns random bits into a random number between 0 and 1. The number is never exactly 0 and never exactly 1.

Call: C<< my $result = uniform_open($bits); >> Import it with C<< use Math::RiceMath::Gum qw(uniform_open); >>.

Inputs:
C<< bits >>. Type: integer or integer string. Meaning: 64 random bits as an unsigned integer. Limits: Any value is allowed.

Result: A number strictly between 0 and 1, with no unit.

Errors thrown:
This function throws no error.

Example:

    use Math::RiceMath::Gum qw(uniform_open);
    printf "%.6g\n", uniform_open('9223372036854775808');

Method: It uses the top bits of the integer and adds one half, so that the value is exact.

=head2 sample

Draws one random value from a distribution that you describe. Use it to try one possible value of an input.

Call: C<< my $result = sample($distribution, $rng); >> Import it with C<< use Math::RiceMath::Gum qw(sample); >>.

Inputs:
C<< distribution >>. Type: C<< Distribution >> object. Meaning: one of normal (mean and standard deviation), rectangular (lower and upper), triangular (lower, mode and upper), arcsine (lower and upper) or Student t (mean, scale and degrees of freedom). Limits: The numbers are in the unit of the quantity.

C<< rng >>. Type: C<< RandomSource >> object. Meaning: your random source. Limits: none

Result: One random value, in the unit of the quantity.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: a number is not finite, a standard deviation or scale is negative, C<< upper >> is not greater than C<< lower >>, the mode is outside the bounds, the degrees of freedom are not positive, or a gamma draw does not converge. Correct the input that C<< name >> gives, and call again.

C<< Math::RiceMath::Gum::Error::NoConvergence >> (field C<< reason >>): an iterative search did not end within its limit. Check that the inputs are in the usual range, then call again.

Example:

    use Math::RiceMath::Gum qw(sample);
    my $rng = Math::RiceMath::Gum::RandomSource->new( next_u64 => sub { '9223372036854775808' } );
    my $d = Math::RiceMath::Gum::Distribution->new( kind => 'rectangular', lower => 1, upper => 3 );
    printf "%.6g\n", sample( $d, $rng );

Method: It uses the Box-Muller method for the normal distribution and the Marsaglia-Tsang method for the gamma draw of the Student t distribution.

=head2 second_order_standard_uncertainty

Tells you how uncertain a result is when the model bends a lot. The simple method can be too small then. Use this one when the inputs are independent and follow the normal distribution.

Call: C<< my $result = second_order_standard_uncertainty($model, \@x, \@u, \@work); >> Import it with C<< use Math::RiceMath::Gum qw(second_order_standard_uncertainty); >>.

Inputs:
C<< model >>. Type: C<< Model >> object. Meaning: your model, written with the C<< Model >> trait. Limits: none

C<< x >>. Type: array reference of numbers. Meaning: the input values, in their own units. Limits: Each must be finite. The list must have at least one value.

C<< u >>. Type: array reference of numbers. Meaning: the standard uncertainties, in the unit of each input. Limits: Each must be finite and not negative. The list must be as long as C<< x >>.

C<< work >>. Type: array reference of numbers. Meaning: a work list of jets, as long as C<< x >>. Limits: none

Result: The combined standard uncertainty with second-order terms, in the unit of the result.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: an input is not finite, a list is empty or has the wrong length, a standard uncertainty is negative, or the result is not a real number. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(second_order_standard_uncertainty);
    my $model = Math::RiceMath::Gum::Model->new( eval => sub { $_[0][0] * $_[0][1] } );
    printf "%.6g\n", second_order_standard_uncertainty( $model, [2, 3], [0.1, 0.2], [ 0, 0 ] );

Method: It adds the second derivatives of the model to the first-order sum, using jets.

=head2 sensitivity_coefficients

Tells you how much the result changes when you change one input a little. It does this for every input, and it also gives you the result itself. You write the model one time and the library does the rest.

Call: C<< my $result = sensitivity_coefficients($model, \@x, \@work, \@c); >> Import it with C<< use Math::RiceMath::Gum qw(sensitivity_coefficients); >>.

Inputs:
C<< model >>. Type: C<< Model >> object. Meaning: your model, written with the C<< Model >> trait. Limits: none

C<< x >>. Type: array reference of numbers. Meaning: the input values, in their own units. Limits: Each must be finite. The list must have at least one value.

C<< work >>. Type: array reference of numbers. Meaning: a work list of dual numbers, as long as C<< x >>. Limits: none

C<< c >>. Type: array reference of numbers. Meaning: an output list, as long as C<< x >>. Limits: The function writes the coefficients here.

Result: The value of the model at C<< x >>, in the unit of the result. The function also fills C<< c >>.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: an input is not finite, C<< x >> is empty, a buffer has the wrong length, or the model gives a value that is not finite. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(sensitivity_coefficients);
    my $model = Math::RiceMath::Gum::Model->new( eval => sub { $_[0][0] * $_[0][1] } );
    my @c = (0, 0);
    my $y = sensitivity_coefficients( $model, [ 2, 3 ], [ 0, 0 ], \@c );
    printf "y = %.6g, c = %s\n", $y, join q{ }, map { sprintf q{%.6g}, $_ } @c;

Method: It runs the model once for each input with dual numbers, which gives exact derivatives and needs no step size.

=head2 mixed_derivatives

Tells you how the result changes when you change two inputs together. You need it when the first-order sensitivities are not enough.

Call: C<< my $result = mixed_derivatives($model, \@x, $i, $j, \@work); >> Import it with C<< use Math::RiceMath::Gum qw(mixed_derivatives); >>.

Inputs:
C<< model >>. Type: C<< Model >> object. Meaning: your model, written with the C<< Model >> trait. Limits: none

C<< x >>. Type: array reference of numbers. Meaning: the input values, in their own units. Limits: Each must be finite. The list must have at least one value.

C<< i >>. Type: integer. Meaning: the index of the first input, from 0 to the length of C<< x >> minus 1. Limits: none

C<< j >>. Type: integer. Meaning: the index of the second input, from 0 to the length of C<< x >> minus 1. Limits: none

C<< work >>. Type: array reference of numbers. Meaning: a work list of jets, as long as C<< x >>. Limits: none

Result: The value of the model and its derivatives up to order three along the two chosen inputs.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: an input is not finite, C<< x >> is empty, C<< i >> or C<< j >> is not less than the length of C<< x >>, the work list has the wrong length, or the model gives a value that is not finite. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(mixed_derivatives);
    my $model = Math::RiceMath::Gum::Model->new( eval => sub { $_[0][0] * $_[0][1] } );
    my $d = mixed_derivatives( $model, [ 2, 3 ], 0, 1, [ 0, 0 ] );
    printf "value = %.6g, d_i = %.6g, d_j = %.6g, d_ij = %.6g\n", @{$d}{qw(value d_i d_j d_ij)};

Method: It runs the model with jets, which carry the derivatives through each step of the calculation.

=head2 student_t_cdf

Tells you how likely it is that a Student t value is at or below a given number. Use it when you have little data.

Call: C<< my $result = student_t_cdf($t, $nu); >> Import it with C<< use Math::RiceMath::Gum qw(student_t_cdf); >>.

Inputs:
C<< t >>. Type: number. Meaning: the value, with no unit. Limits: It must not be NaN.

C<< nu >>. Type: number. Meaning: the degrees of freedom, with no unit. Limits: It must be finite and greater than 0. It can be a fraction.

Result: The cumulative probability, from 0 to 1.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< t >> is NaN, C<< nu >> is not finite, C<< nu >> is zero or negative, or the calculation does not converge. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(student_t_cdf);
    printf "%.6g\n", student_t_cdf( 2.0, 10 );

Method: It uses the regularized incomplete beta function.

=head2 student_t_quantile

Tells you which Student t value has a given share of the values below it. It is the opposite of C<< student_t_cdf >>.

Call: C<< my $result = student_t_quantile($p, $nu); >> Import it with C<< use Math::RiceMath::Gum qw(student_t_quantile); >>.

Inputs:
C<< p >>. Type: number. Meaning: the cumulative probability, with no unit. Limits: It must be finite and strictly between 0 and 1.

C<< nu >>. Type: number. Meaning: the degrees of freedom, with no unit. Limits: It must be finite and greater than 0.

Result: The t value, with no unit.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< p >> is outside 0 to 1, C<< nu >> is not finite or is not positive, or the calculation does not converge. Correct the input that C<< name >> gives, and call again.

C<< Math::RiceMath::Gum::Error::NoConvergence >> (field C<< reason >>): an iterative search did not end within its limit. Check that the inputs are in the usual range, then call again.

Example:

    use Math::RiceMath::Gum qw(student_t_quantile);
    printf "%.6g\n", student_t_quantile( 0.975, 10 );

Method: It searches for the value whose cumulative probability equals C<< p >>.

=head2 coverage_factor_trapezoidal

Gives the coverage factor for an input that follows a symmetric trapezoid distribution. Use it when the limits of the input are known but its shape is not a bell.

Call: C<< my $result = coverage_factor_trapezoidal($p, $beta); >> Import it with C<< use Math::RiceMath::Gum qw(coverage_factor_trapezoidal); >>.

Inputs:
C<< p >>. Type: number. Meaning: the coverage probability, with no unit. Limits: It must be greater than 0 and less than 1.

C<< beta >>. Type: number. Meaning: the ratio of the flat top to the full base, with no unit. Limits: It must be from 0 to 1.

Result: The coverage factor, with no unit.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< p >> or C<< beta >> is not finite or is outside its limits. Correct the input that C<< name >> gives, and call again.

C<< Math::RiceMath::Gum::Error::NoConvergence >> (field C<< reason >>): an iterative search did not end within its limit. Check that the inputs are in the usual range, then call again.

Example:

    use Math::RiceMath::Gum qw(coverage_factor_trapezoidal);
    printf "%.6g\n", coverage_factor_trapezoidal( 0.95, 0.5 );

Method: It finds the half-width that holds the probability C<< p >> and divides it by the standard deviation of the trapezoid.

=head2 coverage_probability_trapezoidal

Tells you how likely a value of a symmetric trapezoid distribution is to fall within a given number of standard deviations of the centre.

Call: C<< my $result = coverage_probability_trapezoidal($k, $beta); >> Import it with C<< use Math::RiceMath::Gum qw(coverage_probability_trapezoidal); >>.

Inputs:
C<< k >>. Type: number. Meaning: the coverage factor, with no unit. Limits: It must be finite and not negative.

C<< beta >>. Type: number. Meaning: the ratio of the flat top to the full base, with no unit. Limits: It must be from 0 to 1.

Result: The coverage probability, with no unit, from 0 to 1.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< k >> or C<< beta >> is not finite or is outside its limits. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(coverage_probability_trapezoidal);
    printf "%.6g\n", coverage_probability_trapezoidal( 2.0, 0.5 );

Method: It integrates the trapezoid density from -k to k standard deviations.

=head2 coverage_factor_arcsine

Gives the coverage factor for an input that follows an arcsine (U-shaped) distribution, for example a value that swings between two limits.

Call: C<< my $result = coverage_factor_arcsine($p); >> Import it with C<< use Math::RiceMath::Gum qw(coverage_factor_arcsine); >>.

Inputs:
C<< p >>. Type: number. Meaning: the coverage probability, with no unit. Limits: It must be greater than 0 and less than 1.

Result: The coverage factor, with no unit.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< p >> is not finite or is outside its limits. Correct the input that C<< name >> gives, and call again.

C<< Math::RiceMath::Gum::Error::NoConvergence >> (field C<< reason >>): an iterative search did not end within its limit. Check that the inputs are in the usual range, then call again.

Example:

    use Math::RiceMath::Gum qw(coverage_factor_arcsine);
    printf "%.6g\n", coverage_factor_arcsine( 0.95 );

Method: It computes the square root of 2 times the sine of pi times p over 2.

=head2 coverage_factor

Tells you by which number to multiply the combined uncertainty to get a range that holds the true value with the chance you want. Use 0.95 for the usual range of 95 in 100.

Call: C<< my $result = coverage_factor($p, $nu); >> Import it with C<< use Math::RiceMath::Gum qw(coverage_factor); >>.

Inputs:
C<< p >>. Type: number. Meaning: the coverage probability, with no unit. Limits: It must be finite and strictly between 0 and 1.

C<< nu >>. Type: number. Meaning: the degrees of freedom, with no unit. Limits: It must be greater than 0. Infinity selects the normal distribution.

Result: The coverage factor k, with no unit.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< p >> is outside 0 to 1 or is not finite, C<< nu >> is NaN or is not positive, or the calculation does not converge. Correct the input that C<< name >> gives, and call again.

C<< Math::RiceMath::Gum::Error::NoConvergence >> (field C<< reason >>): an iterative search did not end within its limit. Check that the inputs are in the usual range, then call again.

Example:

    use Math::RiceMath::Gum qw(coverage_factor);
    printf "%.6g\n", coverage_factor( 0.95, 10 );

Method: It takes the quantile of the Student t distribution, or of the normal distribution for infinite C<< nu >>, for a symmetric range.

=head2 expanded_uncertainty

Tells you the wide range around your result that holds the true value with the chance you want. It is the number that you report with a result.

Call: C<< my $result = expanded_uncertainty($u_c, $p, $nu); >> Import it with C<< use Math::RiceMath::Gum qw(expanded_uncertainty); >>.

Inputs:
C<< u_c >>. Type: number. Meaning: the combined standard uncertainty, in the unit of the result. Limits: It must be finite and not negative.

C<< p >>. Type: number. Meaning: the coverage probability, with no unit. Limits: It must be finite and strictly between 0 and 1.

C<< nu >>. Type: number. Meaning: the degrees of freedom, with no unit. Limits: It must be greater than 0. Infinity is allowed.

Result: The expanded uncertainty, in the unit of the result.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< u_c >> is negative or not finite, C<< p >> is outside 0 to 1, or C<< nu >> is NaN or not positive. Correct the input that C<< name >> gives, and call again.

C<< Math::RiceMath::Gum::Error::NoConvergence >> (field C<< reason >>): an iterative search did not end within its limit. Check that the inputs are in the usual range, then call again.

Example:

    use Math::RiceMath::Gum qw(expanded_uncertainty);
    printf "%.6g\n", expanded_uncertainty( 0.5, 0.95, 10 );

Method: It multiplies C<< u_c >> by the coverage factor.

=head2 coverage_probability

Tells you how likely it is that the true value is inside a range of a given width. It is the opposite of C<< coverage_factor >>.

Call: C<< my $result = coverage_probability($k, $nu); >> Import it with C<< use Math::RiceMath::Gum qw(coverage_probability); >>.

Inputs:
C<< k >>. Type: number. Meaning: the coverage factor, with no unit. Limits: It must not be negative. Infinity is allowed.

C<< nu >>. Type: number. Meaning: the degrees of freedom, with no unit. Limits: It must be greater than 0. Infinity is allowed.

Result: The coverage probability, from 0 to 1. A C<< k >> of infinity gives 1.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< k >> is negative or NaN, or C<< nu >> is NaN or not positive. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(coverage_probability);
    printf "%.6g\n", coverage_probability( 2.0, 10 );

Method: It takes the probability that a Student t value, or a normal value, lies between minus C<< k >> and C<< k >>.

=head2 coverage_region_probability

Tells you how likely the true values of several outputs are to be inside a round region around the estimate, when the outputs follow a normal distribution.

Call: C<< my $result = coverage_region_probability($k, $m); >> Import it with C<< use Math::RiceMath::Gum qw(coverage_region_probability); >>.

Inputs:
C<< k >>. Type: number. Meaning: the radius of the region, in standard deviations, with no unit. Limits: It must be finite and not negative.

C<< m >>. Type: integer. Meaning: the number of outputs, with no unit. Limits: It must be 1 or more.

Result: The probability, with no unit, from 0 to 1.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< k >> is not finite or is negative, or C<< m >> is 0. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(coverage_region_probability);
    printf "%.6g\n", coverage_region_probability( 2.0, 3 );

Method: It evaluates the chi-squared distribution function with C<< m >> degrees of freedom at k squared.

=head2 coverage_region_factor

Gives the radius of the round region that holds a chosen share of the likely values of several outputs.

Call: C<< my $result = coverage_region_factor($p, $m); >> Import it with C<< use Math::RiceMath::Gum qw(coverage_region_factor); >>.

Inputs:
C<< p >>. Type: number. Meaning: the coverage probability, with no unit. Limits: It must be greater than 0 and less than 1.

C<< m >>. Type: integer. Meaning: the number of outputs, with no unit. Limits: It must be 1 or more.

Result: The radius C<< k >>, in standard deviations, with no unit.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: C<< p >> is not finite or is outside its limits, C<< m >> is 0, or the search does not converge. Correct the input that C<< name >> gives, and call again.

C<< Math::RiceMath::Gum::Error::NoConvergence >> (field C<< reason >>): an iterative search did not end within its limit. Check that the inputs are in the usual range, then call again.

Example:

    use Math::RiceMath::Gum qw(coverage_region_factor);
    printf "%.6g\n", coverage_region_factor( 0.95, 3 );

Method: It solves the chi-squared distribution function with C<< m >> degrees of freedom for k squared.

=head2 type_a_evaluation

Finds the best value and its uncertainty from repeated measurements of the same thing.

Call: C<< my $result = type_a_evaluation(\@values); >> Import it with C<< use Math::RiceMath::Gum qw(type_a_evaluation); >>.

Inputs:
C<< values >>. Type: array reference of numbers. Meaning: the repeated observations, in their own unit. Limits: Each must be finite. You need at least 2.

Result: A record with the mean, the sample standard deviation, the standard uncertainty of the mean (the deviation divided by the square root of n) and the degrees of freedom (n - 1, with no unit).

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: you give fewer than 2 values, a value is not finite, or an intermediate result is not finite. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(type_a_evaluation);
    my $t = type_a_evaluation( [9, 10, 11] );
    printf "mean = %.6g, sd = %.6g, u = %.6g, nu = %.6g\n", @{$t}{qw(mean standard_deviation standard_uncertainty degrees_of_freedom)};

Method: It computes the mean and the sample standard deviation with n - 1 in the divisor.

=head2 type_a_covariance_of_means

Tells you how the means of two series of paired observations vary together.

Call: C<< my $result = type_a_covariance_of_means(\@x, \@y); >> Import it with C<< use Math::RiceMath::Gum qw(type_a_covariance_of_means); >>.

Inputs:
C<< x >>. Type: array reference of numbers. Meaning: the first series of observations, in their own unit. Limits: Each must be finite. You need at least 2.

C<< y >>. Type: array reference of numbers. Meaning: the second series, in its own unit. Limits: It must have as many values as C<< x >>.

Result: The covariance of the two means, in the product of the two units.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: you give fewer than 2 pairs, the lists have different lengths, or a value is not finite. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(type_a_covariance_of_means);
    printf "%.6g\n", type_a_covariance_of_means( [1, 2, 3, 4], [2, 4, 5, 9] );

Method: It sums the products of the deviations from each mean and divides by n times n - 1.

=head2 type_a_correlation

Tells you how strongly two series of paired observations are linked, as a number from -1 to 1.

Call: C<< my $result = type_a_correlation(\@x, \@y); >> Import it with C<< use Math::RiceMath::Gum qw(type_a_correlation); >>.

Inputs:
C<< x >>. Type: array reference of numbers. Meaning: the first series of observations, in their own unit. Limits: Each must be finite. You need at least 2.

C<< y >>. Type: array reference of numbers. Meaning: the second series, in its own unit. Limits: It must have as many values as C<< x >>.

Result: The correlation, with no unit, from -1 to 1.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: you give fewer than 2 pairs, the lists have different lengths, a value is not finite, or one series has no spread. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(type_a_correlation);
    printf "%.6g\n", type_a_correlation( [1, 2, 3, 4], [2, 4, 5, 9] );

Method: It divides the covariance of the means by the product of the two standard uncertainties of the means.

=head2 mc_summary

Turns a long list of Monte Carlo results into a mean, an uncertainty and a range. Use it when you ran the trials yourself.

Call: C<< my $result = mc_summary(\@values, $p); >> Import it with C<< use Math::RiceMath::Gum qw(mc_summary); >>.

Inputs:
C<< values >>. Type: array reference of numbers. Meaning: the model values of all trials, in the unit of the result. Limits: Each must be finite. The function sorts the list in place. You need enough values for the chosen C<< p >>.

C<< p >>. Type: number. Meaning: the coverage probability, with no unit. Limits: It must be finite and strictly between 0 and 1.

Result: The mean, the standard uncertainty, and the ends of the symmetric range and of the shortest range.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: a value is not finite, C<< p >> is outside 0 to 1, or the list is too short for C<< p >>. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(mc_summary);
    my @values = ( 9.8, 10.1, 10.0, 9.9, 10.2, 10.05, 9.95, 10.15, 9.85, 10.0, 9.9, 10.1, 10.05, 9.95, 10.2, 9.8, 10.0, 10.1, 9.9, 10.05 );
    my $s = mc_summary( \@values, 0.95 );
    printf "mean = %.6g, u = %.6g, low = %.6g, high = %.6g\n", @{$s}{qw(mean standard_uncertainty symmetric_low symmetric_high)};

Method: It sorts the values, finds the mean and standard deviation, and reads the range ends from the sorted list.

=head2 gum_validation

Checks the answer of the GUM method against the answer of a Monte Carlo run. It tells you if the two agree.

Call: C<< my $result = gum_validation($y, $u_expanded, $low, $high, $u_mc, $significant_digits); >> Import it with C<< use Math::RiceMath::Gum qw(gum_validation); >>.

Inputs:
C<< y >>. Type: number. Meaning: the estimate of the GUM method, in the unit of the result. Limits: It must be finite.

C<< u_expanded >>. Type: number. Meaning: the expanded uncertainty of the GUM method, in the unit of the result. Limits: It must be finite and not negative.

C<< low >>. Type: number. Meaning: the low end of the Monte Carlo interval, in the unit of the result. Limits: It must be finite.

C<< high >>. Type: number. Meaning: the high end of the Monte Carlo interval, in the unit of the result. Limits: It must be finite.

C<< u_mc >>. Type: number. Meaning: the standard uncertainty of the Monte Carlo run, in the unit of the result. Limits: It must be finite and greater than 0.

C<< significant_digits >>. Type: integer. Meaning: how many digits of the uncertainty you report, with no unit. Limits: It must be from 1 to 6.

Result: A record with C<< d_low >> and C<< d_high >> (the differences of the interval ends), C<< delta >> (the allowed difference) and C<< passed >> (true when both differences are not greater than C<< delta >>).

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: a value is not finite, an uncertainty is not positive, the digits are outside 1 to 6, or an intermediate result is not finite. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(gum_validation);
    my $v = gum_validation( 10, 0.5, 9.5, 10.5, 0.25, 2 );
    printf "d_low = %.6g, d_high = %.6g, delta = %.6g, passed = %d\n", @{$v}{qw(d_low d_high delta passed)};

Method: It compares the end-point differences with half of 10 to the power of the last reported digit, as the validation test of JCGM 101 does.

=head2 mc_multivariate_summary

Finds the mean and the covariance of several outputs from the trials of a Monte Carlo run.

Call: C<< mc_multivariate_summary(\@values, $m, \@estimate, \@covariance); >> Import it with C<< use Math::RiceMath::Gum qw(mc_multivariate_summary); >>.

Inputs:
C<< values >>. Type: array reference of numbers. Meaning: the trials, row by row: each row holds the C<< m >> outputs of one trial. Limits: Each must be finite.

C<< m >>. Type: integer. Meaning: the number of outputs, with no unit. Limits: It must be 1 or more.

C<< estimate >>. Type: array reference of numbers. Meaning: the buffer for the means. Limits: It must hold C<< m >> values.

C<< covariance >>. Type: array reference of numbers. Meaning: the buffer for the covariance matrix. Limits: It must hold C<< m*m >> values.

Result: No value. It writes the means into C<< estimate >> and the sample covariance matrix into C<< covariance >>, in the units of the outputs.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: a value is not finite, C<< m >> is 0, there are fewer than 2 trials, the length of C<< values >> is not a multiple of C<< m >>, or a buffer has the wrong length. Correct the input that C<< name >> gives, and call again.

Example:

    use Math::RiceMath::Gum qw(mc_multivariate_summary);
    my @estimate   = (0, 0);
    my @covariance = (0) x 4;
    mc_multivariate_summary( [ 1, 2, 2, 4, 3, 5 ], 2, \@estimate, \@covariance );
    printf "mean = %s, cov = %s\n", join( q{ }, map { sprintf q{%.6g}, $_ } @estimate ), join q{ }, map { sprintf q{%.6g}, $_ } @covariance;

Method: It adds the values with compensation and divides the sums of products by the number of trials minus 1.

=head2 mc_coverage_region_factor

Finds the radius of the region that holds a chosen share of the Monte Carlo trials of several outputs.

Call: C<< my $result = mc_coverage_region_factor(\@values, $m, \@estimate, \@covariance, $p, \@work); >> Import it with C<< use Math::RiceMath::Gum qw(mc_coverage_region_factor); >>.

Inputs:
C<< values >>. Type: array reference of numbers. Meaning: the trials, row by row: each row holds the C<< m >> outputs of one trial. Limits: Each must be finite.

C<< m >>. Type: integer. Meaning: the number of outputs, with no unit. Limits: It must be 1 or more.

C<< estimate >>. Type: array reference of numbers. Meaning: the means of the outputs. Limits: It must hold C<< m >> values.

C<< covariance >>. Type: array reference of numbers. Meaning: the covariance matrix of the outputs. Limits: It must hold C<< m*m >> values.

C<< p >>. Type: number. Meaning: the coverage probability, with no unit. Limits: It must be greater than 0 and less than 1.

C<< work >>. Type: array reference of numbers. Meaning: the buffer for the work. Limits: Its length must be C<< m*m >> plus the number of trials.

Result: The radius of the region, with no unit.

Errors thrown:
C<< Math::RiceMath::Gum::Error::InvalidInput >> (fields C<< name >>, C<< reason >>): cause: a value is not finite, C<< m >> is 0, C<< p >> is outside its limits, a buffer has the wrong length, or the covariance matrix is not positive definite. Correct the input that C<< name >> gives, and call again.

C<< Math::RiceMath::Gum::Error::NoConvergence >> (field C<< reason >>): an iterative search did not end within its limit. Check that the inputs are in the usual range, then call again.

Example:

    use Math::RiceMath::Gum qw(mc_coverage_region_factor mc_multivariate_summary);
    my @estimate   = (0, 0);
    my @covariance = (0) x 4;
    my @values     = ( 1, 2, 2, 4, 3, 5 );
    mc_multivariate_summary( \@values, 2, \@estimate, \@covariance );
    printf "%.6g\n", mc_coverage_region_factor( \@values, 2, \@estimate, \@covariance, 0.5, [ (0) x 7 ] );

Method: It sorts the squared Mahalanobis distances of the trials and takes the one at rank floor(p times M + 1/2).

=head1 ERRORS

Calls throw objects of a class under C<Math::RiceMath::Gum::Error>. Catch
them with C<eval>. Copy C<$@> at once, and test C<ref> before you call
C<isa>.

=over 4

=item C<Math::RiceMath::Gum::Error::InvalidInput>

Fields: C<name>, C<reason>. Thrown when an input is outside its domain, is not
finite where that is not allowed, or a buffer has the wrong length. C<name>
names the input.

=item C<Math::RiceMath::Gum::Error::NoValue>

Field: C<reason>. Thrown when the inputs are valid, but the result does not
exist or the variance is negative.

=item C<Math::RiceMath::Gum::Error::NoConvergence>

Field: C<reason>. Thrown when an iterative calculation or sampler reaches its
limit.

=back

All three classes have the methods C<kind> and C<message>. They give their
message when you print them. See L<Math::RiceMath::Gum::Error>.

=head1 NUMBER TYPES AND ACCURACY

A number is a Perl number (a 64-bit float). Counts and indexes are Perl
integers. A random word is an unsigned 64-bit integer. Give a large word as an
integer string, so that it does not go through a float.

A list is an array reference. A matrix is a flat array reference, row by row.
A record is a blessed hash reference.

The default precision is 64 bits. To use the rounded 32-bit path for one
block, write:

    local $Math::RiceMath::Gum::Combine::PRECISION = 32;

The port follows the mathematics and the order of operations of the Rust code
of this library. The tests compare it with reference results from a separate
program that used high-precision arithmetic, in both precision modes. Perl
uses its own number operations and the POSIX functions. So do not expect the
same last bits for the transcendental functions on every platform. Every
result is inside the tolerance of its reference row.

=head1 SEE ALSO

L<Math::RiceMath::Gum::Combine>, L<Math::RiceMath::Gum::Welch>,
L<Math::RiceMath::Gum::Budget>, L<Math::RiceMath::Gum::Coverage>,
L<Math::RiceMath::Gum::Normal>, L<Math::RiceMath::Gum::StudentT>,
L<Math::RiceMath::Gum::Summary>, L<Math::RiceMath::Gum::Error>,
L<Math::RiceMath>.

L<https://github.com/ricemath/ricemath-gum/blob/HEAD/docs/perl.md>

L<https://ricemath.com/>

=head1 SUPPORT

Report bugs and ask questions at
L<https://github.com/ricemath/ricemath-gum/issues>.

The documentation is at L<https://metacpan.org/pod/Math::RiceMath::Gum>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) Kevin J. Rice. See L<https://justanyone.com>.

This library is free software. You can use it under the terms of
C<MIT OR Apache-2.0>.

=cut
