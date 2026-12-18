package Math::RiceMath::Ode;
use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::Ode::FFI;
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = ();

# A C argument "a:b" is derived from Perl argument b; "=kind" names the result.
my ( $M, $W, $S, $E ) = ( 'method:tableau f', 'work work_len:work', '=stats', 'ctx t0 t1 y n:y' );
my $P      = 'pivots pivots_len:pivots';
my $A      = 'a a_len:a n';
my $B      = 'ab ab_len:ab n kl ku';
my @LINALG = (
    "lu_factor|a n pivots|$A $P",
    "lu_solve|a n pivots b|$A $P b b_len:b",
    "band_len|n kl ku|n kl ku =size",
    "band_lu_factor|ab n kl ku pivots|$B $P",
    "band_lu_solve|ab n kl ku pivots b|$B $P b b_len:b",
    "lu_det|a n pivots|$A $P =real",
    "lu_solve_transpose|a n pivots b|$A $P b b_len:b",
    "band_lu_det|ab n kl ku pivots|$B $P =real",
    "matrix_norm1|a n|$A =real",
    "lu_rcond1|a n pivots anorm work|$A $P anorm work work_len:work =real",
    "rosenbrock23_work_len|n|n =size",
    "fd_jacobian|f t y f0 jy jt work|f ctx t y n:y f0 f0_len:f0 jy jy_len:jy jt jt_len:jt work work_len:work",
    "rosenbrock23_step|f jac t h y out work pivots|f jac ctx t h y n:y out out_len:out $W $P",
    "rosenbrock23|f jac t0 t1 y options work pivots|f jac $E options $W $P $S",
    "rosenbrock23_fd_work_len|n|n =size",
    "rosenbrock23_fd|f t0 t1 y options work pivots|f $E options $W $P $S",
);
my @TABLE = (
    "error_norm|err y0 y1 atol rtol|err y0 y1 n:err atol rtol =real",
    "initial_step|f t0 t1 y0 f0 q options work|f ctx t0 t1 y:y0 f0 n:y0 q options $W =real",
    "hermite|step t out|step t out out_len:out",
    "step|tableau f t h y k y_new err|$M ctx t h y n:y k k_len:k y_new err",
    "work_len|stages n|stages n =size",
    "solve|tableau f t0 t1 y options work|$M $E options $W $S",
    "solve_with|tableau f t0 t1 y options work observe|$M observe $E options $W $S",
    "solve_dense|tableau f t0 y t_out y_out options work|$M ctx t0 y n:y t_out t_out_len:t_out y_out y_out_len:y_out options $W $S",
    "solve_integral|tableau f t0 t1 y integral options work|$M $E integral integral_len:integral options $W $S",
    "solve_event|tableau f g t0 t1 y options work|$M g $E options $W =event",
    "solve_event_dir|tableau f g t0 t1 y event_options work|$M g $E options:event_options direction:event_options $W =event",
    "solve_fixed|tableau f t0 t1 steps y work|$M ctx t0 t1 steps y n:y $W $S",
    "richardson_work_len|stages n|stages n =size",
    "solve_fixed_richardson|tableau f t0 t1 steps y err work|$M ctx t0 t1 steps y n:y err err_len:err $W $S",
    @LINALG,
);
for my $line (@TABLE) {
    my ( $name, $perl, $c ) = split /\|/msx, $line;
    my @perl = split q{ }, $perl;
    my @c    = split q{ }, $c;
    for my $f32 ( 0, 1 ) {
        my $public = $name . ( $f32 ? '_f32' : q{} );
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- subs are made from the table
        no strict 'refs';
        *{ __PACKAGE__ . q{::} . $public }
            = sub { Math::RiceMath::Ode::FFI::invoke( $name, $f32, \@perl, \@c, @_ ) };
        push @EXPORT_OK, $public;
    }
}
1;
__END__

=head1 NAME

Math::RiceMath::Ode - Solve ordinary differential equations and linear systems with a verified Rust core

=head1 VERSION

This document describes version v0.1.1 of Math::RiceMath::Ode.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Ode qw(solve work_len lu_factor lu_solve);

    my $decay   = sub { my ( $t, $y ) = @_; return [ -$y->[0] ] };
    my $options = { rtol => 1e-8, atol => 1e-10 };
    my $y       = [1];
    my $stats   = solve( 'dopri5', $decay, 0, 1, $y, $options, [ (0) x work_len( 7, 1 ) ] );
    printf "solve: y=%.6f accepted=%d\n", $y->[0], $stats->{accepted};

    my ( $a, $pivots, $b ) = ( [ 2, 1, 1, 3 ], [ 0, 0 ], [ 1, 2 ] );
    lu_factor( $a, 2, $pivots );
    lu_solve( $a, 2, $pivots, $b );
    printf "linear: %.6f %.6f\n", @{$b};

Output:

    solve: y=0.367879 accepted=12
    linear: 0.200000 0.600000

=head1 DESCRIPTION

Many things change with time. A rule says how fast a thing changes at each moment.
This library finds the whole path from that rule. It also solves dense and band linear systems.

The module calls the verified Rust core through the C shared library C<ricemath-ode-capi>.
It uses L<FFI::Platypus> for the calls. Prebuilt binaries are at
L<https://github.com/ricemath/ricemath-ode/releases>.
You can also set the environment variable C<RICEMATH_ODE_LIB> to the library file.
If the library is missing, the module throws C<Math::RiceMath::Ode::Error::LibraryNotFound>.

All arguments are positional. Arrays are array references.
You size output, work and pivot arrays before the call.
A function with no scalar result returns C<undef>.
A failing call can leave arrays changed.
The tableau is the name C<bs23>, C<dopri5>, C<rkf45>, C<cash_karp> or C<rk4>, or a number from 0 to 4.
The tableau C<rk4> has no error estimate. Use it only with the fixed-step functions.
A callback C<f(t, y)> returns an array reference of the derivatives.
A callback C<jac(t, y)> returns C<n * n> row-major values and then C<n> time derivatives.

=head1 INSTALLATION

Install the prebuilt C<ricemath-ode-capi> shared library from
L<https://github.com/ricemath/ricemath-ode/releases>.
Or set C<RICEMATH_ODE_LIB> to the path of the library file.
Then install the module:

    cpanm Math::RiceMath::Ode

The module needs Perl 5.20 or newer and L<FFI::Platypus> 2.00 or newer.
The tests also need L<Test2::V0>.

=head1 EXPORTS

The module exports nothing by default.
Every function in C<@EXPORT_OK> can be imported by name:

    use Math::RiceMath::Ode qw(solve work_len);

Each function has a twin with the suffix C<_f32> for single precision.

=head1 FUNCTIONS

=head2 solve

In plain words: Gives you the state of your system at a later time, when you know the rule of change and the start state. Use it as your first choice. It picks the step size by itself and keeps the error small.

Call: C<solve( $tableau, $f, $t0, $t1, $y, $options, $work )>. Import it with C<< use Math::RiceMath::Ode qw(solve); >>.

Inputs:

Input C<< tableau >>: the method table, for example C<< DOPRI5 >>.. Type: string. Unit: none. It must have an error estimate.

Input C<< f >>: your function.. Type: code reference. Unit: none. It writes the rate of change of the state into its last argument.

Input C<< t0 >>: start time and end time, in your unit of time.. Type: number. Unit: time. Both finite. C<< t1 >> may be less than C<< t0 >>.

Input C<< t1 >>: start time and end time, in your unit of time.. Type: number. Unit: time. Both finite. C<< t1 >> may be less than C<< t0 >>.

Input C<< y >>: the state.. Type: array reference of numbers. Unit: state. It holds the start state when you call, and the end state when the function returns. At least one value, all finite.

Input C<< options >>: the tolerances.. Type: hash reference or undef. Unit: none. C<< rtol >> and C<< atol >> finite and at least 0, and not both 0. C<< first_step >> finite and at least 0. C<< max_step >> above 0. C<< max_steps >> at least 1.

Input C<< work >>: work space.. Type: array reference of numbers. Unit: none. At least C<< work_len(S, the number of values of  >>yC<< ) >> values, where C<< S >> is the number of stages of the tableau.

Result: Stats hash; y changes. The statistics of the run (C<< Stats >>: accepted steps, rejected steps, calls of C<< f >>). The state C<< y >> holds the value at C<< t1 >>.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>, with the name of the first wrong input). C<< f >> is not finite at the start (C<< Math::RiceMath::Ode::Error::NonFiniteValue >>). The solver makes C<< max_steps >> steps before the end (C<< Math::RiceMath::Ode::Error::TooManySteps >>). The step size gets too small (C<< Math::RiceMath::Ode::Error::StepSizeTooSmall >>). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $y     = [1];
    my $stats = solve( 'bs23', $decay, 0, 1, $y, $options, [ (0) x work_len( 4, 1 ) ] );
    printf "y=%.6f accepted=%d\n", $y->[0], $stats->{accepted};

Output:

    y=0.367879 accepted=143

Method: It makes adaptive Runge-Kutta steps with an embedded pair and checks the error of each step against the tolerance.

Single precision: call C<< solve_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_f32

Single-precision twin of L</solve>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_with

In plain words: Does the same work as C<< solve >>, and also shows you each accepted step while it runs. Use it when you want to record the path, or to stop early.

Call: C<solve_with( $tableau, $f, $t0, $t1, $y, $options, $work, $observe )>. Import it with C<< use Math::RiceMath::Ode qw(solve_with); >>.

Inputs:

Input C<< tableau >>: the method table, for example C<< DOPRI5 >>.. Type: string. Unit: none. It must have an error estimate.

Input C<< f >>: your function.. Type: code reference. Unit: none. It writes the rate of change of the state into its last argument.

Input C<< t0 >>: start time and end time, in your unit of time.. Type: number. Unit: time. Both finite. C<< t1 >> may be less than C<< t0 >>.

Input C<< t1 >>: start time and end time, in your unit of time.. Type: number. Unit: time. Both finite. C<< t1 >> may be less than C<< t0 >>.

Input C<< y >>: the state.. Type: array reference of numbers. Unit: state. It holds the start state when you call, and the end state when the function returns. At least one value, all finite.

Input C<< options >>: the tolerances.. Type: hash reference or undef. Unit: none. C<< rtol >> and C<< atol >> finite and at least 0, and not both 0. C<< first_step >> finite and at least 0. C<< max_step >> above 0. C<< max_steps >> at least 1.

Input C<< work >>: work space.. Type: array reference of numbers. Unit: none. At least C<< work_len(S, the number of values of  >>yC<< ) >> values, where C<< S >> is the number of stages of the tableau.

Input C<< observe >>: your function.. Type: code reference. Unit: none. It gets each accepted step. When it returns true, the run stops.

Result: Stats hash; y changes. The statistics of the run. C<< y >> holds the state at the end of the last accepted step.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>, with the name of the first wrong input). C<< f >> is not finite at the start (C<< Math::RiceMath::Ode::Error::NonFiniteValue >>). The solver makes C<< max_steps >> steps before the end (C<< Math::RiceMath::Ode::Error::TooManySteps >>). The step size gets too small (C<< Math::RiceMath::Ode::Error::StepSizeTooSmall >>). The tableau has no error estimate (C<< Math::RiceMath::Ode::Error::InvalidInput >>, name C<< tableau >>). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $seen    = 0;
    my $observe = sub { $seen++; return 0 };
    my $stats   = solve_with( 'bs23', $decay, 0, 1, [1], $options, [ (0) x work_len( 4, 1 ) ], $observe );
    printf "seen=%d accepted=%d\n", $seen, $stats->{accepted};

Output:

    seen=143 accepted=143

Method: It makes the same steps as C<< solve >> and calls C<< observe >> after each accepted step.

Single precision: call C<< solve_with_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_with_f32

Single-precision twin of L</solve_with>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 work_len

In plain words: Tells you how big the work space must be for C<< solve >> and C<< solve_fixed >>.

Call: C<work_len( $stages, $n )>. Import it with C<< use Math::RiceMath::Ode qw(work_len); >>.

Inputs:

Input C<< stages >>: the number of stages of the tableau.. Type: integer. Unit: none. A whole number.

Input C<< n >>: the number of values in the state.. Type: integer. Unit: none. A whole number.

Result: Work length C<< (stages + 2) * n >>. The number of values that the work space must hold.

Errors: It does not fail. Very large inputs can overflow the whole number. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    print work_len( 4, 3 ), "\n";

Output:

    18

Method: It multiplies the number of stages by the size of the state and adds the room for the other arrays.

Single precision: call C<< work_len_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 work_len_f32

Single-precision twin of L</work_len>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 step

In plain words: Makes one single step of a Runge-Kutta method. Use it when you write your own loop. It does not decide if the step is good.

Call: C<step( $tableau, $f, $t, $h, $y, $k, $y_new, $err )>. Import it with C<< use Math::RiceMath::Ode qw(step); >>.

Inputs:

Input C<< tableau >>: the method table.. Type: string. Unit: none.

Input C<< f >>: your function for the rate of change.. Type: code reference. Unit: none.

Input C<< t >>: the time at the start of the step.. Type: number. Unit: time. Finite.

Input C<< h >>: the step size, in your unit of time.. Type: number. Unit: time. Finite. A negative value steps back in time.

Input C<< y >>: the state at C<< t >>.. Type: array reference of numbers. Unit: state. At least one value.

Input C<< k >>: work space for the stages.. Type: array reference of numbers. Unit: none. It holds C<< S * n >> values. The first C<< n >> values must hold C<< f(t, y) >> when you call.

Input C<< y_new >>: the new state.. Type: array reference of numbers. Unit: state. At least C<< n >> values.

Input C<< err >>: the error estimate.. Type: array reference of numbers. Unit: state. At least C<< n >> values.

Result: undef; k, y_new and err change. The new state in C<< y_new >> and the error estimate in C<< err >>.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>): C<< t >> or C<< h >> is not finite, C<< y >> is empty, or C<< k >>, C<< y_new >> or C<< err >> is too short. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $y_new, $err ) = ( [0], [0] );
    my $k = [ -1, 0, 0, 0 ];
    step( 'bs23', $decay, 0, 0.001, [1], $k, $y_new, $err );
    printf "y=%.10g error=%.10g\n", $y_new->[0], $err->[0];

Output:

    y=0.9990004998 error=2.081250002e-11

Method: It computes each stage of the tableau, then adds the weighted stages to the state.

Single precision: call C<< step_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 step_f32

Single-precision twin of L</step>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 error_norm

In plain words: Tells you how big the error of a step is, compared with what you accept. A value of 1 or less means the step is good.

Call: C<error_norm( $err, $y0, $y1, $atol, $rtol )>. Import it with C<< use Math::RiceMath::Ode qw(error_norm); >>.

Inputs:

Input C<< err >>: the error estimate of the step.. Type: array reference of numbers. Unit: state.

Input C<< y0 >>: the state at the start of the step.. Type: array reference of numbers. Unit: state.

Input C<< y1 >>: the state at the end of the step.. Type: array reference of numbers. Unit: state.

Input C<< atol >>: the absolute tolerance, in the unit of the state.. Type: number. Unit: state. At least 0.

Input C<< rtol >>: the relative tolerance.. Type: number. Unit: none. At least 0.

Result: Scaled RMS error. One number: the root mean square of the scaled error.

Errors: It does not return an error. The result is not a number when a tolerance makes the scale zero. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $norm = error_norm( [ 1e-7, -3e-8 ], [ 1, 2 ], [ 1.1, 1.9 ], 1e-6, 1e-3 );
    printf "error norm: %.10g\n", $norm;

Output:

    error norm: 6.509313385e-05

Method: It divides each error by C<< atol + rtol * max(|y0|, |y1|) >> and takes the root mean square.

Single precision: call C<< error_norm_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 error_norm_f32

Single-precision twin of L</error_norm>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 initial_step

In plain words: Suggests the size of the first step. Use it when you write your own solver. The function C<< solve >> already calls it for you.

Call: C<initial_step( $f, $t0, $t1, $y0, $f0, $q, $options, $work )>. Import it with C<< use Math::RiceMath::Ode qw(initial_step); >>.

Inputs:

Input C<< f >>: your function for the rate of change.. Type: code reference. Unit: none.

Input C<< t0 >>: start time and end time.. Type: number. Unit: time. Finite and not equal.

Input C<< t1 >>: start time and end time.. Type: number. Unit: time. Finite and not equal.

Input C<< y0 >>: the start state.. Type: array reference of numbers. Unit: state. At least one value, all finite.

Input C<< f0 >>: the rate of change at the start.. Type: array reference of numbers. Unit: state per time. You must compute it first. At least as many values as C<< y0 >>.

Input C<< q >>: the order of the step size rule of the tableau.. Type: integer. Unit: none.

Input C<< options >>: the tolerances, as for C<< solve >>.. Type: hash reference or undef. Unit: none.

Input C<< work >>: work space of at least C<< 2 * y0.len() >> values.. Type: array reference of numbers. Unit: none.

Result: Initial step magnitude; work changes. A positive step size.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>): C<< t0 >> or C<< t1 >> is not finite, C<< t1 >> equals C<< t0 >>, C<< y0 >> is empty or not finite, C<< f0 >> is too short, an option is wrong or C<< work >> is too short. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $h = initial_step( $decay, 0, 1, [1], [-1], 3, $options, [ 0, 0 ] );
    printf "first step: %.6g\n", $h;

Output:

    first step: 0.00317015

Method: It uses the usual start step rule: it tries a small test step and scales the size from the size of C<< y0 >> and of the rates of change.

Single precision: call C<< initial_step_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 initial_step_f32

Single-precision twin of L</initial_step>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_dense

In plain words: Gives you the state at the times that you choose, for example every second. Use it when you want a table of values, not only the last one.

Call: C<solve_dense( $tableau, $f, $t0, $y, $t_out, $y_out, $options, $work )>. Import it with C<< use Math::RiceMath::Ode qw(solve_dense); >>.

Inputs:

Input C<< tableau >>: as for C<< solve >>.. Type: string. Unit: none.

Input C<< f >>: as for C<< solve >>.. Type: code reference. Unit: none.

Input C<< options >>: as for C<< solve >>.. Type: hash reference or undef. Unit: none.

Input C<< work >>: as for C<< solve >>.. Type: array reference of numbers. Unit: none.

Input C<< t0 >>: the start time.. Type: number. Unit: time. Finite.

Input C<< y >>: the start state.. Type: array reference of numbers. Unit: state. It holds the state at the last output time at the end.

Input C<< t_out >>: the output times.. Type: array reference of numbers. Unit: time. Not empty, all finite, and in one direction from C<< t0 >>. A time may repeat.

Input C<< y_out >>: room for the results.. Type: array reference of numbers. Unit: state. At least C<< the number of values of  >>yC<<  * t_out.len() >> values, one group for each output time.

Result: Stats hash; y and y_out change. The statistics of the run. C<< y_out >> holds the state at each output time.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>, with the name of the first wrong input). C<< f >> is not finite at the start (C<< Math::RiceMath::Ode::Error::NonFiniteValue >>). The solver makes C<< max_steps >> steps before the end (C<< Math::RiceMath::Ode::Error::TooManySteps >>). The step size gets too small (C<< Math::RiceMath::Ode::Error::StepSizeTooSmall >>). C<< t_out >> is empty or not in order (C<< Math::RiceMath::Ode::Error::InvalidInput >>). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $y_out = [ 0, 0 ];
    solve_dense( 'bs23', $decay, 0, [1], [ 0.5, 1 ], $y_out, $options, [ (0) x work_len( 4, 1 ) ] );
    printf "%.6f %.6f\n", @{$y_out};

Output:

    0.606531 0.367879

Method: It runs the adaptive solver and fills each output time with a cubic curve over the step that holds it.

Single precision: call C<< solve_dense_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_dense_f32

Single-precision twin of L</solve_dense>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 hermite

In plain words: Gives you the state at a time inside a step that the solver accepted. Use it in the C<< observe >> function of C<< solve_with >>.

Call: C<hermite( $step, $t, $out )>. Import it with C<< use Math::RiceMath::Ode qw(hermite); >>.

Inputs:

Input C<< step >>: the accepted step, from C<< solve_with >>.. Type: hash reference. Unit: none. It holds the times, the states and the rates of change at both ends.

Input C<< t >>: the time to read, in your unit of time.. Type: number. Unit: time. It should lie inside the step.

Input C<< out >>: room for the state.. Type: array reference of numbers. Unit: state. It gets the smaller of C<< out.len() >> and the state size.

Result: undef; interpolated state in out. The state at C<< t >> in C<< out >>.

Errors: It does not return an error. A time outside the step gives a guess that gets worse far from the step. A step of zero length gives values that are not numbers. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $step = { t0 => 0, t1 => 1, y0 => [1], y1 => [0.36788], f0 => [-1], f1 => [-0.36788], n => 1 };
    my $out  = [0];
    hermite( $step, 0.5, $out );
    printf "y(0.5)=%.6f\n", $out->[0];

Output:

    y(0.5)=0.604925

Method: It fits a cubic curve through the states and the rates of change at both ends of the step.

Single precision: call C<< hermite_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 hermite_f32

Single-precision twin of L</hermite>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_integral

In plain words: Gives you the state at C<< t1 >> and also the area under the curve of each value, from C<< t0 >> to C<< t1 >>. Use it for a total, for example the total amount that flowed.

Call: C<solve_integral( $tableau, $f, $t0, $t1, $y, $integral, $options, $work )>. Import it with C<< use Math::RiceMath::Ode qw(solve_integral); >>.

Inputs:

Input C<< tableau >>: as for C<< solve >>.. Type: string. Unit: none.

Input C<< f >>: as for C<< solve >>.. Type: code reference. Unit: none.

Input C<< options >>: as for C<< solve >>.. Type: hash reference or undef. Unit: none.

Input C<< work >>: as for C<< solve >>.. Type: array reference of numbers. Unit: none.

Input C<< t0 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< t1 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< y >>: the state.. Type: array reference of numbers. Unit: state. At least one value, all finite.

Input C<< integral >>: room for the areas.. Type: array reference of numbers. Unit: state times time. At least C<< the number of values of  >>y values. The function sets them to 0 first.

Result: Stats hash; y and integral change. The statistics of the run. C<< y >> holds the state at C<< t1 >>. C<< integral >> holds the areas.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>), including an C<< integral >> that is too short. The other failures are those of C<< solve >>. When C<< t0 >> equals C<< t1 >>, the areas are 0 and C<< f >> is not called. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $y, $area ) = ( [1], [0] );
    solve_integral( 'bs23', $decay, 0, 1, $y, $area, $options, [ (0) x work_len( 4, 1 ) ] );
    printf "y=%.6f area=%.6f\n", $y->[0], $area->[0];

Output:

    y=0.367879 area=0.632121

Method: It adds the area of the cubic curve of each accepted step.

Single precision: call C<< solve_integral_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_integral_f32

Single-precision twin of L</solve_integral>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_event

In plain words: Follows the system until your value C<< g >> changes sign, for example until a ball hits the floor. It tells you when this happens and where the system is then.

Call: C<solve_event( $tableau, $f, $g, $t0, $t1, $y, $options, $work )>. Import it with C<< use Math::RiceMath::Ode qw(solve_event); >>.

Inputs:

Input C<< tableau >>: as for C<< solve >>.. Type: string. Unit: none.

Input C<< f >>: as for C<< solve >>.. Type: code reference. Unit: none.

Input C<< options >>: as for C<< solve >>.. Type: hash reference or undef. Unit: none.

Input C<< g >>: your event function.. Type: code reference. Unit: none. It gives a number. The event is where the sign changes.

Input C<< t0 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< t1 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< y >>: the state.. Type: array reference of numbers. Unit: state. It holds the state at the event, or at C<< t1 >>, when you return.

Input C<< work >>: work space of at least C<< work_len(S, n) + n >> values.. Type: array reference of numbers. Unit: none.

Result: Event hash; y changes. An C<< Event >>: whether the event was found, the time of it, and the statistics. C<< y >> holds the state at the event.

Errors: As for C<< solve >>. A zero of C<< g >> at C<< t0 >> is not an event. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $g     = sub { my ( $t, $y ) = @_; return $y->[0] - 0.5 };
    my $event = solve_event( 'bs23', $decay, $g, 0, 2, [1], $options, [ (0) x ( work_len( 4, 1 ) + 1 ) ] );
    printf "found=%d t=%.6f\n", $event->{found}, $event->{t};

Output:

    found=1 t=0.693147

Method: It runs the adaptive solver, then finds the sign change inside the step with a bisection of the cubic curve.

Single precision: call C<< solve_event_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_event_f32

Single-precision twin of L</solve_event>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_event_dir

In plain words: Does the same as C<< solve_event >>, but it stops only for a crossing in the direction that you choose. Use it to catch only a ball that falls, not a ball that rises.

Call: C<solve_event_dir( $tableau, $f, $g, $t0, $t1, $y, $event_options, $work )>. Import it with C<< use Math::RiceMath::Ode qw(solve_event_dir); >>.

Inputs:

Input C<< tableau >>: as for C<< solve >>.. Type: string. Unit: none.

Input C<< f >>: as for C<< solve >>.. Type: code reference. Unit: none.

Input C<< g >>: your event function.. Type: code reference. Unit: none. It gives a number. The event is where the sign changes.

Input C<< t0 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< t1 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< event_options >>: the tolerances and the direction, made with a hash with the C<< direction >> key.. Type: hash reference or undef. Unit: none. The direction is 1 (rising), -1 (falling) or 0 (both).

Input C<< y >>: the state.. Type: array reference of numbers. Unit: state. It holds the state at the event, or at C<< t1 >>, when you return.

Input C<< work >>: work space of at least C<< work_len(S, n) + n >> values.. Type: array reference of numbers. Unit: none.

Result: Event hash; y changes. An C<< Event >>, as for C<< solve_event >>.

Errors: The direction is not 1, -1 or 0 (C<< Math::RiceMath::Ode::Error::InvalidInput >>, name C<< direction >>). The other failures are those of C<< solve_event >>. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $g       = sub { my ( $t, $y ) = @_; return $y->[0] - 0.5 };
    my $eo      = { %{$options}, direction => 1 };
    my $event   = solve_event_dir( 'bs23', $decay, $g, 0, 2, [1], $eo, [ (0) x ( work_len( 4, 1 ) + 1 ) ] );
    printf "rising crossing found=%d\n", $event->{found};

Output:

    rising crossing found=0

Method: It does the work of C<< solve_event >>, and it accepts a sign change only in the direction that you ask for.

Single precision: call C<< solve_event_dir_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_event_dir_f32

Single-precision twin of L</solve_event_dir>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_fixed

In plain words: Follows the system with a number of equal steps that you choose. Use it when you need the same work and the same answer on every run.

Call: C<solve_fixed( $tableau, $f, $t0, $t1, $steps, $y, $work )>. Import it with C<< use Math::RiceMath::Ode qw(solve_fixed); >>.

Inputs:

Input C<< tableau >>: the method table.. Type: string. Unit: none. The error estimate is not used.

Input C<< f >>: your function for the rate of change.. Type: code reference. Unit: none.

Input C<< t0 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< t1 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< steps >>: the number of steps.. Type: integer. Unit: none. At least 1.

Input C<< y >>: the state.. Type: array reference of numbers. Unit: state. At least one value, all finite.

Input C<< work >>: work space of at least C<< work_len(S, the number of values of  >>yC<< ) >> values.. Type: array reference of numbers. Unit: none.

Result: Stats hash; y changes. The statistics of the run. C<< y >> holds the state at C<< t1 >>.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>): C<< t0 >> or C<< t1 >> is not finite, C<< steps >> is 0, C<< y >> is wrong, or C<< work >> is too short. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $y = [1];
    solve_fixed( 'bs23', $decay, 0, 1, 10, $y, [ (0) x work_len( 4, 1 ) ] );
    printf "y=%.6f\n", $y->[0];

Output:

    y=0.367863

Method: It takes C<< steps >> steps of the size C<< (t1 - t0) / steps >> with the table that you give.

Single precision: call C<< solve_fixed_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_fixed_f32

Single-precision twin of L</solve_fixed>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_fixed_richardson

In plain words: Follows the system with fixed steps, and also tells you how large the error is. Use it when the step count is fixed and you still want an error estimate.

Call: C<solve_fixed_richardson( $tableau, $f, $t0, $t1, $steps, $y, $err, $work )>. Import it with C<< use Math::RiceMath::Ode qw(solve_fixed_richardson); >>.

Inputs:

Input C<< tableau >>: the method table.. Type: string. Unit: none. The error estimate is not used.

Input C<< f >>: your function for the rate of change.. Type: code reference. Unit: none.

Input C<< t0 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< t1 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< steps >>: the number of steps.. Type: integer. Unit: none. At least 1.

Input C<< y >>: the state.. Type: array reference of numbers. Unit: state. At least one value, all finite.

Input C<< err >>: room for the error estimate.. Type: array reference of numbers. Unit: state. At least C<< the number of values of  >>y values.

Input C<< work >>: work space of at least C<< richardson_work_len(S, the number of values of  >>yC<< ) >> values.. Type: array reference of numbers. Unit: none.

Result: Stats hash; y and err change. The statistics of the run. C<< y >> holds the improved state. C<< err >> holds the estimate of the error.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>): as for C<< solve_fixed >>, or twice C<< steps >> does not fit in a 32-bit number, or the method has order 0, or C<< err >> or C<< work >> is too short. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $y, $estimate ) = ( [1], [0] );
    solve_fixed_richardson( 'bs23', $decay, 0, 1, 10, $y, $estimate, [ (0) x richardson_work_len( 4, 1 ) ] );
    printf "y=%.8f error estimate=%.2e\n", $y->[0], abs $estimate->[0];

Output:

    y=0.36787953 error estimate=2.09e-06

Method: It runs with C<< steps >> and with C<< 2 * steps >> steps and uses the difference of the two results to estimate and remove the error.

Single precision: call C<< solve_fixed_richardson_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 solve_fixed_richardson_f32

Single-precision twin of L</solve_fixed_richardson>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 richardson_work_len

In plain words: Tells you how big the work space must be for C<< solve_fixed_richardson >>.

Call: C<richardson_work_len( $stages, $n )>. Import it with C<< use Math::RiceMath::Ode qw(richardson_work_len); >>.

Inputs:

Input C<< stages >>: the number of stages of the tableau.. Type: integer. Unit: none.

Input C<< n >>: the number of values in the state.. Type: integer. Unit: none.

Result: Work length C<< (stages + 4) * n >>. The number of values that the work space must hold.

Errors: It does not fail. Very large inputs can overflow the whole number. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    print richardson_work_len( 4, 3 ), "\n";

Output:

    24

Method: It adds the work space of one run to the room for the extra results.

Single precision: call C<< richardson_work_len_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 richardson_work_len_f32

Single-precision twin of L</richardson_work_len>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 rosenbrock23

In plain words: Follows a stiff system, one with very fast and very slow changes together. Use it when C<< solve >> needs tiny steps or fails. You must give the Jacobian.

Call: C<rosenbrock23( $f, $jac, $t0, $t1, $y, $options, $work, $pivots )>. Import it with C<< use Math::RiceMath::Ode qw(rosenbrock23); >>.

Inputs:

Input C<< f >>: your function for the rate of change.. Type: code reference. Unit: none.

Input C<< jac >>: your function for the Jacobian.. Type: code reference. Unit: none. It writes the table of rates (row by row, C<< n * n >> values) and the rate of change with time.

Input C<< t0 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< t1 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< y >>: the state.. Type: array reference of numbers. Unit: state.

Input C<< options >>: the tolerances, as for C<< solve >>.. Type: hash reference or undef. Unit: none.

Input C<< work >>: work space of at least C<< rosenbrock23_work_len(n) >> values.. Type: array reference of numbers. Unit: none.

Input C<< pivots >>: room for C<< n >> whole numbers.. Type: array reference of integers. Unit: none.

Result: Stats hash; y, work and pivots change. The statistics of the run, with the count of Jacobians. C<< y >> holds the state at C<< t1 >>.

Errors: As for C<< solve >>. A matrix of a step is singular (C<< Math::RiceMath::Ode::Error::SingularMatrix >>). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $jac   = sub { return [ -1, 0 ] };
    my $y     = [1];
    my $stats = rosenbrock23( $decay, $jac, 0, 1, $y, $options, [ (0) x rosenbrock23_work_len(1) ], [0] );
    printf "y=%.5f jacobians>0=%d\n", $y->[0], $stats->{jacobians} > 0 ? 1 : 0;

Output:

    y=0.36788 jacobians>0=1

Method: It makes adaptive steps of the Rosenbrock 2(3) method and solves a linear system with LU factorisation in each step.

Single precision: call C<< rosenbrock23_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 rosenbrock23_f32

Single-precision twin of L</rosenbrock23>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 rosenbrock23_fd

In plain words: Does the same as C<< rosenbrock23 >>, but you do not give the Jacobian. The library estimates it. Use it when the Jacobian is hard to write.

Call: C<rosenbrock23_fd( $f, $t0, $t1, $y, $options, $work, $pivots )>. Import it with C<< use Math::RiceMath::Ode qw(rosenbrock23_fd); >>.

Inputs:

Input C<< f >>: your function for the rate of change.. Type: code reference. Unit: none.

Input C<< t0 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< t1 >>: start time and end time.. Type: number. Unit: time. Finite.

Input C<< y >>: the state.. Type: array reference of numbers. Unit: state.

Input C<< options >>: the tolerances, as for C<< solve >>.. Type: hash reference or undef. Unit: none.

Input C<< work >>: work space of at least C<< rosenbrock23_fd_work_len(n) >> values.. Type: array reference of numbers. Unit: none.

Input C<< pivots >>: room for C<< n >> whole numbers.. Type: array reference of integers. Unit: none.

Result: Stats hash; y, work and pivots change. The statistics of the run. C<< y >> holds the state at C<< t1 >>.

Errors: As for C<< rosenbrock23 >>. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $y     = [1];
    my $stats = rosenbrock23_fd( $decay, 0, 1, $y, $options, [ (0) x rosenbrock23_fd_work_len(1) ], [0] );
    printf "y=%.5f jacobians>0=%d\n", $y->[0], $stats->{jacobians} > 0 ? 1 : 0;

Output:

    y=0.36788 jacobians>0=1

Method: It builds the Jacobian with small changes of each value (C<< fd_jacobian >>) and then runs the same method as C<< rosenbrock23 >>.

Single precision: call C<< rosenbrock23_fd_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 rosenbrock23_fd_f32

Single-precision twin of L</rosenbrock23_fd>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 rosenbrock23_step

In plain words: Makes one step of the stiff method. Use it when you write your own loop for a stiff problem.

Call: C<rosenbrock23_step( $f, $jac, $t, $h, $y, $out, $work, $pivots )>. Import it with C<< use Math::RiceMath::Ode qw(rosenbrock23_step); >>.

Inputs:

Input C<< f >>: as for C<< rosenbrock23 >>.. Type: code reference. Unit: none.

Input C<< jac >>: as for C<< rosenbrock23 >>.. Type: code reference. Unit: none.

Input C<< t >>: the time at the start.. Type: number. Unit: time. Finite.

Input C<< h >>: the step size.. Type: number. Unit: time. Finite and not 0.

Input C<< y >>: the state at C<< t >>.. Type: array reference of numbers. Unit: state.

Input C<< out >>: room for the new state and then the error estimate.. Type: array reference of numbers. Unit: state. C<< 2 * n >> values.

Input C<< work >>: work space of at least C<< rosenbrock23_work_len(n) >> values.. Type: array reference of numbers. Unit: none.

Input C<< pivots >>: room for C<< n >> whole numbers.. Type: array reference of integers. Unit: none.

Result: undef; out receives state then error; work and pivots change. The new state and the error estimate in C<< out >>.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>). A matrix is singular (C<< Math::RiceMath::Ode::Error::SingularMatrix >>). C<< f >> is not finite (C<< Math::RiceMath::Ode::Error::NonFiniteValue >>). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my $jac = sub { return [ -1, 0 ] };
    my $out = [ 0, 0 ];
    rosenbrock23_step( $decay, $jac, 0, 0.01, [1], $out, [ (0) x rosenbrock23_work_len(1) ], [0] );
    printf "y=%.8f error=%.2e\n", $out->[0], abs $out->[1];

Output:

    y=0.99004979 error=4.01e-08

Method: It solves one linear system with the matrix C<< I - h J / (2 + sqrt(2)) >> and combines the results into a second order answer and an error estimate.

Single precision: call C<< rosenbrock23_step_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 rosenbrock23_step_f32

Single-precision twin of L</rosenbrock23_step>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 rosenbrock23_work_len

In plain words: Tells you how big the work space must be for C<< rosenbrock23 >> and C<< rosenbrock23_step >>.

Call: C<rosenbrock23_work_len( $n )>. Import it with C<< use Math::RiceMath::Ode qw(rosenbrock23_work_len); >>.

Inputs:

Input C<< n >>: the number of values in the state.. Type: integer. Unit: none.

Result: Work length C<< n * n + 9 * n >>. The number of values that the work space must hold.

Errors: It does not fail. A very large C<< n >> can overflow the whole number. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    print rosenbrock23_work_len(3), "\n";

Output:

    36

Method: It gives a fixed number of arrays of size C<< n >> and one matrix of size C<< n * n >>.

Single precision: call C<< rosenbrock23_work_len_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 rosenbrock23_work_len_f32

Single-precision twin of L</rosenbrock23_work_len>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 rosenbrock23_fd_work_len

In plain words: Tells you how big the work space must be for C<< rosenbrock23_fd >>.

Call: C<rosenbrock23_fd_work_len( $n )>. Import it with C<< use Math::RiceMath::Ode qw(rosenbrock23_fd_work_len); >>.

Inputs:

Input C<< n >>: the number of values in the state.. Type: integer. Unit: none.

Result: Work length for the finite-difference solver. The number of values that the work space must hold.

Errors: It does not fail. A very large C<< n >> can overflow the whole number. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    print rosenbrock23_fd_work_len(3), "\n";

Output:

    45

Method: It adds the room for the finite difference Jacobian to the work space of C<< rosenbrock23 >>.

Single precision: call C<< rosenbrock23_fd_work_len_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 rosenbrock23_fd_work_len_f32

Single-precision twin of L</rosenbrock23_fd_work_len>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 fd_jacobian

In plain words: Estimates the Jacobian of your function by small changes of each value. Use it when you cannot write the Jacobian by hand.

Call: C<fd_jacobian( $f, $t, $y, $f0, $jy, $jt, $work )>. Import it with C<< use Math::RiceMath::Ode qw(fd_jacobian); >>.

Inputs:

Input C<< f >>: your function for the rate of change.. Type: code reference. Unit: none.

Input C<< t >>: the time.. Type: number. Unit: time. Finite.

Input C<< y >>: the state at C<< t >>.. Type: array reference of numbers. Unit: state. At least one value, all finite.

Input C<< f0 >>: the value of C<< f(t, y) >>.. Type: array reference of numbers. Unit: state per time. You must compute it first.

Input C<< jy >>: room for the Jacobian, row by row.. Type: array reference of numbers. Unit: none. C<< n * n >> values.

Input C<< jt >>: room for the rate of change with time.. Type: array reference of numbers. Unit: none. C<< n >> values.

Input C<< work >>: work space of C<< 2 * n >> values.. Type: array reference of numbers. Unit: none.

Result: undef; jy and jt receive derivatives; work changes. The Jacobian in C<< jy >> and the time derivative in C<< jt >>.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>): C<< t >> is not finite, C<< y >> is empty or not finite, or C<< f0 >>, C<< jy >>, C<< jt >> or C<< work >> is too short. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $jy, $jt ) = ( [0], [0] );
    fd_jacobian( $decay, 0, [1], [-1], $jy, $jt, [ 0, 0 ] );
    printf "dfdy=%.4f dfdt=%.4f\n", $jy->[0], $jt->[0];

Output:

    dfdy=-1.0000 dfdt=0.0000

Method: It makes one small change in each value and in time and divides the change of C<< f >> by the size of the change.

Single precision: call C<< fd_jacobian_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 fd_jacobian_f32

Single-precision twin of L</fd_jacobian>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 lu_factor

In plain words: Splits a square table of numbers in two parts, so that you can solve linear equations with it fast. Use it before C<< lu_solve >>.

Call: C<lu_factor( $a, $n, $pivots )>. Import it with C<< use Math::RiceMath::Ode qw(lu_factor); >>.

Inputs:

Input C<< a >>: the matrix.. Type: array reference of numbers. Unit: matrix units. It holds the two parts when the function returns, row by row, C<< n * n >> values.

Input C<< n >>: the size of the matrix.. Type: integer. Unit: none. It holds the two parts when the function returns. At least 1.

Input C<< pivots >>: room for C<< n >> whole numbers.. Type: array reference of integers. Unit: none.

Result: undef; a and pivots change. C<< Ok >>. The matrix C<< a >> and the C<< pivots >> hold the factors.

Errors: C<< n >> is 0, or C<< a >> or C<< pivots >> is too short (C<< Math::RiceMath::Ode::Error::InvalidInput >>). A column has no usable number (C<< Math::RiceMath::Ode::Error::SingularMatrix >>, with the column). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $a, $pivots ) = ( [ 2, 1, 1, 3 ], [ 0, 0 ] );
    lu_factor( $a, 2, $pivots );
    printf "pivots=%s u11=%.4f\n", join( q{,}, @{$pivots} ), $a->[3];

Output:

    pivots=0,1 u11=2.5000

Method: It does Doolittle elimination in place and swaps rows to take the largest number of each column.

Single precision: call C<< lu_factor_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 lu_factor_f32

Single-precision twin of L</lu_factor>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 lu_solve

In plain words: Finds the unknown values C<< x >> of the equations C<< A x = b >>. Use it after C<< lu_factor >>.

Call: C<lu_solve( $a, $n, $pivots, $b )>. Import it with C<< use Math::RiceMath::Ode qw(lu_solve); >>.

Inputs:

Input C<< a >>: the factors from C<< lu_factor >>, row by row, C<< n * n >> values.. Type: array reference of numbers. Unit: matrix units.

Input C<< n >>: the size of the factors from C<< lu_factor >>.. Type: integer. Unit: none. At least 1.

Input C<< pivots >>: the pivots from C<< lu_factor >>.. Type: array reference of integers. Unit: none. Each less than C<< n >>.

Input C<< b >>: the right-hand side.. Type: array reference of numbers. Unit: matrix units. At least C<< n >> values. It holds the answer C<< x >> when the function returns.

Result: undef; b becomes the solution. The answer C<< x >> in C<< b >>.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>): C<< n >> is 0, the factors or C<< b >> are too short, or a pivot is not less than C<< n >>. A diagonal number is 0 (C<< Math::RiceMath::Ode::Error::SingularMatrix >>). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $a, $pivots ) = ( [ 2, 1, 1, 3 ], [ 0, 0 ] );
    lu_factor( $a, 2, $pivots );
    my $b = [ 1, 2 ];
    lu_solve( $a, 2, $pivots, $b );
    printf "%.4f %.4f\n", @{$b};

Output:

    0.2000 0.6000

Method: It applies the row swaps, then solves forward and then backward.

Single precision: call C<< lu_solve_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 lu_solve_f32

Single-precision twin of L</lu_solve>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 lu_solve_transpose

In plain words: Finds the unknown values C<< x >> of the equations with the matrix turned on its diagonal (C<< A^T x = b >>). Use it with the factors of C<< lu_factor >>.

Call: C<lu_solve_transpose( $a, $n, $pivots, $b )>. Import it with C<< use Math::RiceMath::Ode qw(lu_solve_transpose); >>.

Inputs:

Inputs: as for the function that it names in its text.

Result: undef; b solves the transposed system. The answer C<< x >> in C<< b >>.

Errors: As for C<< lu_solve >>. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $a, $pivots ) = ( [ 2, 1, 1, 3 ], [ 0, 0 ] );
    lu_factor( $a, 2, $pivots );
    my $b = [ 1, 2 ];
    lu_solve_transpose( $a, 2, $pivots, $b );
    printf "%.4f %.4f\n", @{$b};

Output:

    0.2000 0.6000

Method: It solves with the two parts in the reverse order and then undoes the row swaps.

Single precision: call C<< lu_solve_transpose_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 lu_solve_transpose_f32

Single-precision twin of L</lu_solve_transpose>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 lu_det

In plain words: Gives the determinant of a matrix, a number that is 0 only when the matrix has no solution for all right-hand sides. Use it after C<< lu_factor >>.

Call: C<lu_det( $a, $n, $pivots )>. Import it with C<< use Math::RiceMath::Ode qw(lu_det); >>.

Inputs:

Input C<< a >>: the factors from C<< lu_factor >>, row by row, C<< n * n >> values.. Type: array reference of numbers. Unit: matrix units.

Input C<< n >>: the size of the factors from C<< lu_factor >>.. Type: integer. Unit: none. At least 1.

Input C<< pivots >>: the pivots from C<< lu_factor >>.. Type: array reference of integers. Unit: none.

Result: Determinant from LU factors. The determinant.

Errors: C<< n >> is 0, the factors are too short or a pivot is not less than C<< n >> (C<< Math::RiceMath::Ode::Error::InvalidInput >>). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $a, $pivots ) = ( [ 2, 1, 1, 3 ], [ 0, 0 ] );
    lu_factor( $a, 2, $pivots );
    printf "det=%.4f\n", lu_det( $a, 2, $pivots );

Output:

    det=5.0000

Method: It multiplies the diagonal numbers and changes the sign for each row swap.

Single precision: call C<< lu_det_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 lu_det_f32

Single-precision twin of L</lu_det>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 matrix_norm1

In plain words: Gives the size of a matrix as the largest sum of the absolute values of one column. Use it before C<< lu_rcond1 >>.

Call: C<matrix_norm1( $a, $n )>. Import it with C<< use Math::RiceMath::Ode qw(matrix_norm1); >>.

Inputs:

Input C<< a >>: the original matrix, before C<< lu_factor >>, row by row, C<< n * n >> values.. Type: array reference of numbers. Unit: matrix units.

Input C<< n >>: the size of the original matrix, before C<< lu_factor >>.. Type: integer. Unit: none. At least 1.

Result: Matrix 1-norm before factorization. One number, the largest column sum.

Errors: C<< n >> is 0, or the storage is too short (C<< Math::RiceMath::Ode::Error::InvalidInput >>). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    printf "norm1=%.4f\n", matrix_norm1( [ 2, 1, 1, 3 ], 2 );

Output:

    norm1=4.0000

Method: It adds the absolute values in each column and takes the largest sum.

Single precision: call C<< matrix_norm1_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 matrix_norm1_f32

Single-precision twin of L</matrix_norm1>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 lu_rcond1

In plain words: Tells you how safe it is to solve with a matrix. A value near 0 means that small errors in the data can give large errors in the answer.

Call: C<lu_rcond1( $a, $n, $pivots, $anorm, $work )>. Import it with C<< use Math::RiceMath::Ode qw(lu_rcond1); >>.

Inputs:

Input C<< a >>: the factors from C<< lu_factor >>, row by row, C<< n * n >> values.. Type: array reference of numbers. Unit: matrix units.

Input C<< n >>: the size of the factors from C<< lu_factor >>.. Type: integer. Unit: none. At least 1.

Input C<< pivots >>: the pivots from C<< lu_factor >>.. Type: array reference of integers. Unit: none.

Input C<< anorm >>: the result of C<< matrix_norm1 >> for the original matrix.. Type: number. Unit: matrix units. Finite and at least 0.

Input C<< work >>: work space.. Type: array reference of numbers. Unit: none. Read the rustdoc for the size.

Result: Reciprocal condition estimate; work changes. An estimate of one divided by the condition number, between 0 and 1.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>), including C<< anorm >> that is not finite or is negative. A diagonal number is 0 (C<< Math::RiceMath::Ode::Error::SingularMatrix >>). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $a, $pivots ) = ( [ 2, 1, 1, 3 ], [ 0, 0 ] );
    my $anorm = matrix_norm1( $a, 2 );
    lu_factor( $a, 2, $pivots );
    printf "rcond=%.4f\n", lu_rcond1( $a, 2, $pivots, $anorm, [ 0, 0, 0, 0 ] );

Output:

    rcond=0.3125

Method: It estimates the size of the inverse with at most five rounds of the Hager method.

Single precision: call C<< lu_rcond1_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 lu_rcond1_f32

Single-precision twin of L</lu_rcond1>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 band_len

In plain words: Tells you how much storage a band matrix needs. A band matrix has numbers only near the main diagonal.

Call: C<band_len( $n, $kl, $ku )>. Import it with C<< use Math::RiceMath::Ode qw(band_len); >>.

Inputs:

Input C<< n >>: the size of the matrix.. Type: integer. Unit: none.

Input C<< kl >>: the number of diagonals below and above the main diagonal.. Type: integer. Unit: none.

Input C<< ku >>: the number of diagonals below and above the main diagonal.. Type: integer. Unit: none.

Result: Band storage length. The number of values of the storage.

Errors: It does not fail. A very large input can overflow the whole number. The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    print band_len( 3, 1, 1 ), "\n";

Output:

    12

Method: It multiplies C<< n >> by the width C<< 2 * kl + ku + 1 >> of the band storage.

Single precision: call C<< band_len_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 band_len_f32

Single-precision twin of L</band_len>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 band_lu_factor

In plain words: Splits a band matrix in two parts, so that you can solve equations with it fast and with little storage.

Call: C<band_lu_factor( $ab, $n, $kl, $ku, $pivots )>. Import it with C<< use Math::RiceMath::Ode qw(band_lu_factor); >>.

Inputs:

Input C<< n >>: the size of the matrix.. Type: integer. Unit: none. At least 1.

Input C<< kl >>: the number of diagonals below and above the main diagonal.. Type: integer. Unit: none.

Input C<< ku >>: the number of diagonals below and above the main diagonal.. Type: integer. Unit: none.

Input C<< ab >>: the matrix in band storage.. Type: array reference of numbers. Unit: matrix units. At least C<< band_len(n, kl, ku) >> values. It holds the factors when the function returns.

Input C<< pivots >>: room for C<< n >> whole numbers.. Type: array reference of integers. Unit: none.

Result: undef; ab and pivots change. C<< Ok >>. C<< ab >> and C<< pivots >> hold the factors.

Errors: C<< n >> is 0 or a storage is too short (C<< Math::RiceMath::Ode::Error::InvalidInput >>). A pivot is 0 (C<< Math::RiceMath::Ode::Error::SingularMatrix >>, with the column). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $ab, $pivots ) = ( [ 0, 0, 2, 1, 0, 1, 2, 1, 0, 1, 2, 0 ], [ 0, 0, 0 ] );
    band_lu_factor( $ab, 3, 1, 1, $pivots );
    printf "pivots=%s\n", join q{,}, @{$pivots};

Output:

    pivots=0,1,2

Method: It does Gaussian elimination with row swaps, inside the band.

Single precision: call C<< band_lu_factor_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 band_lu_factor_f32

Single-precision twin of L</band_lu_factor>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 band_lu_solve

In plain words: Finds the unknown values C<< x >> of C<< A x = b >> for a band matrix. Use it after C<< band_lu_factor >>.

Call: C<band_lu_solve( $ab, $n, $kl, $ku, $pivots, $b )>. Import it with C<< use Math::RiceMath::Ode qw(band_lu_solve); >>.

Inputs:

Input C<< n >>: the size of the matrix.. Type: integer. Unit: none. At least 1.

Input C<< kl >>: the number of diagonals below and above the main diagonal.. Type: integer. Unit: none.

Input C<< ku >>: the number of diagonals below and above the main diagonal.. Type: integer. Unit: none.

Input C<< ab >>: the factors of C<< band_lu_factor >>.. Type: array reference of numbers. Unit: matrix units.

Input C<< pivots >>: the pivots of C<< band_lu_factor >>.. Type: array reference of integers. Unit: none.

Input C<< b >>: the right-hand side, at least C<< n >> values.. Type: array reference of numbers. Unit: matrix units. It holds C<< x >> when the function returns.

Result: undef; b becomes the solution. The answer C<< x >> in C<< b >>.

Errors: An input is not valid (C<< Math::RiceMath::Ode::Error::InvalidInput >>): C<< n >> is 0, a storage is too short, a pivot is out of its band. A diagonal number is 0 (C<< Math::RiceMath::Ode::Error::SingularMatrix >>). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $ab, $pivots ) = ( [ 0, 0, 2, 1, 0, 1, 2, 1, 0, 1, 2, 0 ], [ 0, 0, 0 ] );
    band_lu_factor( $ab, 3, 1, 1, $pivots );
    my $b = [ 1, 2, 3 ];
    band_lu_solve( $ab, 3, 1, 1, $pivots, $b );
    printf "%.4f %.4f %.4f\n", @{$b};

Output:

    0.5000 0.0000 1.5000

Method: It applies the row swaps and solves forward and then backward inside the band.

Single precision: call C<< band_lu_solve_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 band_lu_solve_f32

Single-precision twin of L</band_lu_solve>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 band_lu_det

In plain words: Gives the determinant of a band matrix. Use it after C<< band_lu_factor >>.

Call: C<band_lu_det( $ab, $n, $kl, $ku, $pivots )>. Import it with C<< use Math::RiceMath::Ode qw(band_lu_det); >>.

Inputs:

Input C<< n >>: the size of the matrix.. Type: integer. Unit: none. At least 1.

Input C<< kl >>: the number of diagonals below and above the main diagonal.. Type: integer. Unit: none.

Input C<< ku >>: the number of diagonals below and above the main diagonal.. Type: integer. Unit: none.

Input C<< ab >>: the factors of C<< band_lu_factor >>.. Type: array reference of numbers. Unit: matrix units.

Input C<< pivots >>: the pivots of C<< band_lu_factor >>.. Type: array reference of integers. Unit: none.

Result: Determinant from band factors. The determinant.

Errors: C<< n >> is 0, a storage is too short or a pivot is out of its band (C<< Math::RiceMath::Ode::Error::InvalidInput >>). The call throws an exception object. Catch it with C<< eval >> (see Errors).

Example:


    my ( $ab, $pivots ) = ( [ 0, 0, 2, 1, 0, 1, 2, 1, 0, 1, 2, 0 ], [ 0, 0, 0 ] );
    band_lu_factor( $ab, 3, 1, 1, $pivots );
    printf "det=%.4f\n", band_lu_det( $ab, 3, 1, 1, $pivots );

Output:

    det=4.0000

Method: It multiplies the diagonal numbers and changes the sign for each row swap.

Single precision: call C<< band_lu_det_f32 >> with the same arguments. It rounds the inputs, the callback results and the outputs to single precision.

=head2 band_lu_det_f32

Single-precision twin of L</band_lu_det>. It takes the same arguments. It rounds the inputs, the callback results and the outputs to single precision.


=head1 ERRORS

A failing call throws an exception object. Catch it with C<eval>. Save C<$@> at once.
Test its class with C<isa>.

    my $ok    = eval { solve( 'rk4', $decay, 0, 1, [1], undef, $work ); 1 };
    my $error = $@;
    print $error->kind_name, "\n"
        if !$ok && ref $error && $error->isa('Math::RiceMath::Ode::Error');

The base class is C<Math::RiceMath::Ode::Error>. The subclasses are in the namespace
C<Math::RiceMath::Ode::Error::>.

=over 4

=item C<InvalidInput>

An input is not valid. The C<field> method names the first wrong input.

=item C<StepSizeTooSmall>

The step size gets too small.

=item C<TooManySteps>

The solver makes C<max_steps> steps before the end.

=item C<NonFiniteValue>

A value is not finite.

=item C<SingularMatrix>

A matrix is singular. The C<index> method gives the zero-based column.

=item C<NullPointer>

The C library got a null pointer.

=item C<Panic>

The Rust core reported a panic.

=item C<UnknownError>

The C library returned an unknown status.

=item C<LibraryNotFound>

The shared library is missing. The message lists the paths that the module tried.

=back

The methods of an error object are C<status>, C<kind>, C<kind_name>, C<position>
(the zero-based argument position, or undef), C<field>, C<reason> and C<set>.
The methods C<expected>, C<found>, C<index>, C<expected_value> and C<found_value>
return undef when they do not apply.
Turned into a string, the object gives a readable message.
A wrong number of arguments or an unknown tableau name can give a plain L<Carp> exception.
An exception thrown by your own callback keeps its value.

=head1 NUMBER TYPES AND ACCURACY

Unsuffixed functions use double precision. The C<_f32> functions round inputs,
callback results and outputs to single precision.

The C<options> argument is C<undef> for the defaults. It can also be a hash reference
with C<rtol> (1e-3), C<atol> (1e-6), C<first_step> (0, automatic), C<max_step> (infinity)
and C<max_steps> (100000). Tolerances are finite and at least 0, and they are not both 0.
The C<event_options> argument is the same hash with C<direction>:
-1 is falling, 0 is either (the default), 1 is rising.

A stats result is a hash reference with C<steps>, C<accepted>, C<rejected>,
C<evaluations> and C<jacobians>. An event result is C<{ found, t, stats }>.

Use your own units, in the same way everywhere.

The Perl tests run the same cases as the Rust tests, through the C library.
The results have the same bits as the Rust results, for C<f64> and for C<f32>.
The validation report has 44 records and 3062 test cases. The Rust results were compared
with reference values from mpmath with 70 digits, with independent formulas, and with
scipy and numpy. This is not an absolute error. It is not a promise for every problem.

=head1 SEE ALSO

L<Math::RiceMath::Ode::Error>, L<Math::RiceMath::Ode::FFI>, L<Math::RiceMath>,
L<https://github.com/ricemath/ricemath-ode/blob/HEAD/docs/perl.md>,
L<https://ricemath.com/>

=head1 SUPPORT

Report faults at L<https://github.com/ricemath/ricemath-ode/issues>.
Read this document at L<https://metacpan.org/pod/Math::RiceMath::Ode>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 COPYRIGHT AND LICENSE

Copyright (c) Kevin J. Rice. See L<https://justanyone.com>.

This software is licensed under MIT OR Apache-2.0.

=cut
