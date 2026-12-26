use strict;
use warnings;
use Test::More;
use Math::GSL::Chebyshev;
use Math::GSL::Deriv;
use Math::GSL::Diff;
use Math::GSL::Integration;
use Math::GSL::Monte;
use Math::GSL::ODEIV;

# Rejected arguments must give an error, not a segmentation fault (issue #49)

my @functions = qw/
    Chebyshev::gsl_cheb_init
    Deriv::gsl_deriv_central
    Diff::gsl_diff_central
    Integration::gsl_integration_qags
    Monte::gsl_monte_plain_integrate
    ODEIV::gsl_odeiv_evolve_apply
    ODEIV::gsl_odeiv_step_apply
/;

for my $name (@functions) {
    my $function = \&{"Math::GSL::$name"};
    eval { $function->() };
    like($@, qr/Usage: /, "$name without arguments");
}

eval { Math::GSL::Deriv::gsl_deriv_central(sub { 1 }, 2) };
like($@, qr/Usage: /, 'too few arguments');

eval { Math::GSL::Chebyshev::gsl_cheb_init('x', sub { 1 }, 0, 1) };
like($@, qr/argument 1 of type/, 'invalid argument before the callback');

eval { Math::GSL::Deriv::gsl_deriv_central(sub { 1 }, 'x', 0.01) };
like($@, qr/argument 2 of type/, 'invalid argument after the callback');

done_testing;
