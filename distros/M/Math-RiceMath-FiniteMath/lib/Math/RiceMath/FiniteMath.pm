package Math::RiceMath::FiniteMath;

use strict;
use warnings;

our $VERSION = 'v0.1.2';

use Math::RiceMath::FiniteMath::Error        ();
use Math::RiceMath::FiniteMath::Input        ();
use Math::RiceMath::FiniteMath::Amortization ();
use Math::RiceMath::FiniteMath::Annuity      ();
use Math::RiceMath::FiniteMath::CashFlows    ();
use Math::RiceMath::FiniteMath::Depreciation ();
use Math::RiceMath::FiniteMath::Interest     ();
use Math::RiceMath::FiniteMath::Linsys       ();

use Math::RiceMath::FiniteMath::Matrix       ();
use Math::RiceMath::FiniteMath::Markov       ();
use Math::RiceMath::FiniteMath::Absorbing    ();
use Math::RiceMath::FiniteMath::Tvm          ();
use Math::RiceMath::FiniteMath::PeriodsRate  ();
use Math::RiceMath::FiniteMath::PaymentParts ();

use Exporter 'import';
our @EXPORT_OK = qw(
    check_finite check_rate check_non_negative check_positive check_count
    check_dim check_len check_values value is_finite
);

{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- re-export
    for my $name (@EXPORT_OK) {
        *{$name} = \&{"Math::RiceMath::FiniteMath::Input::$name"};
    }
}

Math::RiceMath::FiniteMath::Amortization->import(
    @Math::RiceMath::FiniteMath::Amortization::EXPORT_OK);
push @EXPORT_OK, @Math::RiceMath::FiniteMath::Amortization::EXPORT_OK;
Math::RiceMath::FiniteMath::Annuity->import(@Math::RiceMath::FiniteMath::Annuity::EXPORT_OK);
push @EXPORT_OK, @Math::RiceMath::FiniteMath::Annuity::EXPORT_OK;
Math::RiceMath::FiniteMath::CashFlows->import(@Math::RiceMath::FiniteMath::CashFlows::EXPORT_OK);
push @EXPORT_OK, @Math::RiceMath::FiniteMath::CashFlows::EXPORT_OK;
for my $module (
    qw(Depreciation Interest Linsys Matrix Markov Absorbing
    Tvm PeriodsRate PaymentParts)
    )
{
    my $pkg = "Math::RiceMath::FiniteMath::$module";
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- re-export
    for my $name ( @{"${pkg}::EXPORT_OK"} ) {
        *{$name} = \&{"${pkg}::$name"};
        push @EXPORT_OK, $name;
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::FiniteMath - calculations for loans, savings, matrices and Markov chains

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteMath qw(pmt effective_rate straight_line);
    my $end = Math::RiceMath::FiniteMath::When->end;
    printf "payment: %.2f\n", pmt( 0.05 / 12, 360, 200_000, 0, $end );
    printf "effective_rate: %.6f\n", effective_rate( 0.12, 12 );
    printf "straight_line: %.2f\n", straight_line( 10_000, 1_000, 9 );

This prints a payment of -1073.64, an effective rate of 0.126825, and depreciation of 1000.00.

=head1 DESCRIPTION

This library calculates loan payments, savings, interest, annuities, cash flows and depreciation. It also calculates matrix results and probabilities for finite Markov chains. It is pure Perl. It has no runtime dependency outside the Perl core.

=head1 INSTALLATION

Use Perl 5.20 or later. Install from CPAN:

    cpanm Math::RiceMath::FiniteMath

=head1 EXPORTS

Nothing is exported by default. Name the functions that you need:

    use Math::RiceMath::FiniteMath qw(pmt npv);

C<@Math::RiceMath::FiniteMath::EXPORT_OK> lists all available exports.

=head1 FUNCTIONS

All numeric inputs must be finite unless a helper says otherwise. Rates are decimal fractions per period: 0.05 means 5 percent. Cash received is positive. Cash paid is negative in the time value and cash-flow functions. Annuity, interest and amortization functions use the textbook sign convention: positive amounts give positive amounts. Use consistent currency and time units.

C<$when> is a C<Math::RiceMath::FiniteMath::When> object. Set C<my $end = Math::RiceMath::FiniteMath::When-E<gt>end> for end payments. Use C<Math::RiceMath::FiniteMath::When-E<gt>begin> for beginning payments. The examples use C<$end> where timing is required. Import each function before you use its example.

Matrices are flat array references in row order. Allocate output and work arrays to the exact lengths stated below. Their initial entries are ignored. Functions that write an output array return no value. Error names below are under C<Math::RiceMath::FiniteMath::Error::>. C<InvalidInput> reports inputs outside the stated limits. C<LengthMismatch> reports an incorrect array length. C<NoValue> reports a non-finite calculation result or a stated undefined value. See L</ERRORS> for fields and how to catch these objects.

=head2 fv

Returns the future value in money units. Call: C<fv( $rate, $nper, $pmt, $pv, $when )>. C<rate E<gt> -1>; C<nper E<gt>= 0>. C<pmt> and C<pv> are money amounts. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", fv( 0.05 / 12, 120, -100, -100, $end ) >>.

=head2 pv

Returns the present value in money units. Call: C<pv( $rate, $nper, $pmt, $fv, $when )>. C<rate E<gt> -1>; C<nper E<gt>= 0>. C<pmt> and C<fv> are money amounts. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", pv( 0.05 / 12, 120, -100, 0, $end ) >>.

=head2 pmt

Returns the payment per period in money units. Call: C<pmt( $rate, $nper, $pv, $fv, $when )>. C<rate E<gt> -1>; C<nper E<gt> 0>. C<pv> and C<fv> are money amounts. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", pmt( 0.05 / 12, 360, 200_000, 0, $end ) >>.

=head2 nper

Returns the number of periods. The result can have a fraction. Call: C<nper( $rate, $pmt, $pv, $fv, $when )>. C<rate E<gt> -1>. C<pmt>, C<pv> and C<fv> are money amounts. A zero payment at zero rate or a formula without a real logarithm gives C<NoValue>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", nper( 0.05 / 12, -100, 5000, 0, $end ) >>.

=head2 rate

Returns the decimal rate per period. It selects the root of smallest magnitude found on its search grid. Call: C<rate( $nper, $pmt, $pv, $fv, $when )>. C<nper E<gt> 0>. C<pmt>, C<pv> and C<fv> are money amounts. No root on the grid gives C<NoSolution>. Errors: C<InvalidInput>, C<NoSolution>, C<NoValue>. Example: C<< printf "%.6f\n", rate( 120, -100, 9500, 0, $end ) >>.

=head2 ipmt

Returns the interest part of payment C<per> in money units. Call: C<ipmt( $rate, $per, $nper, $pv, $fv, $when )>. C<rate E<gt> -1>; C<nper E<gt> 0>. C<per> is a whole number in C<1..4294967295>, at most C<nper>. C<pv> and C<fv> are money amounts. The first beginning payment has zero interest. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", ipmt( 0.05 / 12, 1, 360, 200_000, 0, $end ) >>.

=head2 ppmt

Returns the principal part of payment C<per> in money units. Call: C<ppmt( $rate, $per, $nper, $pv, $fv, $when )>. C<rate E<gt> -1>; C<nper E<gt> 0>. C<per> is a whole number in C<1..4294967295>, at most C<nper>. C<pv> and C<fv> are money amounts. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", ppmt( 0.05 / 12, 1, 360, 200_000, 0, $end ) >>.

=head2 npv

Returns the net present value in money units. Call: C<npv( $rate, $values )>. C<rate E<gt> -1>. C<values> is an array reference with at least one finite amount. Its first entry is at time zero. Later entries are one period apart. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", npv( 0.1, [ -1000, 300, 400, 500 ] ) >>.

=head2 irr

Returns the internal rate of return per period as a decimal. Call: C<irr( $values )>. C<values> is an array reference with at least two finite amounts, one per period from time zero. Both signs are required. The root of smallest magnitude found on the grid is returned. Missing signs or no root gives C<NoSolution>. Errors: C<InvalidInput>, C<NoSolution>, C<NoValue>. Example: C<< printf "%.6f\n", irr( [ -1000, 300, 400, 500 ] ) >>.

=head2 mirr

Returns the modified internal rate of return per period as a decimal. Call: C<mirr( $values, $finance_rate, $reinvest_rate )>. C<values> is an array reference with at least two finite amounts, one per period from time zero. Both signs are required. C<finance_rate> and C<reinvest_rate> must exceed -1. Missing signs give C<NoSolution>. Errors: C<InvalidInput>, C<NoSolution>, C<NoValue>. Example: C<< printf "%.6f\n", mirr( [ -1000, 300, 400, 500 ], 0.1, 0.12 ) >>.

=head2 simple_interest

Returns interest earned in money units. Call: C<simple_interest( $principal, $rate, $time )>. C<principal> and C<rate> are finite; C<time E<gt>= 0>. The rate and time use the same time unit. The rate can be below -1. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", simple_interest( 1000, 0.05, 3 ) >>.

=head2 compound_amount

Returns principal plus compound interest in money units. Call: C<compound_amount( $principal, $annual_rate, $m, $years )>. C<principal> and C<annual_rate> are finite; C<years E<gt>= 0>. C<m> is a whole number in C<1..4294967295>. C<annual_rate / m E<gt> -1>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", compound_amount( 1000, 0.05, 12, 3 ) >>.

=head2 continuous_amount

Returns principal plus continuous interest in money units. Call: C<continuous_amount( $principal, $annual_rate, $years )>. C<principal> and C<annual_rate> are finite; C<years E<gt>= 0>. The annual rate can be below -1. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", continuous_amount( 1000, 0.05, 3 ) >>.

=head2 effective_rate

Returns the effective annual rate as a decimal. Call: C<effective_rate( $nominal, $m )>. C<nominal> is the finite quoted annual rate. C<m> is a whole number in C<1..4294967295>. C<nominal / m E<gt> -1>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.6f\n", effective_rate( 0.12, 12 ) >>.

=head2 nominal_rate

Returns the quoted annual rate as a decimal. Call: C<nominal_rate( $effective, $m )>. C<effective E<gt> -1> is the effective annual rate. C<m> is a whole number in C<1..4294967295>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.6f\n", nominal_rate( 0.126825, 12 ) >>.

=head2 time_to_multiple

Returns time to reach a growth factor as a number in the rate's time unit. Call: C<time_to_multiple( $rate, $multiple )>. C<rate E<gt> -1>; C<multiple E<gt> 0>. A multiple of 2 means doubling. A zero rate gives C<NoValue>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.4f\n", time_to_multiple( 0.07, 2 ) >>.

=head2 annuity_pv

Returns the present value of equal payments in money units. Call: C<annuity_pv( $rate, $nper, $payment, $when )>. C<rate E<gt> -1>; C<nper E<gt>= 0>. C<payment> is the amount per period. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", annuity_pv( 0.01, 12, 100, $end ) >>.

=head2 annuity_fv

Returns the accumulated value of equal payments in money units. Call: C<annuity_fv( $rate, $nper, $payment, $when )>. C<rate E<gt> -1>; C<nper E<gt>= 0>. C<payment> is the amount per period. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", annuity_fv( 0.01, 12, 100, $end ) >>.

=head2 growing_annuity_pv

Returns the present value of growing payments in money units. Call: C<growing_annuity_pv( $rate, $growth, $nper, $payment )>. C<rate> and C<growth> must exceed -1; C<nper E<gt>= 0>. C<payment> is the first payment, at period 1. Equal rates are supported. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", growing_annuity_pv( 0.08, 0.03, 10, 100 ) >>.

=head2 perpetuity

Returns the present value of payments that continue forever in money units. Call: C<perpetuity( $rate, $payment, $when )>. C<rate E<gt> -1>. C<payment> is the amount per period. A rate of zero or below gives C<NoValue>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", perpetuity( 0.05, 100, $end ) >>.

=head2 growing_perpetuity

Returns the present value of growing perpetual payments in money units. Call: C<growing_perpetuity( $rate, $growth, $payment )>. C<rate> and C<growth> must exceed -1. C<payment> is the first payment, at period 1. C<rate E<lt>= growth> gives C<NoValue>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", growing_perpetuity( 0.08, 0.03, 100 ) >>.

=head2 sinking_fund_payment

Returns the deposit per period to reach a target in money units. Call: C<sinking_fund_payment( $rate, $nper, $future_value, $when )>. C<rate E<gt> -1>; C<nper E<gt> 0>. C<future_value> is the target amount. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", sinking_fund_payment( 0.01, 12, 10_000, $end ) >>.

=head2 schedule

Returns a C<Math::RiceMath::FiniteMath::Schedule> iterator of loan payments. Call: C<schedule( $rate, $nper, $principal )>. C<rate E<gt> -1>; C<nper> is a whole number in C<1..4294967295>; C<principal> is a finite money amount. C<next> gives a C<Period> object or undef at the end. Fields are C<number>, C<payment>, C<interest>, C<principal> and C<balance>. The last balance is exactly zero. C<size_hint> returns the lower and upper remaining counts as an array reference. Errors: C<InvalidInput>, C<NoValue>. Example: C<< my $schedule = schedule( 0.01, 3, 1000 ); while ( my $p = $schedule->next ) { printf "%d %.2f %.2f %.2f %.2f\n", @{$p}{qw(number payment interest principal balance)}; } >>.

=head2 balance_after

Returns the remaining loan balance in money units. Call: C<balance_after( $rate, $nper, $principal, $k )>. C<rate E<gt> -1>; C<nper> is a whole number in C<1..4294967295>; C<principal> is a finite money amount. C<k> is a whole number from 0 to C<nper>. The final balance is exactly zero. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", balance_after( 0.01, 12, 1000, 6 ) >>.

=head2 total_interest

Returns total loan interest in money units. Call: C<total_interest( $rate, $nper, $principal )>. C<rate E<gt> -1>; C<nper> is a whole number in C<1..4294967295>; C<principal> is a finite money amount. The result is C<nper * payment - principal>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", total_interest( 0.01, 12, 1000 ) >>.

=head2 total_paid

Returns the sum of loan payments in money units. Call: C<total_paid( $rate, $nper, $principal )>. C<rate E<gt> -1>; C<nper> is a whole number in C<1..4294967295>; C<principal> is a finite money amount. The result is C<nper * payment>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", total_paid( 0.01, 12, 1000 ) >>.

=head2 straight_line

Returns equal depreciation per period in money units. Call: C<straight_line( $cost, $salvage, $life )>. C<cost E<gt> 0>; C<0 E<lt>= salvage E<lt>= cost>. C<life> is a whole number in C<1..4294967295>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", straight_line( 10_000, 1000, 9 ) >>.

=head2 declining_balance

Returns depreciation for one period in money units. The rate is not rounded. Call: C<declining_balance( $cost, $salvage, $life, $period )>. C<cost E<gt> 0>; C<0 E<lt>= salvage E<lt>= cost>. C<life> is a whole number in C<1..4294967295>. C<period> is a whole number from 1 to C<life>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", declining_balance( 10_000, 1000, 5, 1 ) >>.

=head2 double_declining_balance

Returns depreciation at twice the straight-line rate in money units. It stops at salvage and does not switch to straight line. Call: C<double_declining_balance( $cost, $salvage, $life, $period )>. C<cost E<gt> 0>; C<0 E<lt>= salvage E<lt>= cost>. C<life> is a whole number in C<1..4294967295>. C<period> is a whole number from 1 to C<life>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", double_declining_balance( 10_000, 1000, 5, 1 ) >>.

=head2 sum_of_years_digits

Returns depreciation for one period by the sum-of-years method in money units. Call: C<sum_of_years_digits( $cost, $salvage, $life, $period )>. C<cost E<gt> 0>; C<0 E<lt>= salvage E<lt>= cost>. C<life> is a whole number in C<1..4294967295>. C<period> is a whole number from 1 to C<life>. Errors: C<InvalidInput>, C<NoValue>. Example: C<< printf "%.2f\n", sum_of_years_digits( 10_000, 1000, 5, 1 ) >>.

=head2 add

Adds two matrices. It writes their sum to C<out> and returns no value. Call: C<add( $rows, $cols, $a, $b, $out )>. Positive whole dimensions C<rows> and C<cols>; C<a>, C<b> and C<out> have length C<rows * cols>. Input entries must be finite. Dimension products must fit an unsigned 64-bit integer. Errors: C<InvalidInput>, C<LengthMismatch>, C<NoValue>. Example: C<< my @out = (0) x 4; add( 2, 2, [ 1, 2, 3, 4 ], [ 5, 6, 7, 8 ], \@out ); >>.

=head2 multiply

Multiplies two matrices. It writes their product to C<out> and returns no value. Call: C<multiply( $m, $k, $p, $a, $b, $out )>. Positive whole dimensions C<m>, C<k> and C<p>. Lengths of C<a>, C<b> and C<out> are C<m*k>, C<k*p> and C<m*p>. Input entries must be finite. Dimension products must fit an unsigned 64-bit integer. Errors: C<InvalidInput>, C<LengthMismatch>, C<NoValue>. Example: C<< my @out = (0) x 4; multiply( 2, 2, 2, [ 1, 2, 3, 4 ], [ 5, 6, 7, 8 ], \@out ); >>.

=head2 power

Writes a square matrix raised to power C<e> to C<out>. It returns no value. Power zero is the identity. Call: C<power( $n, $a, $e, $out, $work )>. Positive whole C<n>; whole C<e> in C<0..4294967295>. C<a> and C<out> have length C<n*n>; C<work> has length C<2*n*n>. Input entries must be finite. Dimension products must fit an unsigned 64-bit integer. Errors: C<InvalidInput>, C<LengthMismatch>, C<NoValue>. Example: C<< my @out  = (0) x 4; power( 2, [ 1, 1, 1, 0 ], 10, \@out, [ (0) x 8 ] ); >>.

=head2 determinant

Returns the determinant as a number. A zero pivot returns zero rather than C<Singular>. Call: C<determinant( $n, $a, $work )>. Whole C<n> in C<1..4294967295>. C<a> and C<work> have length C<n*n>. Input entries must be finite. Errors: C<InvalidInput>, C<LengthMismatch>, C<NoValue>. Example: C<< printf "%.2f\n", determinant( 2, [ 4, 3, 6, 3 ], [ (0) x 4 ] ) >>.

=head2 solve

Solves C<a x = b>. It writes the solution to C<x> and returns no value. Call: C<solve( $n, $a, $b, $x, $work )>. Whole C<n> in C<1..4294967295>. C<a> and C<work> have length C<n*n>; C<b> and C<x> have length C<n>. Input entries must be finite. A small pivot gives C<Singular>. Errors: C<InvalidInput>, C<LengthMismatch>, C<Singular>, C<NoValue>. Example: C<< my @x    = (0) x 2; solve( 2, [ 2, 1, 1, 3 ], [ 3, 5 ], \@x, [ (0) x 4 ] ); >>.

=head2 inverse

Writes the inverse matrix to C<out> and returns no value. Call: C<inverse( $n, $a, $out, $work )>. Whole C<n> in C<1..4294967295>. C<a>, C<out> and C<work> have length C<n*n>. Input entries must be finite. A small pivot gives C<Singular>. Errors: C<InvalidInput>, C<LengthMismatch>, C<Singular>, C<NoValue>. Example: C<< my @out  = (0) x 4; inverse( 2, [ 4, 7, 2, 6 ], \@out, [ (0) x 4 ] ); >>.

=head2 is_row_stochastic

Returns 1 if entries are nonnegative and each row sums to 1 within C<tol>. Otherwise it returns 0. Call: C<is_row_stochastic( $n, $p, $tol )>. Positive whole C<n>; C<p> has C<n*n> finite entries; finite C<tol E<gt>= 0>. A dimension product must fit an unsigned 64-bit integer. Errors: C<InvalidInput>, C<LengthMismatch>. Example: C<< print is_row_stochastic( 2, [ 0.9, 0.1, 0.5, 0.5 ], 1e-9 ), "\n" >>.

=head2 distribution_after

Writes C<start * p^steps> to C<out> and returns no value. It does not check that C<p> is stochastic. Call: C<distribution_after( $n, $p, $start, $steps, $out, $work )>. Positive whole C<n>; whole C<steps> in C<0..4294967295>. C<p> has C<n*n> finite entries. C<start>, C<out> and C<work> have length C<n>; C<start> is finite. A dimension product must fit an unsigned 64-bit integer. Errors: C<InvalidInput>, C<LengthMismatch>, C<NoValue>. Example: C<< my @out  = (0) x 2; distribution_after( 2, [ 0.9, 0.1, 0.5, 0.5 ], [ 1, 0 ], 3, \@out, [ (0) x 2 ] ); >>.

=head2 stationary_distribution

Writes normalized stationary probabilities to C<out> and returns no value. Regularity is not checked. Call: C<stationary_distribution( $n, $p, $out, $work )>. Whole C<n> in C<1..4294967295>. C<p> has C<n*n> finite entries; C<out> has length C<n>; C<work> has length C<2*n*n+n>. Dimension products must fit an unsigned 64-bit integer. A small pivot gives C<Singular>. Errors: C<InvalidInput>, C<LengthMismatch>, C<Singular>, C<NoValue>. Example: C<< my @out  = (0) x 2; stationary_distribution( 2, [ 0.9, 0.1, 0.5, 0.5 ], \@out, [ (0) x 10 ] ); >>.

=head2 fundamental_matrix

Writes C<(I - q)^-1> to C<out> and returns no value. Entries are expected visits before absorption. Call: C<fundamental_matrix( $t, $q, $out, $work )>. Whole C<t> in C<1..4294967295>. C<q> and C<out> have length C<t*t>; C<work> has length C<2*t*t>. C<q> must be finite and represent transient states in canonical form. A small pivot in C<I - q> gives C<Singular>. Errors: C<InvalidInput>, C<LengthMismatch>, C<Singular>, C<NoValue>. Example: C<< my @out  = (0) x 4; fundamental_matrix( 2, [ 0.5, 0.25, 0.25, 0.5 ], \@out, [ (0) x 8 ] ); >>.

=head2 expected_steps

Writes expected steps to absorption for each transient state to C<out>. It returns no value. Call: C<expected_steps( $t, $q, $out, $work )>. Whole C<t> in C<1..4294967295>. C<q> has C<t*t> finite entries in canonical form. C<out> has length C<t>; C<work> has length C<2*t*t+t>. A small pivot in C<I - q> gives C<Singular>. Errors: C<InvalidInput>, C<LengthMismatch>, C<Singular>, C<NoValue>. Example: C<< my @out  = (0) x 2; expected_steps( 2, [ 0.5, 0.25, 0.25, 0.5 ], \@out, [ (0) x 10 ] ); >>.

=head2 absorption_probabilities

Writes the probabilities of each absorbing state to C<out>. It returns no value. Call: C<absorption_probabilities( $t, $a, $q, $r, $out, $work )>. Whole C<t> in C<1..4294967295>; positive whole C<a>. C<q>, C<r> and C<out> have lengths C<t*t>, C<t*a> and C<t*a>. Inputs must be finite and in canonical form. C<work> has length C<3*t*t>. Dimension products must fit an unsigned 64-bit integer. A small pivot in C<I - q> gives C<Singular>. Errors: C<InvalidInput>, C<LengthMismatch>, C<Singular>, C<NoValue>. Example: C<< my @out  = (0) x 2; absorption_probabilities( 2, 1, [ 0.5, 0.25, 0.25, 0.5 ], [ 0.25, 0.25 ], \@out, [ (0) x 12 ] ); >>.

=head2 check_finite

C<check_finite($name, $v)> returns 1 if C<v> is finite. Otherwise it throws C<InvalidInput> with the supplied name. Example: C<< check_finite( 'amount', 100 ) >>.

=head2 check_rate

C<check_rate($name, $v)> returns 1 if C<v> is finite and greater than -1. Otherwise it throws C<InvalidInput>. Example: C<< check_rate( 'rate', 0.05 ) >>.

=head2 check_non_negative

C<check_non_negative($name, $v)> returns 1 if C<v> is finite and at least zero. Otherwise it throws C<InvalidInput>. Example: C<< check_non_negative( 'time', 0 ) >>.

=head2 check_positive

C<check_positive($name, $v)> returns 1 if C<v> is finite and greater than zero. Otherwise it throws C<InvalidInput>. Example: C<< check_positive( 'cost', 100 ) >>.

=head2 check_count

C<check_count($name, $v, $lo, $hi)> returns 1 if C<lo E<lt>= v E<lt>= hi>. Otherwise it throws C<InvalidInput>. Supply whole-number counts and bounds. This helper checks the range, not integrality. Example: C<< check_count( 'k', 2, 0, 12 ) >>.

=head2 check_dim

C<check_dim($name, $v)> returns 1 if C<v E<gt>= 1>. Otherwise it throws C<InvalidInput>. Supply a whole-number dimension. This helper checks the lower bound, not integrality. Example: C<< check_dim( 'n', 2 ) >>.

=head2 check_len

C<check_len($name, $array, $expected)> returns 1 if the array reference has exactly C<expected> entries. Otherwise it throws C<LengthMismatch>. Supply a nonnegative whole-number length. Example: C<< check_len( 'a', [ 1, 2 ], 2 ) >>.

=head2 check_values

C<check_values($name, $array, $least)> returns 1 if the array reference has at least C<least> entries and each is finite. Otherwise it throws C<InvalidInput>. Supply a nonnegative whole-number minimum length. Example: C<< check_values( 'values', [ -100, 110 ], 2 ) >>.

=head2 value

C<value($v)> returns the supplied finite number unchanged. It throws C<NoValue> for an undefined or non-finite value. Example: C<< print value(100), "\n" >>.

=head2 is_finite

C<is_finite($v)> returns a truth value for a defined, finite number. It returns false for undef, NaN or infinity. It throws no library error. Supply a numeric scalar or undef. Example: C<< print is_finite(100) ? "finite\n" : "not finite\n" >>.

=head1 ERRORS

A failed calculation dies with an object derived from C<Math::RiceMath::FiniteMath::Error>. The five subclasses are:

C<Math::RiceMath::FiniteMath::Error::InvalidInput>: An input is non-finite or outside its domain. Fields: C<name>, C<reason>.

C<Math::RiceMath::FiniteMath::Error::LengthMismatch>: An array has the wrong length. Fields: C<name>, C<expected>, C<found>.

C<Math::RiceMath::FiniteMath::Error::Singular>: A linear solve or inverse finds a pivot at or below C<n * 2**-52 * max(abs(a))>. It has no fields.

C<Math::RiceMath::FiniteMath::Error::NoValue>: The formula has no finite value, or a stated mathematical value does not exist. Field: C<reason>.

C<Math::RiceMath::FiniteMath::Error::NoSolution>: A rate search finds no root, or cash flows lack both signs. Field: C<reason>.

All classes inherit C<new(%fields)>, C<throw(%fields)>, C<kind> and C<message>. C<new> makes an object. C<throw> dies with the object. C<kind> returns the variant name. C<message> returns the error text. String conversion gives the same text. Fields are hash entries, not accessors.

Catch an error with C<eval { ... }>. Read the object from C<$@>. Test its class with C<isa>. Read fields such as C<$err-E<gt>{name}> from the object.

=head1 NUMBER TYPES AND ACCURACY

The API uses Perl numbers and double-precision calculations. There is no single-precision API or decimal money type. Counts must have no fraction. Supply exact whole-number counts within the stated ranges. The API does not provide an arbitrary-precision integer result or a separate string-number format. Numeric strings follow Perl's numeric conversion rules. Use numeric scalars for the documented input domains. Round money to currency units in your own code.

Matrices use index C<i * cols + j> for entry C<(i, j)>. The caller supplies output and work arrays of the exact stated lengths. The implementation can also allocate internal arrays.

The validation report covers 42 functions. It has 3118 float64 rows (348 error cases) and 3094 float32 rows (395 error cases). The reference uses mpmath at 80 digits. The largest measured errors are 7.2 for float64 and 11.66 for float32, both in C<distribution_after>. The unit is C<eps * scale>, with machine epsilon and the case's condition scale. These are maxima over the test cases, not bounds for every input. Perl uses its own C<log> and C<exp>. The last bit can differ from Rust.

=head1 SEE ALSO

L<Math::RiceMath>, L<Math::RiceMath::FiniteMath::Input>, L<Math::RiceMath::FiniteMath::Error>, L<Math::RiceMath::FiniteMath::Tvm>, L<Math::RiceMath::FiniteMath::PeriodsRate>, L<Math::RiceMath::FiniteMath::PaymentParts>, L<Math::RiceMath::FiniteMath::CashFlows>, L<Math::RiceMath::FiniteMath::Interest>, L<Math::RiceMath::FiniteMath::Annuity>, L<Math::RiceMath::FiniteMath::Amortization>, L<Math::RiceMath::FiniteMath::Depreciation>, L<Math::RiceMath::FiniteMath::Matrix>, L<Math::RiceMath::FiniteMath::Linsys>, L<Math::RiceMath::FiniteMath::Markov>, L<Math::RiceMath::FiniteMath::Absorbing>.

L<Perl guide|https://github.com/ricemath/ricemath-finite-math/blob/HEAD/docs/perl.md>. L<RiceMath|https://ricemath.com/>.

=head1 SUPPORT

Report faults or ask questions at L<GitHub issues|https://github.com/ricemath/ricemath-finite-math/issues>. Read the module on L<MetaCPAN|https://metacpan.org/pod/Math::RiceMath::FiniteMath>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0. See the LICENSE file in this distribution for both license texts. L<https://justanyone.com> is the author's home page.

=cut
