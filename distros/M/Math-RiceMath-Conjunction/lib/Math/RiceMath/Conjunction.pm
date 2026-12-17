package Math::RiceMath::Conjunction;
use strict;
use warnings;
use Exporter 'import';
use Symbol         qw(qualify_to_ref);
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::Conjunction::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my $root = File::Spec->rel2abs(__FILE__);
$root = dirname($root) for 1 .. 5;

# Discovery is separate from loading so an absent native library does not prevent import.
sub library_names {
    my ($platform) = @_;
    return qw(ricemath_conjunction_capi.dll libricemath_conjunction_capi.dll)
        if $platform eq 'MSWin32';
    return ('libricemath_conjunction_capi.dylib') if $platform eq 'darwin';
    return ('libricemath_conjunction_capi.so');
}

sub _find_library {
    my ( $names, @dirs ) = @_;
    for my $dir (@dirs) {
        next if !defined $dir || !length $dir || ref $dir;
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub _alien_library {
    my $path = eval {
        require Alien::RiceMath;
        my @paths = Alien::RiceMath->dynamic_libs;
        my ($found) = grep { defined $_ && !ref $_ && -f $_ } @paths;
        $found;
    };
    return $path;
}

sub _check_library {
    my $path = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_conjunction_capi' );
    };
    return $path if defined $path && -f $path;
    return;
}

sub library_path {
    my @names    = library_names($^O);
    my $default  = File::Spec->catfile( $root, 'target', 'release', $names[0] );
    my $override = $ENV{RICEMATH_CONJUNCTION_LIB};
    if ( defined $override && length $override ) {
        return $override if -f $override;
        return _library_missing( $override, $default, @names );
    }
    my $alien = _alien_library();
    return $alien if defined $alien;
    my $share = _find_library( \@names,
        map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Conjunction' ) }
        grep { !ref $_ } @INC );
    return $share if defined $share;
    my $checked = _check_library();
    return $checked if defined $checked;
    my $variable
        = $^O eq 'MSWin32' ? 'PATH'
        : $^O eq 'darwin'  ? 'DYLD_LIBRARY_PATH'
        :                    'LD_LIBRARY_PATH';
    my $separator = $^O eq 'MSWin32' ? qr/;/xms : qr/:/xms;
    my @dirs      = split $separator, $ENV{$variable} // q{};
    my $system = _find_library( \@names, @dirs, '/usr/local/lib', '/usr/lib', '/opt/homebrew/lib' );
    return $system if defined $system;
    my $repo = _find_library( \@names, File::Spec->catdir( $root, 'target', 'release' ) );
    return $repo if defined $repo;
    return _library_missing( $override, $default, @names );
}

sub _library_missing {
    my ( $override, $default, @names ) = @_;
    return Math::RiceMath::Conjunction::Error::LibraryNotFound->throw(
              message => 'Library not found: RICEMATH_CONJUNCTION_LIB='
            . ( $override // '(unset)' )
            . '; filenames='
            . join( q{,}, @names )
            . "; default=$default; get prebuilt C archives from "
            . 'https://github.com/ricemath/ricemath-conjunction/releases' );
}

my @functions = (
    [ principal_2d             => 'rm_conjunction_principal_2d', [qw(sxx sxy syy)], 'Principal' ],
    [ mahalanobis_2d           => 'rm_conjunction_mahalanobis_2d',           [qw(e)] ],
    [ pc_small_radius          => 'rm_conjunction_pc_small_radius',          [qw(e r)] ],
    [ pc_max_small_radius      => 'rm_conjunction_pc_max_small_radius',      [qw(e r)], 'Maximum' ],
    [ pc_orientation_bounds    => 'rm_conjunction_pc_orientation_bounds',    [qw(e r)], 'Pair' ],
    [ pc_max_major_axis        => 'rm_conjunction_pc_max_major_axis',        [qw(e r)], 'Maximum' ],
    [ pc_max_orientation_scale => 'rm_conjunction_pc_max_orientation_scale', [qw(e r)], 'Maximum' ],
    [ pc_small_radius_scaled   => 'rm_conjunction_pc_small_radius_scaled',   [qw(e r k)] ],
    [ pc_dilution_scales    => 'rm_conjunction_pc_dilution_scales', [qw(e r threshold)], 'Pair' ],
    [ pc_chan               => 'rm_conjunction_pc_chan',               [qw(e r)] ],
    [ normal_interval       => 'rm_conjunction_normal_interval',       [qw(lo hi)] ],
    [ normal_centred        => 'rm_conjunction_normal_centred',        [qw(centre half)] ],
    [ normal_upper_tail     => 'rm_conjunction_normal_upper_tail',     [qw(x)] ],
    [ normal_upper_quantile => 'rm_conjunction_normal_upper_quantile', [qw(q)] ],
    [ normal_quantile       => 'rm_conjunction_normal_quantile',       [qw(p)] ],
    [ pc_foster             => 'rm_conjunction_pc_foster',             [qw(e r)] ],
    [ apsis_gap             => 'rm_conjunction_apsis_gap',             [qw(a1 e1 a2 e2)] ],
    [ encounter_duration    => 'rm_conjunction_encounter_duration',    [qw(miss speed d)] ],
    [ ellipsoid_entry_exit  => 'rm_conjunction_ellipsoid_entry_exit',  [qw(dr dv axes)], 'Pair' ],
    [ ellipsoid_duration    => 'rm_conjunction_ellipsoid_duration',    [qw(dr dv axes)] ],
    [ pc_equal_area_square  => 'rm_conjunction_pc_equal_area_square',  [qw(e r)] ],
    [ closest_approach      => 'rm_conjunction_closest_approach',      [qw(s1 s2)], 'Approach' ],
    [ encounter_frame       => 'rm_conjunction_encounter_frame',       [qw(s1 s2)], 'Frame' ],
    [ rtn_frame             => 'rm_conjunction_rtn_frame',             [qw(s)],     'Frame' ],
    [ cov_rtn_to_inertial   => 'rm_conjunction_cov_rtn_to_inertial',   [qw(s c)],   'Cov3' ],
    [ cov_inertial_to_rtn   => 'rm_conjunction_cov_inertial_to_rtn',   [qw(s c)],   'Cov3' ],
    [   encounter_plane_rtn => 'rm_conjunction_encounter_plane_rtn',
        [qw(s1 s2 c1_rtn c2_rtn)], 'Encounter'
    ],
    [ relative_state_rtn => 'rm_conjunction_relative_state_rtn', [qw(s1 s2)],       'State' ],
    [ miss_vector_rtn    => 'rm_conjunction_miss_vector_rtn',    [qw(s1 s2)],       'Vec3' ],
    [ encounter_plane    => 'rm_conjunction_encounter_plane',    [qw(s1 s2 c1 c2)], 'Encounter' ],
);

for my $row (@functions) {
    my ( $name, $c_name, $args, $result ) = @{$row};
    for my $narrow ( 0, 1 ) {
        my $public = $name . ( $narrow ? '_f32' : q{} );
        *{ qualify_to_ref( $public, __PACKAGE__ ) }
            = Math::RiceMath::Conjunction::FFI::wrapper( $public,
            $c_name . ( $narrow ? '_f32' : q{} ),
            $args, $result, $narrow );
        push @EXPORT_OK, $public;
    }
}
1;
__END__

=encoding utf8

=head1 NAME

Math::RiceMath::Conjunction - Close-pass geometry and collision probability for two space objects

=head1 VERSION

This document describes version v0.1.2 of Math::RiceMath::Conjunction.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Conjunction qw(closest_approach encounter_plane pc_foster);

    # Positions and radii are in km, times in seconds, covariances in km squared.
    my $s1  = { r => [ 7000, 0, 0 ],   v => [ 0, 7.5,  0 ] };
    my $s2  = { r => [ 7000, 1, 0.2 ], v => [ 0, -7.4, 0 ] };
    my $cov = { xx => 1, xy => 0, xz => 0, yy => 1, yz => 0, zz => 1 };

    my $approach = closest_approach( $s1, $s2 );
    printf "closest_approach: %.12g %.12g %.12g\n", @{$approach}{qw(t miss speed)};

    my $encounter = encounter_plane( $s1, $s2, $cov, $cov );
    printf "pc_foster: %.12g\n", pc_foster( $encounter, 0.1 );

This program prints these lines:

    closest_approach: 0.0671140939597 0.2 14.9
    pc_foster: 0.00247206414296

=head1 DESCRIPTION

Two objects fly in space. Will they hit each other? This library helps you answer that question.
A close pass of two objects is a "conjunction".
You give the library the position, the speed and the size of the uncertainty of each object.
The library tells you how close they come, when they come closest, and how likely a hit is.

Math::RiceMath::Conjunction is the Perl module of the library.
It calls the verified Rust core through the C<ricemath-conjunction-capi> C shared library.
It uses L<FFI::Platypus> for the calls.
It does not redo any numerical method in Perl.
Get prebuilt binaries of the C library from
L<https://github.com/ricemath/ricemath-conjunction/releases>.
You can also set C<RICEMATH_CONJUNCTION_LIB> to the full path of the library file.

Use one unit of length and one unit of time in all inputs.
Speeds use length per time. Variances use length squared. Angles use radians.
Probabilities have no unit.

=head1 INSTALLATION

Install the prebuilt C<ricemath-conjunction-capi> shared library from
L<https://github.com/ricemath/ricemath-conjunction/releases>.
Then set C<RICEMATH_CONJUNCTION_LIB> to its full path, or put it in a system library folder.
Then install the Perl module:

    cpanm Math::RiceMath::Conjunction

The module needs Perl 5.20 or newer and L<FFI::Platypus> 2.00 or newer.
The tests use L<Test2::V0>.
The CPAN archive holds the Perl module only.
It holds no Rust core and no C library.

=head1 EXPORTS

Nothing is exported by default.
Every public function is in C<@EXPORT_OK>.
Name the functions that you need:

    use Math::RiceMath::Conjunction qw(pc_foster);

Each function has an C<_f32> twin for single precision.
The twin is also in C<@EXPORT_OK>.

=head1 FUNCTIONS

Encounter inputs C<$e> are hash references with C<xm>, C<zm>, C<sxx>, C<sxz> and C<szz>.
States are hash references with C<r> and C<v>, each a three-element array reference.
Covariances are hash references with C<xx>, C<xy>, C<xz>, C<yy>, C<yz> and C<zz>.
Results are numbers, hash references or array references.

=head2 principal_2d

Finds the longest and the shortest direction of an uncertainty in a plane, and how large the uncertainty is in each. Use it when you want to see the shape of the uncertainty.

Call: C<< principal_2d($sxx, $sxy, $syy) >> from C<< Math::RiceMath::Conjunction >>. Use C<< principal_2d_f32($sxx, $sxy, $syy) >> for single precision.

Input C<< sxx >>: Type: number. Unit: L². Variance on the first axis. Limits: Finite and at least 0.

Input C<< sxy >>: Type: number. Unit: L². Covariance of the two axes. Limits: Finite. C<< sxy² >> must not be more than C<< sxx * syy >>.

Input C<< syy >>: Type: number. Unit: L². Variance on the second axis. Limits: Finite and at least 0.

Result: Hash reference with C<< var_major >> (the larger eigenvalue, in L²), C<< var_minor >> (the smaller eigenvalue, at least 0, in L²) and C<< angle >> (direction of the long axis, in radians, above −π/2 and up to π/2).

Errors: It fails when C<< sxx >> or C<< syy >> is not finite or is less than 0, or C<< sxy >> is not finite or C<< sxy^2 >> is more than C<< sxx * syy >> (the error names the input), or a result is too large for the number type (C<< NoValue >>). Zero and singular matrices are accepted. The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $sxx = 4;
    my $sxy = 1;
    my $syy = 2;
    my $v = principal_2d($sxx, $sxy, $syy);
    printf "%.10g %.10g %.10g\n", @{$v}{qw(var_major var_minor angle)};

Output:

    4.414213562 1.585786438 0.3926990817

=head2 principal_2d_f32

Single-precision twin of L</principal_2d>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< principal_2d_f32($sxx, $sxy, $syy) >>

=head2 mahalanobis_2d

Tells you how far the miss point is from the centre, counted in units of the uncertainty. Use it to judge if a miss is big or small, given how well the positions are known.

Call: C<< mahalanobis_2d($e) >> from C<< Math::RiceMath::Conjunction >>. Use C<< mahalanobis_2d_f32($e) >> for single precision.

Input C<< e >>: Type: hash C<< {xm, zm, sxx, sxz, szz} >>. Unit: C<< xm >>, C<< zm >> in L; C<< sxx >>, C<< sxz >>, C<< szz >> in L². Miss point and covariance in the encounter plane. Limits: All fields finite. C<< sxx >> and C<< szz >> greater than 0. C<< Sxx * Szz - Sxz² >> greater than 0.

Result: Number: the distance in standard deviations, no unit.

Errors: It fails when a field of C<< e >> is not finite, C<< sxx >> or C<< szz >> is 0 or less, or the covariance is not positive definite (the error names the field, and C<< sxz >> for the determinant), or the result is not finite (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $e = { xm => 0.2, zm => 0, sxx => 2, sxz => 0, szz => 2 };
    my $v = mahalanobis_2d($e);
    printf "%.10g\n", $v;

Output:

    0.1414213562

=head2 mahalanobis_2d_f32

Single-precision twin of L</mahalanobis_2d>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< mahalanobis_2d_f32($e) >>

=head2 pc_small_radius

Gives a fast estimate of the chance of a hit when the hard body is small, compared to the uncertainty. Use it for a quick check of many conjunctions.

Call: C<< pc_small_radius($e, $r) >> from C<< Math::RiceMath::Conjunction >>. Use C<< pc_small_radius_f32($e, $r) >> for single precision.

Input C<< e >>: Type: hash C<< {xm, zm, sxx, sxz, szz} >>. Unit: C<< xm >>, C<< zm >> in L; C<< sxx >>, C<< sxz >>, C<< szz >> in L². Miss point and covariance in the encounter plane. Limits: All fields finite. C<< sxx >> and C<< szz >> greater than 0. C<< Sxx * Szz - Sxz² >> greater than 0.

Input C<< r >>: Type: number. Unit: L. Hard-body radius. Limits: Finite and greater than 0.

Result: Number: the probability of collision, no unit.

Errors: It fails when a field of C<< e >> is not finite, C<< sxx >> or C<< szz >> is 0 or less, the covariance is not positive definite (the error names C<< sxz >>), or C<< r >> is not finite and greater than 0 (the error names C<< r >>). It also fails when the result is not finite (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $e = { xm => 0.2, zm => 0, sxx => 2, sxz => 0, szz => 2 };
    my $r = 0.1;
    my $v = pc_small_radius($e, $r);
    printf "%.10g\n", $v;

Output:

    0.002475124584

=head2 pc_small_radius_f32

Single-precision twin of L</pc_small_radius>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< pc_small_radius_f32($e, $r) >>

=head2 pc_max_small_radius

Tells you the worst chance of a hit that you can get when you do not trust the size of the uncertainty. Use it to see if a conjunction is safe for every plausible uncertainty.

Call: C<< pc_max_small_radius($e, $r) >> from C<< Math::RiceMath::Conjunction >>. Use C<< pc_max_small_radius_f32($e, $r) >> for single precision.

Input C<< e >>: Type: hash C<< {xm, zm, sxx, sxz, szz} >>. Unit: C<< xm >>, C<< zm >> in L; C<< sxx >>, C<< sxz >>, C<< szz >> in L². Miss point and covariance in the encounter plane. Limits: All fields finite. C<< sxx >> and C<< szz >> greater than 0. C<< Sxx * Szz - Sxz² >> greater than 0.

Input C<< r >>: Type: number. Unit: L. Hard-body radius. Limits: Finite and greater than 0.

Result: Hash reference with C<< pc >> (the largest probability, no unit) and C<< k >> (the scale of the standard deviations where it happens, no unit).

Errors: It fails when an input is not valid (the error names the field, C<< sxz >> for the determinant, or C<< r >>), the miss is zero, or the result is not finite (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $e = { xm => 0.2, zm => 0, sxx => 2, sxz => 0, szz => 2 };
    my $r = 0.1;
    my $v = pc_max_small_radius($e, $r);
    printf "%.10g %.10g\n", @{$v}{qw(pc k)};

Output:

    0.09196986029 0.1

=head2 pc_max_small_radius_f32

Single-precision twin of L</pc_max_small_radius>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< pc_max_small_radius_f32($e, $r) >>

=head2 pc_orientation_bounds

Gives the lowest and the highest chance of a hit that you can get when the uncertainty turns in the plane and keeps its size. Use it when the direction of the uncertainty is not well known.

Call: C<< pc_orientation_bounds($e, $r) >> from C<< Math::RiceMath::Conjunction >>. Use C<< pc_orientation_bounds_f32($e, $r) >> for single precision.

Input C<< e >>: Type: hash C<< {xm, zm, sxx, sxz, szz} >>. Unit: C<< xm >>, C<< zm >> in L; C<< sxx >>, C<< sxz >>, C<< szz >> in L². Miss point and covariance in the encounter plane. Limits: All fields finite. C<< sxx >> and C<< szz >> greater than 0. C<< Sxx * Szz - Sxz² >> greater than 0.

Input C<< r >>: Type: number. Unit: L. Hard-body radius. Limits: Finite and greater than 0.

Result: Hash reference with C<< lo >> and C<< hi >>: the lowest probability (C<< lo >>) and the highest probability (C<< hi >>) over all turns of the covariance, no unit.

Errors: It fails when C<< e >> or C<< r >> is not valid (the error names the field or C<< r >>), or a value is not finite or an eigenvalue is zero (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $e = { xm => 0.2, zm => 0, sxx => 2, sxz => 0, szz => 2 };
    my $r = 0.1;
    my $v = pc_orientation_bounds($e, $r);
    printf "%.10g %.10g\n", @{$v}{qw(lo hi)};

Output:

    0.002475124584 0.002475124584

=head2 pc_orientation_bounds_f32

Single-precision twin of L</pc_orientation_bounds>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< pc_orientation_bounds_f32($e, $r) >>

=head2 pc_max_major_axis

Finds the largest chance of a hit when only the long axis of the uncertainty grows or shrinks. Use it to see the worst case for an error in the long axis.

Call: C<< pc_max_major_axis($e, $r) >> from C<< Math::RiceMath::Conjunction >>. Use C<< pc_max_major_axis_f32($e, $r) >> for single precision.

Input C<< e >>: Type: hash C<< {xm, zm, sxx, sxz, szz} >>. Unit: C<< xm >>, C<< zm >> in L; C<< sxx >>, C<< sxz >>, C<< szz >> in L². Miss point and covariance in the encounter plane. Limits: All fields finite. C<< sxx >> and C<< szz >> greater than 0. C<< Sxx * Szz - Sxz² >> greater than 0.

Input C<< r >>: Type: number. Unit: L. Hard-body radius. Limits: Finite and greater than 0.

Result: Hash reference with C<< pc >> (the largest probability, no unit) and C<< k >> (the scale of the standard deviations where it happens, no unit).

Errors: It fails when C<< e >> or C<< r >> is not valid (the error names the field or C<< r >>), or the miss distance is zero so there is no maximum (C<< NoValue >>), or the iteration does not converge (C<< NoConvergence >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $e = { xm => 0.2, zm => 0, sxx => 2, sxz => 0, szz => 2 };
    my $r = 0.1;
    my $v = pc_max_major_axis($e, $r);
    printf "%.10g %.10g\n", @{$v}{qw(pc k)};

Output:

    0.01072204856 0.1414213562

=head2 pc_max_major_axis_f32

Single-precision twin of L</pc_max_major_axis>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< pc_max_major_axis_f32($e, $r) >>

=head2 pc_max_orientation_scale

Finds the largest chance of a hit when the uncertainty can turn and can also grow or shrink. Use it for the worst case when you doubt both the direction and the size of the uncertainty.

Call: C<< pc_max_orientation_scale($e, $r) >> from C<< Math::RiceMath::Conjunction >>. Use C<< pc_max_orientation_scale_f32($e, $r) >> for single precision.

Input C<< e >>: Type: hash C<< {xm, zm, sxx, sxz, szz} >>. Unit: C<< xm >>, C<< zm >> in L; C<< sxx >>, C<< sxz >>, C<< szz >> in L². Miss point and covariance in the encounter plane. Limits: All fields finite. C<< sxx >> and C<< szz >> greater than 0. C<< Sxx * Szz - Sxz² >> greater than 0.

Input C<< r >>: Type: number. Unit: L. Hard-body radius. Limits: Finite and greater than 0.

Result: Hash reference with C<< pc >> (the largest probability, no unit) and C<< k >> (the scale of the standard deviations where it happens, no unit).

Errors: It fails when C<< e >> or C<< r >> is not valid (the error names the field or C<< r >>), or the miss distance is zero so there is no maximum (C<< NoValue >>), or the iteration does not converge (C<< NoConvergence >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $e = { xm => 0.2, zm => 0, sxx => 2, sxz => 0, szz => 2 };
    my $r = 0.1;
    my $v = pc_max_orientation_scale($e, $r);
    printf "%.10g %.10g\n", @{$v}{qw(pc k)};

Output:

    0.09196986029 0.1

=head2 pc_max_orientation_scale_f32

Single-precision twin of L</pc_max_orientation_scale>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< pc_max_orientation_scale_f32($e, $r) >>

=head2 pc_small_radius_scaled

Gives the small-radius chance of a hit when you make the standard deviations C<< k >> times larger or smaller. Use it to see how sensitive the answer is to the size of the uncertainty.

Call: C<< pc_small_radius_scaled($e, $r, $k) >> from C<< Math::RiceMath::Conjunction >>. Use C<< pc_small_radius_scaled_f32($e, $r, $k) >> for single precision.

Input C<< e >>: Type: hash C<< {xm, zm, sxx, sxz, szz} >>. Unit: C<< xm >>, C<< zm >> in L; C<< sxx >>, C<< sxz >>, C<< szz >> in L². Miss point and covariance in the encounter plane. Limits: All fields finite. C<< sxx >> and C<< szz >> greater than 0. C<< Sxx * Szz - Sxz² >> greater than 0.

Input C<< r >>: Type: number. Unit: L. Hard-body radius. Limits: Finite and greater than 0.

Input C<< k >>: Type: number. Unit: none. Scale of the standard deviations. The covariance scales by C<< k² >>. Limits: Finite and greater than 0.

Result: Number: the small-radius probability of collision for the scaled covariance, no unit.

Errors: It fails when C<< e >>, C<< r >> or C<< k >> is not valid (the error names it), or the result is not finite (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $e = { xm => 0.2, zm => 0, sxx => 2, sxz => 0, szz => 2 };
    my $r = 0.1;
    my $k = 1.5;
    my $v = pc_small_radius_scaled($e, $r, $k);
    printf "%.10g\n", $v;

Output:

    0.001106183797

=head2 pc_small_radius_scaled_f32

Single-precision twin of L</pc_small_radius_scaled>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< pc_small_radius_scaled_f32($e, $r, $k) >>

=head2 pc_dilution_scales

Finds the range of uncertainty sizes for which the chance of a hit stays above a level. The chance of a hit falls when the uncertainty is very large (dilution). Use it to see if a low probability comes from a large uncertainty.

Call: C<< pc_dilution_scales($e, $r, $threshold) >> from C<< Math::RiceMath::Conjunction >>. Use C<< pc_dilution_scales_f32($e, $r, $threshold) >> for single precision.

Input C<< e >>: Type: hash C<< {xm, zm, sxx, sxz, szz} >>. Unit: C<< xm >>, C<< zm >> in L; C<< sxx >>, C<< sxz >>, C<< szz >> in L². Miss point and covariance in the encounter plane. Limits: All fields finite. C<< sxx >> and C<< szz >> greater than 0. C<< Sxx * Szz - Sxz² >> greater than 0.

Input C<< r >>: Type: number. Unit: L. Hard-body radius. Limits: Finite and greater than 0.

Input C<< threshold >>: Type: number. Unit: none. Probability level. Limits: Finite and greater than 0. It must not be more than the largest probability.

Result: Hash reference with C<< lo >> and C<< hi >>: the lower scale (C<< lo >>) and the upper scale (C<< hi >>) of the standard deviations where the probability equals C<< threshold >>.

Errors: It fails when C<< e >>, C<< r >> or C<< threshold >> is not valid (the error names it), C<< threshold >> is more than the largest probability (C<< NoValue >>), or the iteration does not converge (C<< NoConvergence >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $e = { xm => 0.2, zm => 0, sxx => 2, sxz => 0, szz => 2 };
    my $r = 0.1;
    my $threshold = 0.001;
    my $v = pc_dilution_scales($e, $r, $threshold);
    printf "%.10g %.10g\n", @{$v}{qw(lo hi)};

Output:

    0.03641316688 1.577967013

=head2 pc_dilution_scales_f32

Single-precision twin of L</pc_dilution_scales>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< pc_dilution_scales_f32($e, $r, $threshold) >>

=head2 pc_chan

Gives the chance of a hit with a series. Use it as a second answer to compare with C<< pc_foster >>, or when the uncertainty is nearly round.

Call: C<< pc_chan($e, $r) >> from C<< Math::RiceMath::Conjunction >>. Use C<< pc_chan_f32($e, $r) >> for single precision.

Input C<< e >>: Type: hash C<< {xm, zm, sxx, sxz, szz} >>. Unit: C<< xm >>, C<< zm >> in L; C<< sxx >>, C<< sxz >>, C<< szz >> in L². Miss point and covariance in the encounter plane. Limits: All fields finite. C<< sxx >> and C<< szz >> greater than 0. C<< Sxx * Szz - Sxz² >> greater than 0.

Input C<< r >>: Type: number. Unit: L. Hard-body radius. Limits: Finite and greater than 0.

Result: Number: the probability of collision, from 0 to 1, no unit.

Errors: It fails when an input is not valid (the error names the field, C<< sxz >> for the determinant, or C<< r >>), a value is not finite (C<< NoValue >>), or the series needs more than 100000 terms or the mixture needs more than 2^20 terms (C<< NoConvergence >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $e = { xm => 0.2, zm => 0, sxx => 2, sxz => 0, szz => 2 };
    my $r = 0.1;
    my $v = pc_chan($e, $r);
    printf "%.10g\n", $v;

Output:

    0.002472064143

=head2 pc_chan_f32

Single-precision twin of L</pc_chan>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< pc_chan_f32($e, $r) >>

=head2 normal_interval

Tells you how much of a bell curve lies between two values. Use it when you need the chance that a normal random value falls in a range.

Call: C<< normal_interval($lo, $hi) >> from C<< Math::RiceMath::Conjunction >>. Use C<< normal_interval_f32($lo, $hi) >> for single precision.

Input C<< lo >>: Type: number. Unit: standard deviations. Lower bound of the interval. Limits: Not NaN. Can be C<< -Inf >>.

Input C<< hi >>: Type: number. Unit: standard deviations. Upper bound of the interval. Limits: Not NaN. Can be C<< +Inf >>. Must not be less than C<< lo >>.

Result: Number: the probability mass of the standard normal curve between C<< lo >> and C<< hi >>, from 0 to 1.

Errors: It fails when C<< lo >> or C<< hi >> is NaN, or C<< hi >> is less than C<< lo >> (the error names the input). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $lo = -1;
    my $hi = 1;
    my $v = normal_interval($lo, $hi);
    printf "%.10g\n", $v;

Output:

    0.6826894921

=head2 normal_interval_f32

Single-precision twin of L</normal_interval>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< normal_interval_f32($lo, $hi) >>

=head2 normal_centred

Tells you how much of a bell curve lies within a given distance of a centre. Use it when you know the middle and the half width of the range.

Call: C<< normal_centred($centre, $half) >> from C<< Math::RiceMath::Conjunction >>. Use C<< normal_centred_f32($centre, $half) >> for single precision.

Input C<< centre >>: Type: number. Unit: standard deviations. Centre of the interval. Limits: Finite.

Input C<< half >>: Type: number. Unit: standard deviations. Half width of the interval. Limits: At least 0.

Result: Number: the probability mass of the standard normal curve between C<< centre - half >> and C<< centre + half >>, from 0 to 1.

Errors: It fails when C<< centre >> is not finite, or C<< half >> is not finite or is less than 0 (the error names the input). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $centre = 0.5;
    my $half = 1.5;
    my $v = normal_centred($centre, $half);
    printf "%.10g\n", $v;

Output:

    0.8185946141

=head2 normal_centred_f32

Single-precision twin of L</normal_centred>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< normal_centred_f32($centre, $half) >>

=head2 normal_upper_tail

Gives the chance that a normal value is larger than C<< x >>, counted in standard deviations. Use it to turn a distance in standard deviations into a probability.

Call: C<< normal_upper_tail($x) >> from C<< Math::RiceMath::Conjunction >>. Use C<< normal_upper_tail_f32($x) >> for single precision.

Input C<< x >>: Type: number. Unit: standard deviations. Point on the standard normal curve. Limits: Not NaN.

Result: Number: the probability that a standard normal value is more than C<< x >>, from 0 to 1.

Errors: It fails when C<< x >> is NaN (the error names C<< x >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $x = 1.96;
    my $v = normal_upper_tail($x);
    printf "%.10g\n", $v;

Output:

    0.02499789515

=head2 normal_upper_tail_f32

Single-precision twin of L</normal_upper_tail>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< normal_upper_tail_f32($x) >>

=head2 normal_upper_quantile

Does the reverse of C<< NormalUpperTail >>: you give a small probability, and it gives the distance in standard deviations that has this chance of being exceeded.

Call: C<< normal_upper_quantile($q) >> from C<< Math::RiceMath::Conjunction >>. Use C<< normal_upper_quantile_f32($q) >> for single precision.

Input C<< q >>: Type: number. Unit: none. Upper-tail probability. Limits: Greater than 0 and less than 1.

Result: Number: the value C<< x >>, in standard deviations, for which the upper-tail probability is C<< q >>.

Errors: It fails when C<< q >> is not greater than 0 and less than 1 (the error names C<< q >>), or the refinement does not converge in eight steps (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $q = 0.025;
    my $v = normal_upper_quantile($q);
    printf "%.10g\n", $v;

Output:

    1.959963985

=head2 normal_upper_quantile_f32

Single-precision twin of L</normal_upper_quantile>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< normal_upper_quantile_f32($q) >>

=head2 normal_quantile

Gives the distance in standard deviations that a normal value stays below with the chance C<< p >>. Use it to find the size of a confidence interval.

Call: C<< normal_quantile($p) >> from C<< Math::RiceMath::Conjunction >>. Use C<< normal_quantile_f32($p) >> for single precision.

Input C<< p >>: Type: number. Unit: none. Cumulative probability. Limits: Greater than 0 and less than 1.

Result: Number: the value C<< x >>, in standard deviations, for which the probability of a smaller value is C<< p >>.

Errors: It fails when C<< p >> is not greater than 0 and less than 1 (the error names C<< p >>), or the refinement does not converge (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $p = 0.975;
    my $v = normal_quantile($p);
    printf "%.10g\n", $v;

Output:

    1.959963985

=head2 normal_quantile_f32

Single-precision twin of L</normal_quantile>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< normal_quantile_f32($p) >>

=head2 pc_foster

Gives the chance of a hit by adding up the uncertainty over the whole disk of the hard body. Use it when you need the most exact answer for one conjunction.

Call: C<< pc_foster($e, $r) >> from C<< Math::RiceMath::Conjunction >>. Use C<< pc_foster_f32($e, $r) >> for single precision.

Input C<< e >>: Type: hash C<< {xm, zm, sxx, sxz, szz} >>. Unit: C<< xm >>, C<< zm >> in L; C<< sxx >>, C<< sxz >>, C<< szz >> in L². Miss point and covariance in the encounter plane. Limits: All fields finite. C<< sxx >> and C<< szz >> greater than 0. C<< Sxx * Szz - Sxz² >> greater than 0.

Input C<< r >>: Type: number. Unit: L. Hard-body radius. Limits: Finite and greater than 0.

Result: Number: the probability of collision, from 0 to 1, no unit.

Errors: It fails when an input is not valid (the error names the field, C<< sxz >> for the determinant, or C<< r >>), the smaller standard deviation is zero or a value is not finite (C<< NoValue >>), or the numerical integration does not converge within 10 refinements (C<< NoConvergence >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $e = { xm => 0.2, zm => 0, sxx => 2, sxz => 0, szz => 2 };
    my $r = 0.1;
    my $v = pc_foster($e, $r);
    printf "%.10g\n", $v;

Output:

    0.002472064143

=head2 pc_foster_f32

Single-precision twin of L</pc_foster>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< pc_foster_f32($e, $r) >>

=head2 apsis_gap

Tells you if the orbits of two objects can be at the same height at all. Use it to drop pairs that can never meet, before you do more work.

Call: C<< apsis_gap($a1, $e1, $a2, $e2) >> from C<< Math::RiceMath::Conjunction >>. Use C<< apsis_gap_f32($a1, $e1, $a2, $e2) >> for single precision.

Input C<< a1 >>: Type: number. Unit: L. Semi-major axis of orbit 1. Limits: Finite and greater than 0.

Input C<< e1 >>: Type: number. Unit: none. Eccentricity of orbit 1. Limits: Finite, at least 0 and less than 1.

Input C<< a2 >>: Type: number. Unit: L. Semi-major axis of orbit 2. Limits: Finite and greater than 0.

Input C<< e2 >>: Type: number. Unit: none. Eccentricity of orbit 2. Limits: Finite, at least 0 and less than 1.

Result: Number: the signed gap between the apsis distances of the two orbits, in L.

Errors: It fails when an axis is not finite or not greater than 0, or an eccentricity is not finite, is less than 0 or is 1 or more (the error names the input), or the gap is not finite (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $a1 = 7000;
    my $e1 = 0.001;
    my $a2 = 7100;
    my $e2 = 0.002;
    my $v = apsis_gap($a1, $e1, $a2, $e2);
    printf "%.10g\n", $v;

Output:

    78.8

=head2 apsis_gap_f32

Single-precision twin of L</apsis_gap>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< apsis_gap_f32($a1, $e1, $a2, $e2) >>

=head2 encounter_duration

Tells you how long two objects stay inside a screening sphere around one of them. Use it to see how long a close pass lasts.

Call: C<< encounter_duration($miss, $speed, $d) >> from C<< Math::RiceMath::Conjunction >>. Use C<< encounter_duration_f32($miss, $speed, $d) >> for single precision.

Input C<< miss >>: Type: number. Unit: L. Miss distance. Limits: Finite and at least 0.

Input C<< speed >>: Type: number. Unit: L/t. Relative speed. Limits: Finite and greater than 0.

Input C<< d >>: Type: number. Unit: L. Radius of the screening sphere. Limits: Finite and greater than 0.

Result: Number: the time that the path stays inside the sphere, in t. It is 0 when the path does not enter the sphere.

Errors: It fails when C<< miss >> is not finite or is less than 0, or C<< speed >> or C<< d >> is not finite or not greater than 0 (the error names the input), or the result is not finite (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $miss = 0.2;
    my $speed = 14.9;
    my $d = 1;
    my $v = encounter_duration($miss, $speed, $d);
    printf "%.10g\n", $v;

Output:

    0.1315162278

=head2 encounter_duration_f32

Single-precision twin of L</encounter_duration>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< encounter_duration_f32($miss, $speed, $d) >>

=head2 ellipsoid_entry_exit

Tells when one object enters and leaves an ellipsoid (a stretched sphere) around the other object. Use it for a screening volume that is longer in one direction.

Call: C<< ellipsoid_entry_exit($dr, $dv, $axes) >> from C<< Math::RiceMath::Conjunction >>. Use C<< ellipsoid_entry_exit_f32($dr, $dv, $axes) >> for single precision.

Input C<< dr >>: Type: array of 3 numbers. Unit: L. Relative position of the two objects. Limits: All three numbers finite.

Input C<< dv >>: Type: array of 3 numbers. Unit: L/t. Relative velocity of the two objects. Limits: All three numbers finite. Not all 0.

Input C<< axes >>: Type: array of 3 numbers. Unit: L. Semi-axes of the ellipsoid. Limits: All three finite and greater than 0.

Result: Hash reference with C<< lo >> and C<< hi >>: the time of entry (C<< lo >>) and the time of exit (C<< hi >>), in t, counted from the common time.

Errors: It fails when an input is not valid (the error names it), the relative velocity is 0, or the path misses the ellipsoid (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $dr = [ -10, 0.5, 0 ];
    my $dv = [ 10, 0, 0 ];
    my $axes = [ 1, 1, 1 ];
    my $v = ellipsoid_entry_exit($dr, $dv, $axes);
    printf "%.10g %.10g\n", @{$v}{qw(lo hi)};

Output:

    0.9133974596 1.08660254

=head2 ellipsoid_entry_exit_f32

Single-precision twin of L</ellipsoid_entry_exit>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< ellipsoid_entry_exit_f32($dr, $dv, $axes) >>

=head2 ellipsoid_duration

Tells how long a moving object stays inside an ellipsoid (a stretched sphere) around the other object. Use it to see how long a screening volume is in use.

Call: C<< ellipsoid_duration($dr, $dv, $axes) >> from C<< Math::RiceMath::Conjunction >>. Use C<< ellipsoid_duration_f32($dr, $dv, $axes) >> for single precision.

Input C<< dr >>: Type: array of 3 numbers. Unit: L. Relative position of the two objects. Limits: All three numbers finite.

Input C<< dv >>: Type: array of 3 numbers. Unit: L/t. Relative velocity of the two objects. Limits: All three numbers finite. Not all 0.

Input C<< axes >>: Type: array of 3 numbers. Unit: L. Semi-axes of the ellipsoid. Limits: All three finite and greater than 0.

Result: Number: the time inside the ellipsoid, in t. It is 0 for a miss or a tangent path.

Errors: It fails when an input is not valid (the error names it), or the relative velocity is 0 (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $dr = [ -10, 0.5, 0 ];
    my $dv = [ 10, 0, 0 ];
    my $axes = [ 1, 1, 1 ];
    my $v = ellipsoid_duration($dr, $dv, $axes);
    printf "%.10g\n", $v;

Output:

    0.1732050808

=head2 ellipsoid_duration_f32

Single-precision twin of L</ellipsoid_duration>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< ellipsoid_duration_f32($dr, $dv, $axes) >>

=head2 pc_equal_area_square

Gives a quick estimate of the chance of a hit, with a square that has the same area as the hard-body disk. Use it when you need a cheap answer with a simple form.

Call: C<< pc_equal_area_square($e, $r) >> from C<< Math::RiceMath::Conjunction >>. Use C<< pc_equal_area_square_f32($e, $r) >> for single precision.

Input C<< e >>: Type: hash C<< {xm, zm, sxx, sxz, szz} >>. Unit: C<< xm >>, C<< zm >> in L; C<< sxx >>, C<< sxz >>, C<< szz >> in L². Miss point and covariance in the encounter plane. Limits: All fields finite. C<< sxx >> and C<< szz >> greater than 0. C<< Sxx * Szz - Sxz² >> greater than 0.

Input C<< r >>: Type: number. Unit: L. Hard-body radius. Limits: Finite and greater than 0.

Result: Number: the probability of collision, from 0 to 1, no unit.

Errors: It fails when an input is not valid (the error names the field, C<< sxz >> for the determinant, or C<< r >>), or the smaller standard deviation is zero or a value is not finite (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $e = { xm => 0.2, zm => 0, sxx => 2, sxz => 0, szz => 2 };
    my $r = 0.1;
    my $v = pc_equal_area_square($e, $r);
    printf "%.10g\n", $v;

Output:

    0.002471919961

=head2 pc_equal_area_square_f32

Single-precision twin of L</pc_equal_area_square>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< pc_equal_area_square_f32($e, $r) >>

=head2 closest_approach

Tells you when two objects come closest and how close they get. Use it first, to find out if a close pass is worth a deeper look. It also gives the speed of one object as seen from the other.

Call: C<< closest_approach($s1, $s2) >> from C<< Math::RiceMath::Conjunction >>. Use C<< closest_approach_f32($s1, $s2) >> for single precision.

Input C<< s1 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 1. Limits: All six numbers finite.

Input C<< s2 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 2, at the same time and in the same frame as C<< s1 >>. Limits: All six numbers finite. C<< v >> must not equal the C<< v >> of C<< s1 >>.

Result: Hash reference with C<< t >> (time of closest approach after the common time, in t; negative when the objects move apart), C<< miss >> (smallest distance, in L) and C<< speed >> (relative speed, in L/t).

Errors: It fails when a number in C<< s1 >> or C<< s2 >> is not finite (the error names C<< s1 >> or C<< s2 >>), or both velocities are equal, so there is no single closest time (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $s1 = { r => [ 7000, 0, 0 ], v => [ 0, 7.5, 0 ] };
    my $s2 = { r => [ 7000, 1, 0.2 ], v => [ 0, -7.4, 0 ] };
    my $v = closest_approach($s1, $s2);
    printf "%.10g %.10g %.10g\n", @{$v}{qw(t miss speed)};

Output:

    0.06711409396 0.2 14.9

=head2 closest_approach_f32

Single-precision twin of L</closest_approach>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< closest_approach_f32($s1, $s2) >>

=head2 encounter_frame

Gives you three axes that fit the close pass: one along the relative velocity, one along the miss direction and one at right angles to both. Use it when you must look at the pass from the side of the encounter.

Call: C<< encounter_frame($s1, $s2) >> from C<< Math::RiceMath::Conjunction >>. Use C<< encounter_frame_f32($s1, $s2) >> for single precision.

Input C<< s1 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 1. Limits: All six numbers finite.

Input C<< s2 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 2, at the same time and in the same frame as C<< s1 >>. Limits: All six numbers finite. C<< v >> must not equal the C<< v >> of C<< s1 >>.

Result: Hash reference with C<< x >> (along the miss vector), C<< y >> (along the relative velocity) and C<< z >> (C<< x >> cross C<< y >>). Each is an array reference of 3 numbers, no unit.

Errors: It fails when a number in C<< s1 >> or C<< s2 >> is not finite, both velocities are equal, or a step gives a value that is not finite (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $s1 = { r => [ 7000, 0, 0 ], v => [ 0, 7.5, 0 ] };
    my $s2 = { r => [ 7000, 1, 0.2 ], v => [ 0, -7.4, 0 ] };
    my $v = encounter_frame($s1, $s2);
    printf "%.10g %.10g %.10g\n", @{$v->{x}};
    printf "%.10g %.10g %.10g\n", @{$v->{y}};
    printf "%.10g %.10g %.10g\n", @{$v->{z}};

Output:

    0 0 1
    0 -1 0
    1 0 -0

=head2 encounter_frame_f32

Single-precision twin of L</encounter_frame>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< encounter_frame_f32($s1, $s2) >>

=head2 rtn_frame

Gives you three axes that move with one object: one points away from the centre of the planet, one points along the track, and one is at right angles to the orbit plane. Use it to read an uncertainty in the terms that operators know: radial, transverse and normal (RTN).

Call: C<< rtn_frame($s) >> from C<< Math::RiceMath::Conjunction >>. Use C<< rtn_frame_f32($s) >> for single precision.

Input C<< s >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of one object. Limits: All six numbers finite. The position and the velocity must not be parallel.

Result: Hash reference with C<< x >> (radial), C<< y >> (transverse) and C<< z >> (normal). Each is an array reference of 3 numbers, no unit.

Errors: It fails when C<< s >> has a number that is not finite (the error names C<< s >>), or the position or the angular momentum is zero (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $s = { r => [ 7000, 0, 0 ], v => [ 0, 7.5, 0 ] };
    my $v = rtn_frame($s);
    printf "%.10g %.10g %.10g\n", @{$v->{x}};
    printf "%.10g %.10g %.10g\n", @{$v->{y}};
    printf "%.10g %.10g %.10g\n", @{$v->{z}};

Output:

    1 0 0
    0 1 0
    0 0 1

=head2 rtn_frame_f32

Single-precision twin of L</rtn_frame>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< rtn_frame_f32($s) >>

=head2 cov_rtn_to_inertial

Turns an uncertainty that is given on the radial, transverse and normal axes of one object into the fixed (inertial) axes. Use it when a covariance comes in RTN form and the rest of your data is inertial.

Call: C<< cov_rtn_to_inertial($s, $c) >> from C<< Math::RiceMath::Conjunction >>. Use C<< cov_rtn_to_inertial_f32($s, $c) >> for single precision.

Input C<< s >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of one object. Limits: All six numbers finite. The position and the velocity must not be parallel.

Input C<< c >>: Type: hash C<< {xx, xy, xz, yy, yz, zz} >>. Unit: L². Position covariance of the object, on the axes that the function names. Limits: All parts finite. The diagonal is at least 0.

Result: Hash reference with C<< xx >>, C<< xy >>, C<< xz >>, C<< yy >>, C<< yz >> and C<< zz >>, in L².

Errors: It fails when C<< s >> or C<< c >> is not valid (the error names it; C<< c >> needs finite entries and variances of at least 0), or the frame of C<< s >> has no value (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $s = { r => [ 7000, 0, 0 ], v => [ 0, 7.5, 0 ] };
    my $c = { xx => 1, xy => 0.1, xz => 0, yy => 2, yz => 0, zz => 3 };
    my $v = cov_rtn_to_inertial($s, $c);
    printf "%.10g %.10g %.10g %.10g %.10g %.10g\n", @{$v}{qw(xx xy xz yy yz zz)};

Output:

    1 0.1 0 2 0 3

=head2 cov_rtn_to_inertial_f32

Single-precision twin of L</cov_rtn_to_inertial>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< cov_rtn_to_inertial_f32($s, $c) >>

=head2 cov_inertial_to_rtn

Turns an uncertainty in the fixed (inertial) axes into the radial, transverse and normal axes of one object. Use it to compare your covariance with a report in RTN form.

Call: C<< cov_inertial_to_rtn($s, $c) >> from C<< Math::RiceMath::Conjunction >>. Use C<< cov_inertial_to_rtn_f32($s, $c) >> for single precision.

Input C<< s >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of one object. Limits: All six numbers finite. The position and the velocity must not be parallel.

Input C<< c >>: Type: hash C<< {xx, xy, xz, yy, yz, zz} >>. Unit: L². Position covariance of the object, on the axes that the function names. Limits: All parts finite. The diagonal is at least 0.

Result: Hash reference with C<< xx >>, C<< xy >>, C<< xz >>, C<< yy >>, C<< yz >> and C<< zz >>, in L².

Errors: It fails when C<< s >> or C<< c >> is not valid (the error names it; C<< c >> needs finite entries and variances of at least 0), or the frame of C<< s >> has no value (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $s = { r => [ 7000, 0, 0 ], v => [ 0, 7.5, 0 ] };
    my $c = { xx => 1, xy => 0.1, xz => 0, yy => 2, yz => 0, zz => 3 };
    my $v = cov_inertial_to_rtn($s, $c);
    printf "%.10g %.10g %.10g %.10g %.10g %.10g\n", @{$v}{qw(xx xy xz yy yz zz)};

Output:

    1 0.1 0 2 0 3

=head2 cov_inertial_to_rtn_f32

Single-precision twin of L</cov_inertial_to_rtn>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< cov_inertial_to_rtn_f32($s, $c) >>

=head2 encounter_plane_rtn

Does the same work as C<< EncounterPlane >>, but the two covariances are given on the radial, transverse and normal axes of each object. Use it when your data come from RTN reports.

Call: C<< encounter_plane_rtn($s1, $s2, $c1_rtn, $c2_rtn) >> from C<< Math::RiceMath::Conjunction >>. Use C<< encounter_plane_rtn_f32($s1, $s2, $c1_rtn, $c2_rtn) >> for single precision.

Input C<< s1 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 1. Limits: All six numbers finite.

Input C<< s2 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 2, at the same time and in the same frame as C<< s1 >>. Limits: All six numbers finite. C<< v >> must not equal the C<< v >> of C<< s1 >>.

Input C<< c1_rtn >>: Type: hash C<< {xx, xy, xz, yy, yz, zz} >>. Unit: L². Position covariance of object 1 on the RTN axes of its own state. Limits: All parts finite. The diagonal is at least 0.

Input C<< c2_rtn >>: Type: hash C<< {xx, xy, xz, yy, yz, zz} >>. Unit: L². Position covariance of object 2 on the RTN axes of its own state. Limits: All parts finite. The diagonal is at least 0.

Result: Hash reference with C<< xm >>, C<< zm >> (the miss point, in L) and C<< sxx >>, C<< sxz >>, C<< szz >> (the covariance in the encounter plane, in L²).

Errors: It fails when a state or a covariance is not valid (the error names it), both velocities are equal, or a result is not finite (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $s1 = { r => [ 7000, 0, 0 ], v => [ 0, 7.5, 0 ] };
    my $s2 = { r => [ 7000, 1, 0.2 ], v => [ 0, -7.4, 0 ] };
    my $c1_rtn = { xx => 1, xy => 0, xz => 0, yy => 1, yz => 0, zz => 1 };
    my $c2_rtn = { xx => 1, xy => 0, xz => 0, yy => 1, yz => 0, zz => 1 };
    my $v = encounter_plane_rtn($s1, $s2, $c1_rtn, $c2_rtn);
    printf "%.10g %.10g %.10g %.10g %.10g\n", @{$v}{qw(xm zm sxx sxz szz)};

Output:

    0.2 0 2 -3.388131789e-21 2

=head2 encounter_plane_rtn_f32

Single-precision twin of L</encounter_plane_rtn>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< encounter_plane_rtn_f32($s1, $s2, $c1_rtn, $c2_rtn) >>

=head2 relative_state_rtn

Shows where object 2 is, and how it moves, as seen from object 1 on the radial, transverse and normal axes. Use it to see on which side an object passes.

Call: C<< relative_state_rtn($s1, $s2) >> from C<< Math::RiceMath::Conjunction >>. Use C<< relative_state_rtn_f32($s1, $s2) >> for single precision.

Input C<< s1 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 1. Limits: All six numbers finite.

Input C<< s2 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 2, at the same time and in the same frame as C<< s1 >>. Limits: All six numbers finite. C<< v >> must not equal the C<< v >> of C<< s1 >>.

Result: Hash reference with C<< r >> (position of object 2 relative to object 1, in L) and C<< v >> (relative velocity, in L/t), both on the RTN axes of C<< s1 >>. Each is an array reference of 3 numbers.

Errors: It fails when C<< s1 >> or C<< s2 >> is not valid (the error names it), or the frame has no value (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $s1 = { r => [ 7000, 0, 0 ], v => [ 0, 7.5, 0 ] };
    my $s2 = { r => [ 7000, 1, 0.2 ], v => [ 0, -7.4, 0 ] };
    my $v = relative_state_rtn($s1, $s2);
    printf "%.10g %.10g %.10g\n", @{$v->{r}};
    printf "%.10g %.10g %.10g\n", @{$v->{v}};

Output:

    0 1 0.2
    0 -14.9 0

=head2 relative_state_rtn_f32

Single-precision twin of L</relative_state_rtn>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< relative_state_rtn_f32($s1, $s2) >>

=head2 miss_vector_rtn

Gives the vector from object 1 to object 2 at the moment of closest approach, on the radial, transverse and normal axes of object 1. Use it to see in which direction a miss happens.

Call: C<< miss_vector_rtn($s1, $s2) >> from C<< Math::RiceMath::Conjunction >>. Use C<< miss_vector_rtn_f32($s1, $s2) >> for single precision.

Input C<< s1 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 1. Limits: All six numbers finite.

Input C<< s2 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 2, at the same time and in the same frame as C<< s1 >>. Limits: All six numbers finite. C<< v >> must not equal the C<< v >> of C<< s1 >>.

Result: Array reference of 3 numbers: the vector from object 1 to object 2 at the closest approach, on the RTN axes of C<< s1 >>, in L.

Errors: It fails when C<< s1 >> or C<< s2 >> is not valid (the error names it), both velocities are equal, or the frame has no value (C<< NoValue >>). The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $s1 = { r => [ 7000, 0, 0 ], v => [ 0, 7.5, 0 ] };
    my $s2 = { r => [ 7000, 1, 0.2 ], v => [ 0, -7.4, 0 ] };
    my $v = miss_vector_rtn($s1, $s2);
    printf "%.10g %.10g %.10g\n", @{$v};

Output:

    0 0 0.2

=head2 miss_vector_rtn_f32

Single-precision twin of L</miss_vector_rtn>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< miss_vector_rtn_f32($s1, $s2) >>

=head2 encounter_plane

Turns the states and the uncertainties of two objects into the flat picture that the probability functions need. Use it before any C<< pc_ >> function when you start with raw states and 3 x 3 covariances.

Call: C<< encounter_plane($s1, $s2, $c1, $c2) >> from C<< Math::RiceMath::Conjunction >>. Use C<< encounter_plane_f32($s1, $s2, $c1, $c2) >> for single precision.

Input C<< s1 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 1. Limits: All six numbers finite.

Input C<< s2 >>: Type: hash C<< {r, v} >>. Unit: C<< r >> in L, C<< v >> in L/t. Position and velocity of object 2, at the same time and in the same frame as C<< s1 >>. Limits: All six numbers finite. C<< v >> must not equal the C<< v >> of C<< s1 >>.

Input C<< c1 >>: Type: hash C<< {xx, xy, xz, yy, yz, zz} >>. Unit: L². Position covariance of object 1, in the frame of its state. Limits: All parts finite. The diagonal is at least 0.

Input C<< c2 >>: Type: hash C<< {xx, xy, xz, yy, yz, zz} >>. Unit: L². Position covariance of object 2, in the frame of its state. Limits: All parts finite. The diagonal is at least 0.

Result: Hash reference with C<< xm >>, C<< zm >> (the miss point, in L) and C<< sxx >>, C<< sxz >>, C<< szz >> (the covariance in the encounter plane, in L²).

Errors: It fails when a state or a covariance is not valid (the error names C<< s1 >>, C<< s2 >>, C<< c1 >> or C<< c2 >>), both velocities are equal, or a result is not finite (C<< NoValue >>). A covariance of zero is accepted here, but the probability functions then reject the result. The exception is an object of a subclass of C<< Math::RiceMath::Conjunction::Error >> (see L</ERRORS>).

Example:

    my $s1 = { r => [ 7000, 0, 0 ], v => [ 0, 7.5, 0 ] };
    my $s2 = { r => [ 7000, 1, 0.2 ], v => [ 0, -7.4, 0 ] };
    my $c1 = { xx => 1, xy => 0, xz => 0, yy => 1, yz => 0, zz => 1 };
    my $c2 = { xx => 1, xy => 0, xz => 0, yy => 1, yz => 0, zz => 1 };
    my $v = encounter_plane($s1, $s2, $c1, $c2);
    printf "%.10g %.10g %.10g %.10g %.10g\n", @{$v}{qw(xm zm sxx sxz szz)};

Output:

    0.2 0 2 0 2

=head2 encounter_plane_f32

Single-precision twin of L</encounter_plane>. It takes the same inputs, returns the same result shape and throws the same errors. It rounds the inputs to single precision and computes in single precision.

Call: C<< encounter_plane_f32($s1, $s2, $c1, $c2) >>

=head1 ERRORS

A failed call throws an object.
Its class is a subclass of L<Math::RiceMath::Conjunction::Error>.
Catch it with C<eval>, save C<$@> at once, and test it with C<isa>:

    my $ok  = eval { pc_foster( $e, 0 ); 1 };
    my $err = $@;
    if ( !$ok && ref $err && $err->isa('Math::RiceMath::Conjunction::Error::InvalidInput') ) {
        print 'input ', $err->field, ': ', $err->reason, "\n";
    }

The classes are under C<Math::RiceMath::Conjunction::Error::>:

=over 4

=item C<InvalidInput>

An input is wrong. The C<field> method names it.

=item C<NoValue>

The inputs are valid, but the answer is not a finite number.

=item C<NoConvergence>

An iteration did not finish.

=item C<NullPointer>, C<Panic>, C<UnknownError>

A fault in the C library or the binding.

=item C<LibraryNotFound>

The C library file is missing.
The message gives the default path and the override path.
The module throws it when it loads the library.

=back

The error object has these methods:

=over 4

=item C<status>

The full status number of the C library.

=item C<kind>

The low byte of the status.

=item C<kind_name>

The name of the kind, for example C<invalid_input>.

=item C<field>

The name of the input that failed.

=item C<reason>

The text of the cause.

=item C<position>

The zero-based position of the argument, or C<undef>.

=item C<expected>, C<found>, C<index>, C<expected_value>, C<found_value>

A value, or C<undef> when the C library gives none.

=back

The object turns into a readable message when you print it.
Each call keeps its own error detail.
A wrong number of arguments or a malformed input can throw an ordinary Perl exception.

Set C<RICEMATH_CONJUNCTION_LIB> to select a native library.
A missing explicit path throws C<LibraryNotFound> at once.
Otherwise the loader checks optional C<Alien::RiceMath>,
installed C<auto/share/dist/Math-RiceMath-Conjunction> folders,
optional C<FFI::CheckLib>, the platform library path, standard library folders,
and the repository release folder, in that order.
Optional helpers are not required.
Linux uses C<.so>, macOS uses C<.dylib>, and Windows uses C<.dll>.
Get prebuilt C archives from
L<https://github.com/ricemath/ricemath-conjunction/releases>.

=head1 NUMBER TYPES AND ACCURACY

All numbers are Perl numbers.
The unsuffixed functions use C<f64> (double precision).
The C<_f32> functions round the inputs to single precision, compute in single precision
and give Perl numbers.

Input shapes:

=over 4

=item C<s>, C<s1>, C<s2>

State hashes with C<r> and C<v>, each a three-element array reference.

=item C<c>, C<c1>, C<c2>, C<c1_rtn>, C<c2_rtn>

Covariance hashes with C<xx>, C<xy>, C<xz>, C<yy>, C<yz>, C<zz>.
RTN covariances use the radial, transverse and normal axes of their own state.

=item C<e>

Encounter hash with C<xm>, C<zm>, C<sxx>, C<sxz>, C<szz> (offsets and plane covariance).

=item C<dr>, C<dv>, C<axes>

Three-element array references. Ellipsoid axes must be positive.

=back

Other inputs are scalar numbers.
Collision radii C<r> and scales C<k> must be positive.
Normal bounds may be infinite.
C<normal_centred> needs a finite centre and a half width of at least 0.

The library was compared with 1500 reference values.
Independent software made them: mpmath at 60 digits, and numpy and scipy.
The largest error is 0.81 times C<EPSILON * scale>.
C<EPSILON> is the size of one rounding step of the number type.
C<scale> grows when the input is hard to compute.
This is not a relative error and not a count of last digits.

The Perl module calls the C library, and the C library calls the Rust code.
Perl results have the same bits as Rust results.
The Perl tests check this on the reference cases.
These checks cover the cases that were tested.
They are not an error bound for every input.

=head1 SEE ALSO

L<Math::RiceMath::Conjunction::Error>, L<Math::RiceMath::Conjunction::FFI>,
L<Math::RiceMath>, L<FFI::Platypus>.

L<https://github.com/ricemath/ricemath-conjunction/blob/HEAD/docs/perl.md>

L<https://ricemath.com/>

=head1 SUPPORT

Report a fault or ask a question on the issues page:
L<https://github.com/ricemath/ricemath-conjunction/issues>.

Read this documentation online at
L<https://metacpan.org/pod/Math::RiceMath::Conjunction>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) Kevin J. Rice. All rights reserved.

This software is licensed under MIT OR Apache-2.0.

L<https://justanyone.com>

=cut
