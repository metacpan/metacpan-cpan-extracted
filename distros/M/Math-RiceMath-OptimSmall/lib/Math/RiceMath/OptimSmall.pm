package Math::RiceMath::OptimSmall;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Symbol   qw(qualify_to_ref);
use Math::RiceMath::OptimSmall::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my @table = map { [ split /[|]/xms, $_ ] } split /\n/xms, <<'TABLE';
golden|f a b options|1 ctx a b options res|Scalar
bracket_min|f a b options|1 ctx a b options res|Bracket
brent_min|f a b options|1 ctx a b options res|Scalar
gradient_richardson|f x g|2 ctx +x #x +g #g evals|count
derivative_richardson|f x|1 ctx x val evals|derivative
gradient_fd|f x g|2 ctx +x #x +g #g evals|count
jacobian_fd|f x r0 jac work|3 ctx +x #x +r0 #r0 +jac #jac +work #work evals|count
hessian_fd|f x hess|2 ctx +x #x +hess #hess evals|count
cholesky_factor|a n|+a #a n|none
cholesky_solve|l n b|+l #l n +b #b|none
cholesky_logdet|l n|+l #l n val|value
cholesky_inverse|l n out|+l #l n +out #out|none
cholesky_rank1_update|l n v|+l #l n +v #v|none
covariance|jac m n cost cov work|+jac #jac m n cost +cov #cov +work #work|none
covariance_unscaled|jac m n cov work|+jac #jac m n +cov #cov +work #work|none
standard_errors|cov n se|+cov #cov n +se #se|none
correlation|cov n corr|+cov #cov n +corr #corr|none
lm_work_len|m n|m n|size
lm_robust_work_len|m n|m n|size
nelder_mead_work_len|n|n|size
powell_work_len|n|n|size
levenberg_marquardt|residual jacobian x m options work|3:residual 3:jacobian ctx +x #x m options +work #work res|Minimum
levenberg_marquardt_weighted|residual jacobian weights x m options work|3:residual 3:jacobian ctx +weights #weights +x #x m options +work #work res|Minimum
levenberg_marquardt_fd|residual x m options work|3:residual ctx +x #x m options +work #work res|Minimum
levenberg_marquardt_robust|residual jacobian loss f_scale x m options work|3:residual 3:jacobian ctx loss f_scale +x #x m options +work #work res|Minimum
nelder_mead|f x options work|2 ctx +x #x options +work #work res|Minimum
nelder_mead_bounded|f x lower upper options work|2 ctx +x #x +lower #lower +upper #upper options +work #work res|Minimum
powell|f x options work|2 ctx +x #x options +work #work res|Minimum
powell_bounded|f x lower upper options work|2 ctx +x #x +lower #lower +upper #upper options +work #work res|Minimum
TABLE

for my $row (@table) {
    for my $single ( 0, 1 ) {
        my $name = $row->[0] . ( $single ? '_f32' : q{} );
        push @EXPORT_OK, $name;
        *{ qualify_to_ref( $name, __PACKAGE__ ) } = sub {
            return Math::RiceMath::OptimSmall::FFI::invoke( $row, $single, @_ );
        };
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::OptimSmall - Small, dense numerical optimization through the C library

=head1 SYNOPSIS

    use Math::RiceMath::OptimSmall qw(golden);
    my $minimum = golden(sub { ($_[0] - 2)**2 }, 0, 4);

Arrays are references; matrices are row-major; mutations survive errors. Options are optional hash references with C defaults for omitted fields. Scalar callbacks take a number, array callbacks an input array reference; Jacobian callbacks also receive an output array reference to fill. The _f32 functions use float arithmetic.

=head1 FUNCTIONS

C<golden(f,a,b,options)>, C<golden_f32>. C<bracket_min(f,a,b,options)>, C<bracket_min_f32>. C<brent_min(f,a,b,options)>, C<brent_min_f32>. C<gradient_richardson(f,x,g)>, C<gradient_richardson_f32>. C<derivative_richardson(f,x)>, C<derivative_richardson_f32>. C<gradient_fd(f,x,g)>, C<gradient_fd_f32>. C<jacobian_fd(f,x,r0,jac,work)>, C<jacobian_fd_f32>. C<hessian_fd(f,x,hess)>, C<hessian_fd_f32>. C<cholesky_factor(a,n)>, C<cholesky_factor_f32>. C<cholesky_solve(l,n,b)>, C<cholesky_solve_f32>. C<cholesky_logdet(l,n)>, C<cholesky_logdet_f32>. C<cholesky_inverse(l,n,out)>, C<cholesky_inverse_f32>. C<cholesky_rank1_update(l,n,v)>, C<cholesky_rank1_update_f32>.

C<covariance(jac,m,n,cost,cov,work)>, C<covariance_f32>. C<covariance_unscaled(jac,m,n,cov,work)>, C<covariance_unscaled_f32>. C<standard_errors(cov,n,se)>, C<standard_errors_f32>. C<correlation(cov,n,corr)>, C<correlation_f32>. C<lm_work_len(m,n)>, C<lm_work_len_f32>. C<lm_robust_work_len(m,n)>, C<lm_robust_work_len_f32>. C<nelder_mead_work_len(n)>, C<nelder_mead_work_len_f32>. C<powell_work_len(n)>, C<powell_work_len_f32>. C<levenberg_marquardt(residual,jacobian,x,m,options,work)>, C<levenberg_marquardt_f32>. C<levenberg_marquardt_weighted(residual,jacobian,weights,x,m,options,work)>, C<levenberg_marquardt_weighted_f32>. C<levenberg_marquardt_fd(residual,x,m,options,work)>, C<levenberg_marquardt_fd_f32>. C<levenberg_marquardt_robust(residual,jacobian,loss,f_scale,x,m,options,work)>, C<levenberg_marquardt_robust_f32>. C<nelder_mead(f,x,options,work)>, C<nelder_mead_f32>. C<nelder_mead_bounded(f,x,lower,upper,options,work)>, C<nelder_mead_bounded_f32>. C<powell(f,x,options,work)>, C<powell_f32>. C<powell_bounded(f,x,lower,upper,options,work)>, C<powell_bounded_f32>. Pass undef for options to use the C defaults. The caller owns the work arrays; the work_len functions give their sizes and return numbers. Covariance functions write their caller-owned arrays and return undef.

The least-squares, Nelder-Mead and Powell minimizers return hash references with x (the caller array, updated in place), value, iterations, evaluations, jacobians and stop.

Scalar minimizers return hash references: x, value, lo, hi, iterations, evaluations, stop. Brackets return a, b, c, fa, fb, fc, evaluations. Derivative Richardson returns value and evaluations in a hash reference. Gradient, Jacobian and Hessian functions return evaluation counts. Logdet returns a number; other Cholesky functions return undef and write their caller-owned arrays.

=head1 ERRORS

Nonzero C status throws a Math::RiceMath::OptimSmall::Error subclass: InvalidInput, NonFiniteValue, IterationLimit, NotPositiveDefinite, NullPointer, Panic or UnknownError. Accessors expose status, kind, kind_name, field, reason, position and present numeric detail fields. LibraryNotFound names both lookup locations. Callback exceptions are rethrown unchanged, including exception objects.

=head1 LICENSE

MIT OR Apache-2.0

Copyright Kevin J. Rice.

=cut
