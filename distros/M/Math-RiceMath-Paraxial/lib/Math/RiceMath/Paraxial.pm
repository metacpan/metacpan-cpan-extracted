package Math::RiceMath::Paraxial;
use 5.020;
use strict;
use warnings;
use Symbol         qw(qualify_to_ref);
use Exporter       qw(import);
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::Paraxial::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;

# Discovery is lazy: importing the Perl API does not require a native library.
sub library_names {
    my ($platform) = @_;
    return qw(ricemath_paraxial_capi.dll libricemath_paraxial_capi.dll)
        if $platform eq 'MSWin32';
    return ('libricemath_paraxial_capi.dylib') if $platform eq 'darwin';
    return ('libricemath_paraxial_capi.so');
}

sub first_library {
    my (@paths) = @_;
    for my $path (@paths) {
        return File::Spec->rel2abs($path) if defined $path && -f $path;
    }
    return;
}

sub library_in {
    my (@directories) = @_;
    for my $directory (@directories) {
        my $found
            = first_library( map { File::Spec->catfile( $directory, $_ ) } library_names($^O) );
        return $found if defined $found;
    }
    return;
}

sub library_missing {
    my ($selected) = @_;
    my $names      = join ', ', library_names($^O);
    Math::RiceMath::Paraxial::Error::LibraryNotFound->throw(
        {         reason => "Cannot load RICEMATH_PARAXIAL_LIB="
                . ( $selected // q{} )
                . "; expected $names in installed library paths or target/release. "
                . 'Get a C archive at https://github.com/ricemath/ricemath-paraxial/releases'
        }
    );
    return;
}

sub alien_library {
    my $found = eval {
        require Alien::RiceMath;
        first_library( Alien::RiceMath->dynamic_libs );
    };
    return $found;
}

sub checklib_library {
    my $found = eval {
        require FFI::CheckLib;
        first_library( FFI::CheckLib::find_lib( lib => 'ricemath_paraxial_capi' ) );
    };
    return $found;
}

sub find_library {
    my $override = $ENV{RICEMATH_PARAXIAL_LIB};
    if ( defined $override && length $override ) {
        return first_library($override) // library_missing($override);
    }
    my $alien = alien_library();
    return $alien if defined $alien;
    my $share = library_in(
        map  { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Paraxial) ) }
        grep { !ref } @INC
    );
    return $share if defined $share;
    my $checked = checklib_library();
    return $checked if defined $checked;
    my @variables   = $^O eq 'MSWin32' ? ('PATH') : qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    my $separator   = $^O eq 'MSWin32' ? qr/;/xms : qr/:/xms;
    my @directories = map { split $separator, $ENV{$_} // q{} } @variables;
    my $system
        = library_in( grep {length} @directories, qw(/usr/local/lib /usr/lib /opt/homebrew/lib) );
    return $system if defined $system;
    my $root = dirname( abs_path(__FILE__) // __FILE__ );
    $root = dirname($root) for 1 .. 4;
    return library_in( File::Spec->catdir( $root, qw(target release) ) ) // library_missing();
}

for my $row (@Math::RiceMath::Paraxial::FFI::TABLE) {
    for my $suffix ( '', '_f32' ) {
        my $name = $row->[0] . $suffix;
        *{ qualify_to_ref( $name, __PACKAGE__ ) }
            = Math::RiceMath::Paraxial::FFI::binding( $row, $suffix );
        push @EXPORT_OK, $name;
    }
}
1;
__END__

=head1 NAME

Math::RiceMath::Paraxial - Paraxial ray matrices, Gaussian beams, cavities, lenses and Seidel sums from a verified Rust core

=head1 VERSION

This document describes version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Paraxial qw(propagation rayleigh_range thin_lens);

    # A gap of 0.5 length units: prints "a=1 b=0.5 c=0 d=1".
    my $gap = propagation(0.5);
    printf "a=%g b=%g c=%g d=%g\n", @{$gap}{qw(a b c d)};

    # Waist radius 0.001, wavelength 1e-06, index 1: prints 3.1415926535897936.
    my $range = rayleigh_range( 0.001, 1e-06, 1 );
    printf "rayleigh_range=%.17g\n", $range;

    # A thin lens of focal length 0.1: the c element is -10.
    my $lens = thin_lens(0.1);
    printf "thin_lens c=%g\n", $lens->{c};

=head1 DESCRIPTION

This module calculates paraxial optics. It gives ray transfer matrices,
Gaussian beam values, cavity values, lens values, cardinal points and Seidel
aberration sums. Each function has a single precision twin with the suffix
C<_f32>.

The module has no calculation code of its own. It calls the verified Rust
core through the C<ricemath-paraxial-capi> C shared library. It uses
L<FFI::Platypus> for the calls. Get the prebuilt library from
L<https://github.com/ricemath/ricemath-paraxial/releases>. Or set
C<RICEMATH_PARAXIAL_LIB> to the path of the library file.

=head1 INSTALLATION

Install the prebuilt C<ricemath-paraxial-capi> shared library from
L<https://github.com/ricemath/ricemath-paraxial/releases>. Or set
C<RICEMATH_PARAXIAL_LIB> to the path of the library file. Then run:

    cpanm Math::RiceMath::Paraxial

The module needs Perl 5.20 or newer and L<FFI::Platypus> 2.00 or newer.

=head1 EXPORTS

The module exports nothing by default. All functions are in C<@EXPORT_OK>.
Import the functions that you need by name:

    use Math::RiceMath::Paraxial qw(rayleigh_range thin_lens);

=head1 FUNCTIONS

Arguments are positional. A function with the suffix C<_f32> uses binary32.
Lengths share one unit, angles are in radians and curvature is inverse
radius. Structures use C-named hash fields. Paired outputs use array
references.

Matrix inputs and outputs use the keys C<a>, C<b>, C<c> and C<d>. Rays use
C<height> and C<slope>. C<thin_lens_image> returns C<distance> and
C<magnification>. Seidel sums use C<spherical>, C<coma>, C<astigmatism>,
C<petzval> and C<distortion>. The same hash keys apply to every C<_f32>
twin.

C<compose(second, first)> applies C<first> before C<second>.
C<system_matrix(elements)> takes an array reference in light-travel order.
An empty array returns the identity. More than 64 elements throw
C<InvalidInput> with field C<elements_len>. No input hash is modified.

C<achromat_powers>, C<matrix_power> and C<system_seidel> (and their C<_f32>
twins) are not available. The C library does not export them.

=head2 propagation

Gives the matrix for light that travels through free space. Use it for the gap between two parts of your system.

Call: C<< propagation($distance) >>. Single precision: C<propagation_f32> with the same arguments.

Inputs:

C<distance>: Type: number. Unit: length. length of the gap, in your length unit. Limits: Any finite number. A negative number moves the ray backward.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Errors:

C<InvalidInput>: it fails when C<distance> is NaN (not a number) or infinite. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(propagation);

    my $result = propagation(0.5);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

Printed result:

    a: 1
    b: 0.5
    c: 0
    d: 1

Method: The height grows by the slope times the distance, and the slope stays the same.

=head2 propagation_f32

This is the single precision twin of C<propagation>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<propagation>.

Call: C<< propagation_f32($distance) >>.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Example:

    use Math::RiceMath::Paraxial qw(propagation_f32);

    my $result = propagation_f32(0.5);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

See L</propagation> for the full input table.

=head2 thin_lens

Gives the matrix for a thin lens. Use it when the lens is so thin that its thickness does not matter.

Call: C<< thin_lens($focal_length) >>. Single precision: C<thin_lens_f32> with the same arguments.

Inputs:

C<focal_length>: Type: number. Unit: length. focal length, in your length unit. Limits: Any finite number except 0. A negative number is a diverging lens.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Errors:

C<InvalidInput>: it fails when C<focal_length> is 0, NaN or infinite. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(thin_lens);

    my $result = thin_lens(0.1);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

Printed result:

    a: 1
    b: 0
    c: -10
    d: 1

Method: The height stays the same and the slope changes by minus the height divided by the focal length.

=head2 thin_lens_f32

This is the single precision twin of C<thin_lens>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<thin_lens>.

Call: C<< thin_lens_f32($focal_length) >>.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Example:

    use Math::RiceMath::Paraxial qw(thin_lens_f32);

    my $result = thin_lens_f32(0.1);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

See L</thin_lens> for the full input table.

=head2 curved_mirror

Gives the matrix for a curved mirror, drawn as if the light goes straight on. Use it for one mirror in a system.

Call: C<< curved_mirror($curvature) >>. Single precision: C<curved_mirror_f32> with the same arguments.

Inputs:

C<curvature>: Type: number. Unit: 1 / length. one divided by the mirror radius, in 1 per your length unit. Limits: Any finite number. 0 is a flat mirror.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Errors:

C<InvalidInput>: it fails when C<curvature> is NaN or infinite. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(curved_mirror);

    my $result = curved_mirror(0.5);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

Printed result:

    a: 1
    b: 0
    c: -1
    d: 1

Method: The slope changes by minus two times the curvature times the height.

=head2 curved_mirror_f32

This is the single precision twin of C<curved_mirror>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<curved_mirror>.

Call: C<< curved_mirror_f32($curvature) >>.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Example:

    use Math::RiceMath::Paraxial qw(curved_mirror_f32);

    my $result = curved_mirror_f32(0.5);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

See L</curved_mirror> for the full input table.

=head2 curved_interface

Gives the matrix for one curved surface between two materials. Use it for one face of a lens.

Call: C<< curved_interface($curvature, $index_before, $index_after) >>. Single precision: C<curved_interface_f32> with the same arguments.

Inputs:

C<curvature>: Type: number. Unit: 1 / length. one divided by the radius, in 1 per your length unit. Limits: Any finite number. 0 is flat.

C<index_before>: Type: number. Unit: none. refractive index in front of the surface, above 0. Limits: none

C<index_after>: Type: number. Unit: none. refractive index behind the surface, above 0. Limits: none

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Errors:

C<InvalidInput>: it fails when C<curvature> is not finite, or an index is not finite or is not above 0. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(curved_interface);

    my $result = curved_interface(0.02, 1, 1.5);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

Printed result:

    a: 1
    b: 0
    c: -0.0066666666666666671
    d: 0.66666666666666663

Method: Snell's law for small angles gives a slope change from the curvature and the two indices.

=head2 curved_interface_f32

This is the single precision twin of C<curved_interface>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<curved_interface>.

Call: C<< curved_interface_f32($curvature, $index_before, $index_after) >>.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Example:

    use Math::RiceMath::Paraxial qw(curved_interface_f32);

    my $result = curved_interface_f32(0.02, 1, 1.5);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

See L</curved_interface> for the full input table.

=head2 compose

Joins two matrices into one. Use it when you know two parts of a system and you want one matrix for both.

Call: C<< compose($second, $first) >>. Single precision: C<compose_f32> with the same arguments.

Inputs:

C<second>: Type: Matrix (hash reference). Unit: none. the matrix of the part that light meets second. Limits: none

C<first>: Type: Matrix (hash reference). Unit: none. the matrix of the part that light meets first. Limits: All elements are finite.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Errors:

C<InvalidInput>: it fails when an element is not finite, or the result is too large for the number type. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(compose);

    my $result = compose({ a => 1, b => 0, c => -10, d => 1 }, { a => 1, b => 0.2, c => 0, d => 1 });
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

Printed result:

    a: 1
    b: 0.20000000000000001
    c: -10
    d: -1

Method: The two matrices are multiplied, with C<second> on the left.

=head2 compose_f32

This is the single precision twin of C<compose>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<compose>.

Call: C<< compose_f32($second, $first) >>.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Example:

    use Math::RiceMath::Paraxial qw(compose_f32);

    my $result = compose_f32({ a => 1, b => 0, c => -10, d => 1 }, { a => 1, b => 0.2, c => 0, d => 1 });
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

See L</compose> for the full input table.

=head2 grin_medium

Gives the matrix for a glass whose index changes with the distance from the axis, such as a graded-index rod. Use it to follow light through such a rod.

Call: C<< grin_medium($length, $gradient) >>. Single precision: C<grin_medium_f32> with the same arguments.

Inputs:

C<length>: Type: number. Unit: length. length of the rod, in your length unit. Limits: Finite.

C<gradient>: Type: number. Unit: 1 / length. strength of the index change, in 1 per your length unit. Limits: Finite.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Errors:

C<InvalidInput>: it fails when an input is not finite, or the result is too large for the number type. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(grin_medium);

    my $result = grin_medium(0.05, 10);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

Printed result:

    a: 0.87758256189037276
    b: 0.047942553860420303
    c: -4.7942553860420301
    d: 0.87758256189037276

Method: The ray path in the rod is a sine wave, and the matrix holds sine and cosine terms of the gradient times the length.

=head2 grin_medium_f32

This is the single precision twin of C<grin_medium>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<grin_medium>.

Call: C<< grin_medium_f32($length, $gradient) >>.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Example:

    use Math::RiceMath::Paraxial qw(grin_medium_f32);

    my $result = grin_medium_f32(0.05, 10);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

See L</grin_medium> for the full input table.

=head2 system_matrix

Joins a list of parts into one matrix. Use it for a whole system, such as a lens and a gap.

Call: C<< system_matrix($elements) >>. Single precision: C<system_matrix_f32> with the same arguments.

Inputs:

C<elements>: Type: array reference of Matrix. Unit: none. a list of matrices in the order that the light meets them. Limits: Each element is finite.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Errors:

C<InvalidInput>: it fails when an element is not finite, or a product is too large for the number type. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(system_matrix);

    my $result = system_matrix([ { a => 1, b => 0.2, c => 0, d => 1 }, { a => 1, b => 0, c => -10, d => 1 } ]);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

Printed result:

    a: 1
    b: 0.20000000000000001
    c: -10
    d: -1

Method: The matrices are multiplied in order, with the first part on the right.

=head2 system_matrix_f32

This is the single precision twin of C<system_matrix>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<system_matrix>.

Call: C<< system_matrix_f32($elements) >>.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Example:

    use Math::RiceMath::Paraxial qw(system_matrix_f32);

    my $result = system_matrix_f32([ { a => 1, b => 0.2, c => 0, d => 1 }, { a => 1, b => 0, c => -10, d => 1 } ]);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

See L</system_matrix> for the full input table.

=head2 trace_ray

Follows one ray through a system. Use it to find the height and slope of a ray after the system.

Call: C<< trace_ray($m, $ray) >>. Single precision: C<trace_ray_f32> with the same arguments.

Inputs:

C<m>: Type: Matrix (hash reference). Unit: none. the system matrix, with finite elements. Limits: none

C<ray>: Type: Ray (hash reference). Unit: none. the start height, in your length unit, and the start slope, in radians. Limits: Both are finite.

Result: A hash reference of type Ray. Keys: C<height>, C<slope>. A ray with the new height and slope.

Errors:

C<InvalidInput>: it fails when the matrix or the ray is not finite, or the result is too large for the number type. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(trace_ray);

    my $result = trace_ray({ a => 1, b => 0, c => -10, d => 1 }, { height => 0.002, slope => 0.01 });
    printf "height: %.17g\n", $result->{height};
    printf "slope: %.17g\n", $result->{slope};

Printed result:

    height: 0.002
    slope: -0.01

Method: The matrix is multiplied by the height and slope of the ray.

=head2 trace_ray_f32

This is the single precision twin of C<trace_ray>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<trace_ray>.

Call: C<< trace_ray_f32($m, $ray) >>.

Result: A hash reference of type Ray. Keys: C<height>, C<slope>. A ray with the new height and slope.

Example:

    use Math::RiceMath::Paraxial qw(trace_ray_f32);

    my $result = trace_ray_f32({ a => 1, b => 0, c => -10, d => 1 }, { height => 0.002, slope => 0.01 });
    printf "height: %.17g\n", $result->{height};
    printf "slope: %.17g\n", $result->{slope};

See L</trace_ray> for the full input table.

=head2 real_refract

Bends one ray at a curved surface with the exact law of refraction. Use it when the ray is far from the axis and the small-angle result is not good enough.

Call: C<< real_refract($curvature, $index_before, $index_after, $ray) >>. Single precision: C<real_refract_f32> with the same arguments.

Inputs:

C<curvature>: Type: number. Unit: 1 / length. one divided by the radius, in 1 per your length unit. Limits: Finite.

C<index_before>: Type: number. Unit: none. index before the surface, above 0. Limits: none

C<index_after>: Type: number. Unit: none. index after the surface, above 0. Limits: none

C<ray>: Type: Ray (hash reference). Unit: none. the height and the tangent of the slope angle. Limits: Both are finite.

Result: A hash reference of type Ray. Keys: C<height>, C<slope>. A ray after the surface.

Errors:

C<InvalidInput>: it fails when an input is not finite, an index is not above 0, or the ray does not leave the surface (total internal reflection). Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(real_refract);

    my $result = real_refract(0.02, 1, 1.5, { height => 0.002, slope => 0.01 });
    printf "height: %.17g\n", $result->{height};
    printf "slope: %.17g\n", $result->{slope};

Printed result:

    height: 0.0020000001338741809
    slope: 0.0066531468181083315

Method: Snell's law is applied to the true angle of the ray with the surface.

=head2 real_refract_f32

This is the single precision twin of C<real_refract>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<real_refract>.

Call: C<< real_refract_f32($curvature, $index_before, $index_after, $ray) >>.

Result: A hash reference of type Ray. Keys: C<height>, C<slope>. A ray after the surface.

Example:

    use Math::RiceMath::Paraxial qw(real_refract_f32);

    my $result = real_refract_f32(0.02, 1, 1.5, { height => 0.002, slope => 0.01 });
    printf "height: %.17g\n", $result->{height};
    printf "slope: %.17g\n", $result->{slope};

See L</real_refract> for the full input table.

=head2 real_transfer

Moves one ray straight through free space with no small-angle rule. Use it between two calls of C<real_refract>.

Call: C<< real_transfer($distance, $ray) >>. Single precision: C<real_transfer_f32> with the same arguments.

Inputs:

C<distance>: Type: number. Unit: length. length of the gap, in your length unit. Limits: Finite.

C<ray>: Type: Ray (hash reference). Unit: none. the height and the tangent of the slope angle. Limits: Both are finite.

Result: A hash reference of type Ray. Keys: C<height>, C<slope>. A ray at the end of the gap.

Errors:

C<InvalidInput>: it fails when an input is not finite, or the result is too large for the number type. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(real_transfer);

    my $result = real_transfer(0.1, { height => 0.002, slope => 0.01 });
    printf "height: %.17g\n", $result->{height};
    printf "slope: %.17g\n", $result->{slope};

Printed result:

    height: 0.0030000000000000001
    slope: 0.01

Method: The height grows by the tangent of the slope times the distance.

=head2 real_transfer_f32

This is the single precision twin of C<real_transfer>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<real_transfer>.

Call: C<< real_transfer_f32($distance, $ray) >>.

Result: A hash reference of type Ray. Keys: C<height>, C<slope>. A ray at the end of the gap.

Example:

    use Math::RiceMath::Paraxial qw(real_transfer_f32);

    my $result = real_transfer_f32(0.1, { height => 0.002, slope => 0.01 });
    printf "height: %.17g\n", $result->{height};
    printf "slope: %.17g\n", $result->{slope};

See L</real_transfer> for the full input table.

=head2 determinant

Gives a check number for a matrix. Use it to test that a matrix is right: it must equal the index before divided by the index after.

Call: C<< determinant($m) >>. Single precision: C<determinant_f32> with the same arguments.

Inputs:

C<m>: Type: Matrix (hash reference). Unit: none. a matrix with finite elements. Limits: none

Result: A number. One number.

Errors:

C<InvalidInput>: it fails when an element is not finite, or the result is too large for the number type. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(determinant);

    my $result = determinant({ a => 1, b => 0.01, c => -10, d => 0.9 });
    printf "%.17g\n", $result;

Printed result:

    1

Method: The product of the two diagonal elements minus the product of the other two.

=head2 determinant_f32

This is the single precision twin of C<determinant>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<determinant>.

Call: C<< determinant_f32($m) >>.

Result: A number. One number.

Example:

    use Math::RiceMath::Paraxial qw(determinant_f32);

    my $result = determinant_f32({ a => 1, b => 0.01, c => -10, d => 0.9 });
    printf "%.17g\n", $result;

See L</determinant> for the full input table.

=head2 rayleigh_range

Tells you how far a laser beam stays narrow after its waist. Use it to decide how long a focus lasts.

Call: C<< rayleigh_range($waist_radius, $wavelength, $index) >>. Single precision: C<rayleigh_range_f32> with the same arguments.

Inputs:

C<waist_radius>: Type: number. Unit: length. radius of the waist, in your length unit. Limits: Finite and above 0.

C<wavelength>: Type: number. Unit: length. vacuum wavelength, in the same unit. Limits: Finite and above 0.

C<index>: Type: number. Unit: none. refractive index of the medium. Limits: Finite and above 0.

Result: A number. The Rayleigh range, in your length unit.

Errors:

C<InvalidInput>: it fails when an input is not finite or is not above 0, or the result is too large for the number type. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(rayleigh_range);

    my $result = rayleigh_range(0.001, 1e-06, 1);
    printf "%.17g\n", $result;

Printed result:

    3.1415926535897936

Method: Pi times the waist radius squared times the index, divided by the wavelength.

=head2 rayleigh_range_f32

This is the single precision twin of C<rayleigh_range>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<rayleigh_range>.

Call: C<< rayleigh_range_f32($waist_radius, $wavelength, $index) >>.

Result: A number. The Rayleigh range, in your length unit.

Example:

    use Math::RiceMath::Paraxial qw(rayleigh_range_f32);

    my $result = rayleigh_range_f32(0.001, 1e-06, 1);
    printf "%.17g\n", $result;

See L</rayleigh_range> for the full input table.

=head2 beam_radius

Tells you how wide a laser beam is at a given distance from its waist. Use it to know if the beam fits through a hole.

Call: C<< beam_radius($waist_radius, $rayleigh_range, $z) >>. Single precision: C<beam_radius_f32> with the same arguments.

Inputs:

C<waist_radius>: Type: number. Unit: length. radius at the waist, in your length unit. Limits: Finite and above 0.

C<rayleigh_range>: Type: number. Unit: none. the Rayleigh range, in the same unit. Limits: Finite and above 0.

C<z>: Type: number. Unit: none. distance from the waist, in the same unit. Limits: Finite. Positive is after the waist.

Result: A number. The beam radius at C<z>, in your length unit.

Errors:

C<InvalidInput>: it fails when C<waist_radius> or C<rayleigh_range> is not finite or not above 0, C<z> is not finite, or the result is too large. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(beam_radius);

    my $result = beam_radius(0.0005, 0.5, 1.0);
    printf "%.17g\n", $result;

Printed result:

    0.0011180339887498949

Method: The waist radius times the square root of one plus the square of C<z> over the Rayleigh range.

=head2 beam_radius_f32

This is the single precision twin of C<beam_radius>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<beam_radius>.

Call: C<< beam_radius_f32($waist_radius, $rayleigh_range, $z) >>.

Result: A number. The beam radius at C<z>, in your length unit.

Example:

    use Math::RiceMath::Paraxial qw(beam_radius_f32);

    my $result = beam_radius_f32(0.0005, 0.5, 1.0);
    printf "%.17g\n", $result;

See L</beam_radius> for the full input table.

=head2 wavefront_curvature

Tells you how much the wave front of a beam bends at a given distance from the waist. Use it to match a beam to a mirror.

Call: C<< wavefront_curvature($rayleigh_range, $z) >>. Single precision: C<wavefront_curvature_f32> with the same arguments.

Inputs:

C<rayleigh_range>: Type: number. Unit: length. the Rayleigh range, in your length unit. Limits: Finite and above 0.

C<z>: Type: number. Unit: none. distance from the waist, in the same unit. Limits: Finite.

Result: A number. The curvature, in 1 per your length unit. It is 0 at the waist.

Errors:

C<InvalidInput>: it fails when C<rayleigh_range> is not finite or not above 0, or C<z> is not finite. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(wavefront_curvature);

    my $result = wavefront_curvature(0.5, 1.0);
    printf "%.17g\n", $result;

Printed result:

    0.79999999999999993

Method: C<z> divided by the sum of C<z> squared and the Rayleigh range squared.

=head2 wavefront_curvature_f32

This is the single precision twin of C<wavefront_curvature>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<wavefront_curvature>.

Call: C<< wavefront_curvature_f32($rayleigh_range, $z) >>.

Result: A number. The curvature, in 1 per your length unit. It is 0 at the waist.

Example:

    use Math::RiceMath::Paraxial qw(wavefront_curvature_f32);

    my $result = wavefront_curvature_f32(0.5, 1.0);
    printf "%.17g\n", $result;

See L</wavefront_curvature> for the full input table.

=head2 gouy_phase

Tells you the extra phase that a beam gets on its way through the waist. Use it to find the resonance of a cavity.

Call: C<< gouy_phase($rayleigh_range, $z) >>. Single precision: C<gouy_phase_f32> with the same arguments.

Inputs:

C<rayleigh_range>: Type: number. Unit: length. the Rayleigh range, in your length unit. Limits: Finite and above 0.

C<z>: Type: number. Unit: none. distance from the waist, in the same unit. Limits: Finite.

Result: A number. The phase, in radians.

Errors:

C<InvalidInput>: it fails when C<rayleigh_range> is not finite or not above 0, or C<z> is not finite. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(gouy_phase);

    my $result = gouy_phase(0.5, 1.0);
    printf "%.17g\n", $result;

Printed result:

    1.1071487177940904

Method: The arc tangent of C<z> divided by the Rayleigh range.

=head2 gouy_phase_f32

This is the single precision twin of C<gouy_phase>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<gouy_phase>.

Call: C<< gouy_phase_f32($rayleigh_range, $z) >>.

Result: A number. The phase, in radians.

Example:

    use Math::RiceMath::Paraxial qw(gouy_phase_f32);

    my $result = gouy_phase_f32(0.5, 1.0);
    printf "%.17g\n", $result;

See L</gouy_phase> for the full input table.

=head2 divergence_half_angle

Tells you how fast a laser beam spreads out far from its waist. Use it to find the size of a spot far away.

Call: C<< divergence_half_angle($waist_radius, $wavelength, $index) >>. Single precision: C<divergence_half_angle_f32> with the same arguments.

Inputs:

C<waist_radius>: Type: number. Unit: length. radius of the waist, in your length unit. Limits: Finite and above 0.

C<wavelength>: Type: number. Unit: length. vacuum wavelength, in the same unit. Limits: Finite and above 0.

C<index>: Type: number. Unit: none. refractive index. Limits: Finite and above 0.

Result: A number. The half angle, in radians.

Errors:

C<InvalidInput>: it fails when an input is not finite or is not above 0. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(divergence_half_angle);

    my $result = divergence_half_angle(0.0005, 1e-06, 1);
    printf "%.17g\n", $result;

Printed result:

    0.00063661977236758129

Method: The wavelength divided by pi, the index and the waist radius.

=head2 divergence_half_angle_f32

This is the single precision twin of C<divergence_half_angle>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<divergence_half_angle>.

Call: C<< divergence_half_angle_f32($waist_radius, $wavelength, $index) >>.

Result: A number. The half angle, in radians.

Example:

    use Math::RiceMath::Paraxial qw(divergence_half_angle_f32);

    my $result = divergence_half_angle_f32(0.0005, 1e-06, 1);
    printf "%.17g\n", $result;

See L</divergence_half_angle> for the full input table.

=head2 waist_from_beam

Finds the waist of a beam when you know its radius and wave front curvature at one place. Use it when you measure a beam and want to know where it focuses.

Call: C<< waist_from_beam($beam_radius, $curvature, $wavelength, $index) >>. Single precision: C<waist_from_beam_f32> with the same arguments.

Inputs:

C<beam_radius>: Type: number. Unit: length. radius at the measured place, in your length unit. Limits: Finite and above 0.

C<curvature>: Type: number. Unit: 1 / length. wave front curvature there, in 1 per your length unit. Limits: Finite.

C<wavelength>: Type: number. Unit: length. vacuum wavelength, in the same unit. Limits: Finite and above 0.

C<index>: Type: number. Unit: none. refractive index. Limits: Finite and above 0.

Result: A hash reference of type Waist. Keys: C<radius>, C<position>. A waist: its radius and its distance from the measured place.

Errors:

C<InvalidInput>: it fails when an input is not finite or is not above 0 where it must be, or the result is too large. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(waist_from_beam);

    my $result = waist_from_beam(0.001, 2.0, 1e-06, 1);
    printf "radius: %.17g\n", $result->{radius};
    printf "position: %.17g\n", $result->{position};

Printed result:

    radius: 0.00015717672547758981
    position: -0.48764773848407111

Method: The q parameter is built from the radius and the curvature, and the waist is read from it.

=head2 waist_from_beam_f32

This is the single precision twin of C<waist_from_beam>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<waist_from_beam>.

Call: C<< waist_from_beam_f32($beam_radius, $curvature, $wavelength, $index) >>.

Result: A hash reference of type Waist. Keys: C<radius>, C<position>. A waist: its radius and its distance from the measured place.

Example:

    use Math::RiceMath::Paraxial qw(waist_from_beam_f32);

    my $result = waist_from_beam_f32(0.001, 2.0, 1e-06, 1);
    printf "radius: %.17g\n", $result->{radius};
    printf "position: %.17g\n", $result->{position};

See L</waist_from_beam> for the full input table.

=head2 transform_q

Tells you how a lens system changes a laser beam. Use it to follow a beam through a set of lenses.

Call: C<< transform_q($m, $q) >>. Single precision: C<transform_q_f32> with the same arguments.

Inputs:

C<m>: Type: Matrix (hash reference). Unit: none. the system matrix. Limits: All elements are finite.

C<q>: Type: Complex (hash reference). Unit: none. the q parameter of the beam before the system, a complex number with finite parts. Limits: The imaginary part must describe a real beam.

Result: A hash reference of type Complex. Keys: C<re>, C<im>. The q parameter after the system.

Errors:

C<InvalidInput>: it fails when an element of C<m> or a part of C<q> is not finite, or the result has no finite value. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(transform_q);

    my $result = transform_q({ a => 1, b => 0, c => -10, d => 1 }, { re => 0, im => 3.14 });
    printf "re: %.17g\n", $result->{re};
    printf "im: %.17g\n", $result->{im};

Printed result:

    re: -0.099898678771176141
    im: 0.0031814865850693036

Method: The q law: the new q is (A q + B) divided by (C q + D).

=head2 transform_q_f32

This is the single precision twin of C<transform_q>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<transform_q>.

Call: C<< transform_q_f32($m, $q) >>.

Result: A hash reference of type Complex. Keys: C<re>, C<im>. The q parameter after the system.

Example:

    use Math::RiceMath::Paraxial qw(transform_q_f32);

    my $result = transform_q_f32({ a => 1, b => 0, c => -10, d => 1 }, { re => 0, im => 3.14 });
    printf "re: %.17g\n", $result->{re};
    printf "im: %.17g\n", $result->{im};

See L</transform_q> for the full input table.

=head2 waist_after_system

Tells you where a beam focuses and how wide the new waist is after a lens system. Use it to place a sample at the focus.

Call: C<< waist_after_system($m, $waist, $wavelength, $index_in, $index_out) >>. Single precision: C<waist_after_system_f32> with the same arguments.

Inputs:

C<m>: Type: Matrix (hash reference). Unit: none. the system matrix. Limits: All elements are finite.

C<waist>: Type: Waist (hash reference). Unit: none. the waist before the system: its radius and its position. Limits: none

C<wavelength>: Type: number. Unit: length. vacuum wavelength, in your length unit. Limits: Finite and above 0.

C<index_in>: Type: number. Unit: none. index before the system, above 0. Limits: none

C<index_out>: Type: number. Unit: none. index after the system, above 0. Limits: none

Result: A hash reference of type Waist. Keys: C<radius>, C<position>. The new waist: its radius and its position.

Errors:

C<InvalidInput>: it fails when an input is not finite or is not above 0 where it must be, or the result has no finite value. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(waist_after_system);

    my $result = waist_after_system({ a => 1, b => 0.01, c => -10, d => 0.9 }, { radius => 0.001, position => 0 }, 1e-06, 1, 1);
    printf "radius: %.17g\n", $result->{radius};
    printf "position: %.17g\n", $result->{position};

Printed result:

    radius: 3.1817934781362888e-05
    position: 0.099908885712362394

Method: The q law is applied to the beam at the waist, and the new waist is read from the result.

=head2 waist_after_system_f32

This is the single precision twin of C<waist_after_system>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<waist_after_system>.

Call: C<< waist_after_system_f32($m, $waist, $wavelength, $index_in, $index_out) >>.

Result: A hash reference of type Waist. Keys: C<radius>, C<position>. The new waist: its radius and its position.

Example:

    use Math::RiceMath::Paraxial qw(waist_after_system_f32);

    my $result = waist_after_system_f32({ a => 1, b => 0.01, c => -10, d => 0.9 }, { radius => 0.001, position => 0 }, 1e-06, 1, 1);
    printf "radius: %.17g\n", $result->{radius};
    printf "position: %.17g\n", $result->{position};

See L</waist_after_system> for the full input table.

=head2 mode_overlap

Tells you how well two beams fit each other. Use it to know how much light a fibre or a cavity takes from a beam.

Call: C<< mode_overlap($q1, $q2) >>. Single precision: C<mode_overlap_f32> with the same arguments.

Inputs:

C<q1>: Type: Complex (hash reference). Unit: none. the q parameter of the first beam. Limits: none

C<q2>: Type: Complex (hash reference). Unit: none. the q parameter of the second beam. Limits: Both must have finite parts and describe real beams, in the same medium, wavelength and length unit.

Result: A number. A number from 0 to 1. A value of 1 means a perfect fit.

Errors:

C<InvalidInput>: it fails when C<q1> or C<q2> is not valid, or the result is too large. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(mode_overlap);

    my $result = mode_overlap({ re => 0, im => 0.5 }, { re => 0.1, im => 0.6 });
    printf "%.17g\n", $result;

Printed result:

    0.98360655737704894

Method: The overlap integral of two Gaussian beams in closed form.

=head2 mode_overlap_f32

This is the single precision twin of C<mode_overlap>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<mode_overlap>.

Call: C<< mode_overlap_f32($q1, $q2) >>.

Result: A number. A number from 0 to 1. A value of 1 means a perfect fit.

Example:

    use Math::RiceMath::Paraxial qw(mode_overlap_f32);

    my $result = mode_overlap_f32({ re => 0, im => 0.5 }, { re => 0.1, im => 0.6 });
    printf "%.17g\n", $result;

See L</mode_overlap> for the full input table.

=head2 mode_matching_distances

Tells you where to put a lens so that one beam waist is turned into another. Use it to feed a beam into a cavity or a fibre.

Call: C<< mode_matching_distances($waist_in, $waist_out, $focal_length, $wavelength, $index) >>. Single precision: C<mode_matching_distances_f32> with the same arguments.

Inputs:

C<waist_in>: Type: number. Unit: length. radius of the first waist, in your length unit. Limits: Above 0.

C<waist_out>: Type: number. Unit: none. radius of the wanted waist, in the same unit. Limits: Above 0.

C<focal_length>: Type: number. Unit: none. focal length of the lens, in the same unit. Limits: Above 0.

C<wavelength>: Type: number. Unit: length. vacuum wavelength, in the same unit. Limits: Above 0.

C<index>: Type: number. Unit: none. refractive index. Limits: Above 0.

Result: An array reference of two numbers. Two distances: from the first waist to the lens, and from the lens to the new waist.

Errors:

C<InvalidInput>: it fails when an input is not finite or is not above 0, or the focal length is too short for this pair of waists. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(mode_matching_distances);

    my $result = mode_matching_distances(0.0003, 0.0005, 1.0, 1e-06, 1);
    printf "%.17g %.17g\n", $result->[0], $result->[1];

Printed result:

    1.5292033676680226 2.4700093546333957

Method: The distances come from the condition that the lens must turn the first waist into the second.

=head2 mode_matching_distances_f32

This is the single precision twin of C<mode_matching_distances>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<mode_matching_distances>.

Call: C<< mode_matching_distances_f32($waist_in, $waist_out, $focal_length, $wavelength, $index) >>.

Result: An array reference of two numbers. Two distances: from the first waist to the lens, and from the lens to the new waist.

Example:

    use Math::RiceMath::Paraxial qw(mode_matching_distances_f32);

    my $result = mode_matching_distances_f32(0.0003, 0.0005, 1.0, 1e-06, 1);
    printf "%.17g %.17g\n", $result->[0], $result->[1];

See L</mode_matching_distances> for the full input table.

=head2 g_parameter

Gives the g number of one mirror of a cavity. Use it to check if a cavity is stable: the product of the two g numbers must be between 0 and 1.

Call: C<< g_parameter($length, $curvature) >>. Single precision: C<g_parameter_f32> with the same arguments.

Inputs:

C<length>: Type: number. Unit: length. distance between the mirrors, in your length unit. Limits: Finite and above 0.

C<curvature>: Type: number. Unit: 1 / length. mirror curvature, in 1 per your length unit. Limits: Finite.

Result: A number. The g number.

Errors:

C<InvalidInput>: it fails when C<length> is not finite or not above 0, or C<curvature> is not finite. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(g_parameter);

    my $result = g_parameter(0.5, 1.0);
    printf "%.17g\n", $result;

Printed result:

    0.5

Method: One minus the length times the curvature.

=head2 g_parameter_f32

This is the single precision twin of C<g_parameter>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<g_parameter>.

Call: C<< g_parameter_f32($length, $curvature) >>.

Result: A number. The g number.

Example:

    use Math::RiceMath::Paraxial qw(g_parameter_f32);

    my $result = g_parameter_f32(0.5, 1.0);
    printf "%.17g\n", $result;

See L</g_parameter> for the full input table.

=head2 cavity_waist

Tells you the narrowest point of the beam in a two-mirror cavity and how wide it is. Use it to design a laser.

Call: C<< cavity_waist($length, $curvature_1, $curvature_2, $wavelength) >>. Single precision: C<cavity_waist_f32> with the same arguments.

Inputs:

C<length>: Type: number. Unit: length. distance between the mirrors, in your length unit. Limits: Finite and above 0.

C<curvature_1>: Type: number. Unit: 1 / length. curvature of the first mirror, in 1 per your length unit. Limits: Finite.

C<curvature_2>: Type: number. Unit: 1 / length. curvature of the second mirror, in 1 per your length unit. Limits: Finite.

C<wavelength>: Type: number. Unit: length. wavelength in the cavity, in the same length unit. Limits: Finite and above 0.

Result: A hash reference of type Waist. Keys: C<radius>, C<position>. A waist: its radius and its distance from the first mirror.

Errors:

C<InvalidInput>: it fails when an input is not valid, or the cavity is not stable and has no steady beam. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(cavity_waist);

    my $result = cavity_waist(0.5, 1.0, 1.0, 1e-06);
    printf "radius: %.17g\n", $result->{radius};
    printf "position: %.17g\n", $result->{position};

Printed result:

    radius: 0.00037125762464284553
    position: 0.25

Method: The waist comes from the g numbers of the two mirrors.

=head2 cavity_waist_f32

This is the single precision twin of C<cavity_waist>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<cavity_waist>.

Call: C<< cavity_waist_f32($length, $curvature_1, $curvature_2, $wavelength) >>.

Result: A hash reference of type Waist. Keys: C<radius>, C<position>. A waist: its radius and its distance from the first mirror.

Example:

    use Math::RiceMath::Paraxial qw(cavity_waist_f32);

    my $result = cavity_waist_f32(0.5, 1.0, 1.0, 1e-06);
    printf "radius: %.17g\n", $result->{radius};
    printf "position: %.17g\n", $result->{position};

See L</cavity_waist> for the full input table.

=head2 mirror_spot_radii

Tells you how wide the beam is on each mirror of a cavity. Use it to know if the mirrors are big enough and what power they take.

Call: C<< mirror_spot_radii($length, $curvature_1, $curvature_2, $wavelength) >>. Single precision: C<mirror_spot_radii_f32> with the same arguments.

Inputs:

C<length>: Type: number. Unit: length. distance between the mirrors, in your length unit. Limits: Finite and above 0.

C<curvature_1>: Type: number. Unit: 1 / length. curvature of the first mirror, in 1 per your length unit. Limits: Finite.

C<curvature_2>: Type: number. Unit: 1 / length. curvature of the second mirror, in 1 per your length unit. Limits: Finite.

C<wavelength>: Type: number. Unit: length. wavelength in the cavity, in the same length unit. Limits: Finite and above 0.

Result: An array reference of two numbers. Two radii: on the first mirror and on the second mirror.

Errors:

C<InvalidInput>: it fails when an input is not valid, or the cavity is not stable. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(mirror_spot_radii);

    my $result = mirror_spot_radii(0.5, 1, 1, 1e-06);
    printf "%.17g %.17g\n", $result->[0], $result->[1];

Printed result:

    0.00042869137905249586 0.00042869137905249586

Method: The radii come from the g numbers of the two mirrors and the wavelength.

=head2 mirror_spot_radii_f32

This is the single precision twin of C<mirror_spot_radii>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<mirror_spot_radii>.

Call: C<< mirror_spot_radii_f32($length, $curvature_1, $curvature_2, $wavelength) >>.

Result: An array reference of two numbers. Two radii: on the first mirror and on the second mirror.

Example:

    use Math::RiceMath::Paraxial qw(mirror_spot_radii_f32);

    my $result = mirror_spot_radii_f32(0.5, 1, 1, 1e-06);
    printf "%.17g %.17g\n", $result->[0], $result->[1];

See L</mirror_spot_radii> for the full input table.

=head2 gouy_phase_one_pass

Tells you the extra phase of the beam on one trip from one mirror to the other. Use it to find the colours that the cavity holds.

Call: C<< gouy_phase_one_pass($length, $curvature_1, $curvature_2) >>. Single precision: C<gouy_phase_one_pass_f32> with the same arguments.

Inputs:

C<length>: Type: number. Unit: length. distance between the mirrors, in your length unit. Limits: Finite and above 0.

C<curvature_1>: Type: number. Unit: 1 / length. curvature of the first mirror, in 1 per your length unit. Limits: Finite.

C<curvature_2>: Type: number. Unit: 1 / length. curvature of the second mirror, in 1 per your length unit. Limits: Finite.

Result: A number. The phase, in radians.

Errors:

C<InvalidInput>: it fails when an input is not valid, or the cavity is not stable. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(gouy_phase_one_pass);

    my $result = gouy_phase_one_pass(0.5, 1.0, 1.0);
    printf "%.17g\n", $result;

Printed result:

    1.0471975511965976

Method: The arc cosine of the signed square root of the product of the two g numbers.

=head2 gouy_phase_one_pass_f32

This is the single precision twin of C<gouy_phase_one_pass>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<gouy_phase_one_pass>.

Call: C<< gouy_phase_one_pass_f32($length, $curvature_1, $curvature_2) >>.

Result: A number. The phase, in radians.

Example:

    use Math::RiceMath::Paraxial qw(gouy_phase_one_pass_f32);

    my $result = gouy_phase_one_pass_f32(0.5, 1.0, 1.0);
    printf "%.17g\n", $result;

See L</gouy_phase_one_pass> for the full input table.

=head2 round_trip_stability

Tells you if a cavity is stable when you know the matrix of one round trip. Use it for a cavity with more than two mirrors or with lenses in it.

Call: C<< round_trip_stability($m) >>. Single precision: C<round_trip_stability_f32> with the same arguments.

Inputs:

C<m>: Type: Matrix (hash reference). Unit: none. the matrix of one full round trip. Limits: All elements are finite.

Result: A number. A number. The cavity is stable when its size is below 1.

Errors:

C<InvalidInput>: it fails when an element of C<m> is not finite, or the result is too large. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(round_trip_stability);

    my $result = round_trip_stability({ a => 0.5, b => 1, c => -0.5, d => 1 });
    printf "%.17g\n", $result;

Printed result:

    0.75

Method: Half of the sum of A and D of the round trip matrix.

=head2 round_trip_stability_f32

This is the single precision twin of C<round_trip_stability>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<round_trip_stability>.

Call: C<< round_trip_stability_f32($m) >>.

Result: A number. A number. The cavity is stable when its size is below 1.

Example:

    use Math::RiceMath::Paraxial qw(round_trip_stability_f32);

    my $result = round_trip_stability_f32({ a => 0.5, b => 1, c => -0.5, d => 1 });
    printf "%.17g\n", $result;

See L</round_trip_stability> for the full input table.

=head2 round_trip_q

Finds the beam that repeats itself after one round trip. Use it to find the beam in a cavity with many parts.

Call: C<< round_trip_q($m) >>. Single precision: C<round_trip_q_f32> with the same arguments.

Inputs:

C<m>: Type: Matrix (hash reference). Unit: none. the matrix of one full round trip. Limits: All elements are finite.

Result: A hash reference of type Complex. Keys: C<re>, C<im>. The q parameter of the repeating beam, a complex number.

Errors:

C<InvalidInput>: it fails when an element of C<m> is not finite, or the cavity is not stable. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(round_trip_q);

    my $result = round_trip_q({ a => 0.5, b => 1, c => -0.5, d => 1 });
    printf "re: %.17g\n", $result->{re};
    printf "im: %.17g\n", $result->{im};

Printed result:

    re: 0.49999999999999989
    im: 1.3228756555322951

Method: The q law is set equal to q, and the result is solved for q.

=head2 round_trip_q_f32

This is the single precision twin of C<round_trip_q>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<round_trip_q>.

Call: C<< round_trip_q_f32($m) >>.

Result: A hash reference of type Complex. Keys: C<re>, C<im>. The q parameter of the repeating beam, a complex number.

Example:

    use Math::RiceMath::Paraxial qw(round_trip_q_f32);

    my $result = round_trip_q_f32({ a => 0.5, b => 1, c => -0.5, d => 1 });
    printf "re: %.17g\n", $result->{re};
    printf "im: %.17g\n", $result->{im};

See L</round_trip_q> for the full input table.

=head2 round_trip_gouy

Tells you the Gouy phase of one full round trip. Use it to find the colours that a cavity with many parts holds.

Call: C<< round_trip_gouy($m) >>. Single precision: C<round_trip_gouy_f32> with the same arguments.

Inputs:

C<m>: Type: Matrix (hash reference). Unit: none. the matrix of one full round trip. Limits: All elements are finite.

Result: A number. The phase, in radians.

Errors:

C<InvalidInput>: it fails when an element of C<m> is not finite, or the cavity is not stable. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(round_trip_gouy);

    my $result = round_trip_gouy({ a => 0.5, b => 1, c => -0.5, d => 1 });
    printf "%.17g\n", $result;

Printed result:

    0.72273424781341555

Method: The arc cosine of half of the sum of A and D.

=head2 round_trip_gouy_f32

This is the single precision twin of C<round_trip_gouy>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<round_trip_gouy>.

Call: C<< round_trip_gouy_f32($m) >>.

Result: A number. The phase, in radians.

Example:

    use Math::RiceMath::Paraxial qw(round_trip_gouy_f32);

    my $result = round_trip_gouy_f32({ a => 0.5, b => 1, c => -0.5, d => 1 });
    printf "%.17g\n", $result;

See L</round_trip_gouy> for the full input table.

=head2 thick_lens_matrix

Gives the matrix for a lens that has a real thickness. Use it when a thin lens is not accurate enough.

Call: C<< thick_lens_matrix($curvature_1, $curvature_2, $thickness, $lens_index, $medium_index) >>. Single precision: C<thick_lens_matrix_f32> with the same arguments.

Inputs:

C<curvature_1>: Type: number. Unit: 1 / length. curvature of the first face, in 1 per your length unit. Limits: Finite.

C<curvature_2>: Type: number. Unit: 1 / length. curvature of the second face, in 1 per your length unit. Limits: Finite.

C<thickness>: Type: number. Unit: length. thickness on the axis, in your length unit. Limits: Finite.

C<lens_index>: Type: number. Unit: none. index of the glass, above 0. Limits: none

C<medium_index>: Type: number. Unit: none. index around the lens, above 0. Limits: none

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Errors:

C<InvalidInput>: it fails when an input is not valid, or an element of the result is too large. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(thick_lens_matrix);

    my $result = thick_lens_matrix(0.02, -0.02, 0.005, 1.5, 1);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

Printed result:

    a: 0.99996666666666667
    b: 0.0033333333333333335
    c: -0.019999666666666666
    d: 0.99996666666666667

Method: The matrices of the first face, the glass and the second face are multiplied.

=head2 thick_lens_matrix_f32

This is the single precision twin of C<thick_lens_matrix>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<thick_lens_matrix>.

Call: C<< thick_lens_matrix_f32($curvature_1, $curvature_2, $thickness, $lens_index, $medium_index) >>.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Example:

    use Math::RiceMath::Paraxial qw(thick_lens_matrix_f32);

    my $result = thick_lens_matrix_f32(0.02, -0.02, 0.005, 1.5, 1);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

See L</thick_lens_matrix> for the full input table.

=head2 thick_lens_focal_length

Tells you the focal length of a lens that has a real thickness. Use it to choose a lens.

Call: C<< thick_lens_focal_length($curvature_1, $curvature_2, $thickness, $lens_index, $medium_index) >>. Single precision: C<thick_lens_focal_length_f32> with the same arguments.

Inputs:

C<curvature_1>: Type: number. Unit: 1 / length. curvature of the first face, in 1 per your length unit. Limits: Finite.

C<curvature_2>: Type: number. Unit: 1 / length. curvature of the second face, in 1 per your length unit. Limits: Finite.

C<thickness>: Type: number. Unit: length. thickness on the axis, in your length unit. Limits: Finite.

C<lens_index>: Type: number. Unit: none. index of the glass, above 0. Limits: none

C<medium_index>: Type: number. Unit: none. index around the lens, above 0. Limits: none

Result: A number. The focal length, in your length unit.

Errors:

C<InvalidInput>: it fails when an input is not valid, or the lens has no power (it is afocal) so the focal length is infinite. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(thick_lens_focal_length);

    my $result = thick_lens_focal_length(0.02, -0.02, 0.005, 1.5, 1);
    printf "%.17g\n", $result;

Printed result:

    50.000833347222454

Method: The focal length is minus one divided by the C element of the thick lens matrix, times the medium index.

=head2 thick_lens_focal_length_f32

This is the single precision twin of C<thick_lens_focal_length>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<thick_lens_focal_length>.

Call: C<< thick_lens_focal_length_f32($curvature_1, $curvature_2, $thickness, $lens_index, $medium_index) >>.

Result: A number. The focal length, in your length unit.

Example:

    use Math::RiceMath::Paraxial qw(thick_lens_focal_length_f32);

    my $result = thick_lens_focal_length_f32(0.02, -0.02, 0.005, 1.5, 1);
    printf "%.17g\n", $result;

See L</thick_lens_focal_length> for the full input table.

=head2 thin_lens_image

Tells you where a thin lens makes the image of an object and how much it enlarges it. Use it to place a camera sensor or a screen.

Call: C<< thin_lens_image($focal_length, $object_distance) >>. Single precision: C<thin_lens_image_f32> with the same arguments.

Inputs:

C<focal_length>: Type: number. Unit: length. focal length, in your length unit. Limits: Finite and not 0.

C<object_distance>: Type: number. Unit: none. distance from the object to the lens, in the same unit. Limits: Finite.

Result: A hash reference of type Image. Keys: C<distance>, C<magnification>. An image: its distance behind the lens and its magnification.

Errors:

C<InvalidInput>: it fails when an input is not finite, C<focal_length> is 0, or the object is in the focal plane so the image is at infinity. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(thin_lens_image);

    my $result = thin_lens_image(0.1, 0.3);
    printf "distance: %.17g\n", $result->{distance};
    printf "magnification: %.17g\n", $result->{magnification};

Printed result:

    distance: 0.15000000000000002
    magnification: -0.50000000000000011

Method: The thin lens equation: one over the image distance equals one over the focal length minus one over the object distance.

=head2 thin_lens_image_f32

This is the single precision twin of C<thin_lens_image>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<thin_lens_image>.

Call: C<< thin_lens_image_f32($focal_length, $object_distance) >>.

Result: A hash reference of type Image. Keys: C<distance>, C<magnification>. An image: its distance behind the lens and its magnification.

Example:

    use Math::RiceMath::Paraxial qw(thin_lens_image_f32);

    my $result = thin_lens_image_f32(0.1, 0.3);
    printf "distance: %.17g\n", $result->{distance};
    printf "magnification: %.17g\n", $result->{magnification};

See L</thin_lens_image> for the full input table.

=head2 abbe_number

Tells you how much the colour of the light changes the index of a glass. Use it to compare glasses.

Call: C<< abbe_number($index_d, $index_f, $index_c) >>. Single precision: C<abbe_number_f32> with the same arguments.

Inputs:

C<index_d>: Type: number. Unit: none. index at the yellow d line. Limits: Finite and above 0.

C<index_f>: Type: number. Unit: none. index at the blue F line. Limits: Finite and above 0.

C<index_c>: Type: number. Unit: none. index at the red C line. Limits: Finite and above 0, and not equal to C<index_f>.

Result: A number. The Abbe number. A high number means little colour spread.

Errors:

C<InvalidInput>: it fails when an index is not valid, C<index_f> equals C<index_c>, or the result is not finite. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(abbe_number);

    my $result = abbe_number(1.5168, 1.5224, 1.5143);
    printf "%.17g\n", $result;

Printed result:

    63.80246913580249

Method: The index at d minus 1, divided by the index at F minus the index at C.

=head2 abbe_number_f32

This is the single precision twin of C<abbe_number>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<abbe_number>.

Call: C<< abbe_number_f32($index_d, $index_f, $index_c) >>.

Result: A number. The Abbe number. A high number means little colour spread.

Example:

    use Math::RiceMath::Paraxial qw(abbe_number_f32);

    my $result = abbe_number_f32(1.5168, 1.5224, 1.5143);
    printf "%.17g\n", $result;

See L</abbe_number> for the full input table.

=head2 partial_dispersion

Tells you how a glass changes the index between two chosen colours, compared with the whole spread. Use it to choose glasses that remove colour errors.

Call: C<< partial_dispersion($index_short, $index_long, $index_f, $index_c) >>. Single precision: C<partial_dispersion_f32> with the same arguments.

Inputs:

C<index_short>: Type: number. Unit: none. index at the shorter wavelength. Limits: Finite and above 0.

C<index_long>: Type: number. Unit: none. index at the longer wavelength. Limits: Finite and above 0.

C<index_f>: Type: number. Unit: none. index at the F line. Limits: Finite and above 0.

C<index_c>: Type: number. Unit: none. index at the C line. Limits: Finite and above 0, and not equal to C<index_f>.

Result: A number. The partial dispersion, a number without a unit.

Errors:

C<InvalidInput>: it fails when an index is not valid, C<index_f> equals C<index_c>, or the result is not finite. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(partial_dispersion);

    my $result = partial_dispersion(1.53, 1.5168, 1.5224, 1.5143);
    printf "%.17g\n", $result;

Printed result:

    1.6296296296296429

Method: The index difference of the two chosen colours divided by the index at F minus the index at C.

=head2 partial_dispersion_f32

This is the single precision twin of C<partial_dispersion>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<partial_dispersion>.

Call: C<< partial_dispersion_f32($index_short, $index_long, $index_f, $index_c) >>.

Result: A number. The partial dispersion, a number without a unit.

Example:

    use Math::RiceMath::Paraxial qw(partial_dispersion_f32);

    my $result = partial_dispersion_f32(1.53, 1.5168, 1.5224, 1.5143);
    printf "%.17g\n", $result;

See L</partial_dispersion> for the full input table.

=head2 axial_colour

Tells you how far the focus of a single lens moves between colours. Use it to see how large the colour error is.

Call: C<< axial_colour($focal_length, $abbe) >>. Single precision: C<axial_colour_f32> with the same arguments.

Inputs:

C<focal_length>: Type: number. Unit: length. focal length, in your length unit. Limits: Finite and not 0.

C<abbe>: Type: number. Unit: none. Abbe number of the glass. Limits: Finite and not 0.

Result: A number. The focus shift, in your length unit.

Errors:

C<InvalidInput>: it fails when an input is not finite or is 0, or the result is not finite. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(axial_colour);

    my $result = axial_colour(0.1, 64.17);
    printf "%.17g\n", $result;

Printed result:

    0.0015583606046439148

Method: The focal length divided by the Abbe number.

=head2 axial_colour_f32

This is the single precision twin of C<axial_colour>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<axial_colour>.

Call: C<< axial_colour_f32($focal_length, $abbe) >>.

Result: A number. The focus shift, in your length unit.

Example:

    use Math::RiceMath::Paraxial qw(axial_colour_f32);

    my $result = axial_colour_f32(0.1, 64.17);
    printf "%.17g\n", $result;

See L</axial_colour> for the full input table.

=head2 secondary_spectrum

Tells you the colour error that stays in a doublet after two colours are joined. Use it to judge a glass pair.

Call: C<< secondary_spectrum($focal_length, $partial_1, $abbe_1, $partial_2, $abbe_2) >>. Single precision: C<secondary_spectrum_f32> with the same arguments.

Inputs:

C<focal_length>: Type: number. Unit: length. focal length of the pair, in your length unit. Limits: Finite and not 0.

C<partial_1>: Type: number. Unit: none. partial dispersion of the first glass. Limits: Finite.

C<abbe_1>: Type: number. Unit: none. Abbe number of the first glass. Limits: Finite and not 0.

C<partial_2>: Type: number. Unit: none. partial dispersion of the second glass. Limits: Finite.

C<abbe_2>: Type: number. Unit: none. Abbe number of the second glass. Limits: Finite, not 0 and not equal to C<abbe_1>.

Result: A number. The focus shift that stays, in your length unit.

Errors:

C<InvalidInput>: it fails when an input is not valid, the two Abbe numbers are equal, or the result is not finite. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(secondary_spectrum);

    my $result = secondary_spectrum(0.1, 0.5349, 64.17, 0.5625, 36.37);
    printf "%.17g\n", $result;

Printed result:

    -9.9280575539568191e-05

Method: The focal length times the difference of the partial dispersions divided by the difference of the Abbe numbers.

=head2 secondary_spectrum_f32

This is the single precision twin of C<secondary_spectrum>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<secondary_spectrum>.

Call: C<< secondary_spectrum_f32($focal_length, $partial_1, $abbe_1, $partial_2, $abbe_2) >>.

Result: A number. The focus shift that stays, in your length unit.

Example:

    use Math::RiceMath::Paraxial qw(secondary_spectrum_f32);

    my $result = secondary_spectrum_f32(0.1, 0.5349, 64.17, 0.5625, 36.37);
    printf "%.17g\n", $result;

See L</secondary_spectrum> for the full input table.

=head2 cardinal_points

Finds the special points of a lens system: the focal points, the principal points and the nodal points. Use it to treat a complex system like one thin lens.

Call: C<< cardinal_points($m, $index_in, $index_out) >>. Single precision: C<cardinal_points_f32> with the same arguments.

Inputs:

C<m>: Type: Matrix (hash reference). Unit: none. the system matrix. Limits: All elements are finite.

C<index_in>: Type: number. Unit: none. index in front of the system. Limits: Finite and above 0.

C<index_out>: Type: number. Unit: none. index behind the system. Limits: Finite and above 0.

Result: A hash reference of type Cardinal points. Keys: C<power>, C<front_focal_point>, C<back_focal_point>, C<front_principal_point>, C<back_principal_point>, C<front_nodal_point>, C<back_nodal_point>. The power and the places of the focal, principal and nodal points.

Errors:

C<InvalidInput>: it fails when an input is not valid, or the system has no power (an afocal system has no finite points). Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(cardinal_points);

    my $result = cardinal_points({ a => 1, b => 0.01, c => -10, d => 0.9 }, 1, 1);
    printf "power: %.17g\n", $result->{power};
    printf "front_focal_point: %.17g\n", $result->{front_focal_point};
    printf "back_focal_point: %.17g\n", $result->{back_focal_point};
    printf "front_principal_point: %.17g\n", $result->{front_principal_point};
    printf "back_principal_point: %.17g\n", $result->{back_principal_point};
    printf "front_nodal_point: %.17g\n", $result->{front_nodal_point};
    printf "back_nodal_point: %.17g\n", $result->{back_nodal_point};

Printed result:

    power: 10
    front_focal_point: -0.089999999999999997
    back_focal_point: 0.10000000000000001
    front_principal_point: 0.0099999999999999985
    back_principal_point: -0
    front_nodal_point: 0.0099999999999999985
    back_nodal_point: -0

Method: The points are read from the elements of the matrix and the two indices.

=head2 cardinal_points_f32

This is the single precision twin of C<cardinal_points>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<cardinal_points>.

Call: C<< cardinal_points_f32($m, $index_in, $index_out) >>.

Result: A hash reference of type Cardinal points. Keys: C<power>, C<front_focal_point>, C<back_focal_point>, C<front_principal_point>, C<back_principal_point>, C<front_nodal_point>, C<back_nodal_point>. The power and the places of the focal, principal and nodal points.

Example:

    use Math::RiceMath::Paraxial qw(cardinal_points_f32);

    my $result = cardinal_points_f32({ a => 1, b => 0.01, c => -10, d => 0.9 }, 1, 1);
    printf "power: %.17g\n", $result->{power};
    printf "front_focal_point: %.17g\n", $result->{front_focal_point};
    printf "back_focal_point: %.17g\n", $result->{back_focal_point};
    printf "front_principal_point: %.17g\n", $result->{front_principal_point};
    printf "back_principal_point: %.17g\n", $result->{back_principal_point};
    printf "front_nodal_point: %.17g\n", $result->{front_nodal_point};
    printf "back_nodal_point: %.17g\n", $result->{back_nodal_point};

See L</cardinal_points> for the full input table.

=head2 system_image

Tells you where a whole system makes the image of an object. Use it to find the sensor place for a lens with many parts.

Call: C<< system_image($m, $object_distance) >>. Single precision: C<system_image_f32> with the same arguments.

Inputs:

C<m>: Type: Matrix (hash reference). Unit: none. the system matrix, from the object plane to the image plane. Limits: All elements are finite.

C<object_distance>: Type: number. Unit: length. distance from the front of the system to the object, in your length unit. Limits: Finite.

Result: A hash reference of type Image. Keys: C<distance>, C<magnification>. An image: its distance and its magnification.

Errors:

C<InvalidInput>: it fails when an input is not finite, or the image is at infinity. Read C<field> to see which input to correct.

Example:

    use Math::RiceMath::Paraxial qw(system_image);

    my $result = system_image({ a => 1, b => 0, c => -10, d => 1 }, 0.3);
    printf "distance: %.17g\n", $result->{distance};
    printf "magnification: %.17g\n", $result->{magnification};

Printed result:

    distance: 0.14999999999999999
    magnification: -0.5

Method: The image is where the ray height after the system is 0 for any start slope.

=head2 system_image_f32

This is the single precision twin of C<system_image>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<system_image>.

Call: C<< system_image_f32($m, $object_distance) >>.

Result: A hash reference of type Image. Keys: C<distance>, C<magnification>. An image: its distance and its magnification.

Example:

    use Math::RiceMath::Paraxial qw(system_image_f32);

    my $result = system_image_f32({ a => 1, b => 0, c => -10, d => 1 }, 0.3);
    printf "distance: %.17g\n", $result->{distance};
    printf "magnification: %.17g\n", $result->{magnification};

See L</system_image> for the full input table.

=head2 matrix_from_cardinal

Builds the matrix of a system from its power and principal points. Use it when you know these values and you need a matrix.

Call: C<< matrix_from_cardinal($power, $front_principal_point, $back_principal_point, $index_in, $index_out) >>. Single precision: C<matrix_from_cardinal_f32> with the same arguments.

Inputs:

C<power>: Type: number. Unit: 1 / length. the power of the system, in 1 per your length unit. Limits: Finite and not 0.

C<front_principal_point>: Type: number. Unit: length. place of the front principal point, in your length unit. Limits: Finite.

C<back_principal_point>: Type: number. Unit: none. place of the back principal point, in the same unit. Limits: Finite.

C<index_in>: Type: number. Unit: none. index in front. Limits: Finite and above 0.

C<index_out>: Type: number. Unit: none. index behind. Limits: Finite and above 0.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Errors:

C<InvalidInput>: it fails when an input is not valid, the power is 0, or a result is not finite. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(matrix_from_cardinal);

    my $result = matrix_from_cardinal(10, 0.001, -0.001, 1, 1);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

Printed result:

    a: 0.98999999999999999
    b: 0.0019900000000000031
    c: -10
    d: 0.98999999999999999

Method: This is the reverse of C<cardinal_points>: the matrix is built from the power, the two principal points and the indices.

=head2 matrix_from_cardinal_f32

This is the single precision twin of C<matrix_from_cardinal>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<matrix_from_cardinal>.

Call: C<< matrix_from_cardinal_f32($power, $front_principal_point, $back_principal_point, $index_in, $index_out) >>.

Result: A hash reference of type Matrix. Keys: C<a>, C<b>, C<c>, C<d>. A ray matrix.

Example:

    use Math::RiceMath::Paraxial qw(matrix_from_cardinal_f32);

    my $result = matrix_from_cardinal_f32(10, 0.001, -0.001, 1, 1);
    printf "a: %.17g\n", $result->{a};
    printf "b: %.17g\n", $result->{b};
    printf "c: %.17g\n", $result->{c};
    printf "d: %.17g\n", $result->{d};

See L</matrix_from_cardinal> for the full input table.

=head2 surface_seidel

Tells you how much one curved surface adds to each of the five main image errors. Use it to find which surface of a lens causes an error.

Call: C<< surface_seidel($curvature, $index_before, $index_after, $marginal, $chief) >>. Single precision: C<surface_seidel_f32> with the same arguments.

Inputs:

C<curvature>: Type: number. Unit: 1 / length. curvature of the surface, in 1 per your length unit. Limits: Finite.

C<index_before>: Type: number. Unit: none. index before the surface, above 0. Limits: none

C<index_after>: Type: number. Unit: none. index after the surface, above 0. Limits: none

C<marginal>: Type: Ray (hash reference). Unit: none. the marginal ray (a ray from the axis point at the edge of the opening), as height and slope. Limits: Finite.

C<chief>: Type: Ray (hash reference). Unit: none. the chief ray (a ray through the centre of the opening), as height and slope. Limits: Finite.

Result: A hash reference of type Seidel sums. Keys: C<spherical>, C<coma>, C<astigmatism>, C<petzval>, C<distortion>. The five Seidel sums for the surface.

Errors:

C<InvalidInput>: it fails when an input is not finite, an index is not above 0, or a sum is not finite. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(surface_seidel);

    my $result = surface_seidel(0.02, 1, 1.5, { height => 0.002, slope => 0.01 }, { height => -0.002, slope => 0.05 });
    printf "spherical: %.17g\n", $result->{spherical};
    printf "coma: %.17g\n", $result->{coma};
    printf "astigmatism: %.17g\n", $result->{astigmatism};
    printf "petzval: %.17g\n", $result->{petzval};
    printf "distortion: %.17g\n", $result->{distortion};

Printed result:

    spherical: 1.1218098062222222e-09
    coma: 5.5822328604444445e-09
    astigmatism: 2.7777724472888896e-08
    petzval: 9.5999999999999992e-11
    distortion: 1.3870231819377783e-07

Method: The third-order formulas of Seidel for a spherical surface.

=head2 surface_seidel_f32

This is the single precision twin of C<surface_seidel>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<surface_seidel>.

Call: C<< surface_seidel_f32($curvature, $index_before, $index_after, $marginal, $chief) >>.

Result: A hash reference of type Seidel sums. Keys: C<spherical>, C<coma>, C<astigmatism>, C<petzval>, C<distortion>. The five Seidel sums for the surface.

Example:

    use Math::RiceMath::Paraxial qw(surface_seidel_f32);

    my $result = surface_seidel_f32(0.02, 1, 1.5, { height => 0.002, slope => 0.01 }, { height => -0.002, slope => 0.05 });
    printf "spherical: %.17g\n", $result->{spherical};
    printf "coma: %.17g\n", $result->{coma};
    printf "astigmatism: %.17g\n", $result->{astigmatism};
    printf "petzval: %.17g\n", $result->{petzval};
    printf "distortion: %.17g\n", $result->{distortion};

See L</surface_seidel> for the full input table.

=head2 stop_shift_seidel

Tells you how the five image errors change when you move the aperture stop. Use it to find a better place for the stop.

Call: C<< stop_shift_seidel($sums, $e) >>. Single precision: C<stop_shift_seidel_f32> with the same arguments.

Inputs:

C<sums>: Type: Seidel sums (hash reference). Unit: none. the five Seidel sums for the first stop place. Limits: Finite.

C<e>: Type: number. Unit: none. the stop shift, a number without a unit. Limits: Finite.

Result: A hash reference of type Seidel sums. Keys: C<spherical>, C<coma>, C<astigmatism>, C<petzval>, C<distortion>. The five Seidel sums for the new stop place.

Errors:

C<InvalidInput>: it fails when an input is not finite, or a result is not finite. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(stop_shift_seidel);

    my $result = stop_shift_seidel({ spherical => 0.001, coma => 0.0005, astigmatism => 0.0002, petzval => 0.0003, distortion => 0.0001 }, 0.5);
    printf "spherical: %.17g\n", $result->{spherical};
    printf "coma: %.17g\n", $result->{coma};
    printf "astigmatism: %.17g\n", $result->{astigmatism};
    printf "petzval: %.17g\n", $result->{petzval};
    printf "distortion: %.17g\n", $result->{distortion};

Printed result:

    spherical: 0.001
    coma: 0.001
    astigmatism: 0.00095
    petzval: 0.00029999999999999997
    distortion: 0.0010500000000000002

Method: The chief ray is changed by C<e> times the marginal ray, and the sums follow from the Seidel shift formulas.

=head2 stop_shift_seidel_f32

This is the single precision twin of C<stop_shift_seidel>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<stop_shift_seidel>.

Call: C<< stop_shift_seidel_f32($sums, $e) >>.

Result: A hash reference of type Seidel sums. Keys: C<spherical>, C<coma>, C<astigmatism>, C<petzval>, C<distortion>. The five Seidel sums for the new stop place.

Example:

    use Math::RiceMath::Paraxial qw(stop_shift_seidel_f32);

    my $result = stop_shift_seidel_f32({ spherical => 0.001, coma => 0.0005, astigmatism => 0.0002, petzval => 0.0003, distortion => 0.0001 }, 0.5);
    printf "spherical: %.17g\n", $result->{spherical};
    printf "coma: %.17g\n", $result->{coma};
    printf "astigmatism: %.17g\n", $result->{astigmatism};
    printf "petzval: %.17g\n", $result->{petzval};
    printf "distortion: %.17g\n", $result->{distortion};

See L</stop_shift_seidel> for the full input table.

=head2 thin_lens_seidel

Tells you the five main image errors of one thin lens. Use it to choose the shape of a simple lens.

Call: C<< thin_lens_seidel($power, $lens_index, $shape, $position, $height, $lagrange) >>. Single precision: C<thin_lens_seidel_f32> with the same arguments.

Inputs:

C<power>: Type: number. Unit: 1 / length. power of the lens, in 1 per your length unit. Limits: Finite and not 0.

C<lens_index>: Type: number. Unit: none. index of the glass. Limits: Finite and above 1.

C<shape>: Type: number. Unit: none. the shape factor of the lens. Limits: Finite.

C<position>: Type: number. Unit: none. the object position factor. Limits: Finite.

C<height>: Type: number. Unit: length. marginal ray height at the lens, in your length unit. Limits: Finite.

C<lagrange>: Type: number. Unit: none. the Lagrange invariant of the system. Limits: Finite.

Result: A hash reference of type Seidel sums. Keys: C<spherical>, C<coma>, C<astigmatism>, C<petzval>, C<distortion>. The five Seidel sums for the lens.

Errors:

C<InvalidInput>: it fails when an input is not valid, or a sum is not finite. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(thin_lens_seidel);

    my $result = thin_lens_seidel(10, 1.5, 0.5, 0, 0.01, 0.001);
    printf "spherical: %.17g\n", $result->{spherical};
    printf "coma: %.17g\n", $result->{coma};
    printf "astigmatism: %.17g\n", $result->{astigmatism};
    printf "petzval: %.17g\n", $result->{petzval};
    printf "distortion: %.17g\n", $result->{distortion};

Printed result:

    spherical: 2.8333333333333332e-05
    coma: 8.3333333333333337e-06
    astigmatism: 9.9999999999999991e-06
    petzval: 6.6666666666666658e-06
    distortion: 0

Method: The thin lens formulas for the Seidel sums use the power, the index, the shape and the position.

=head2 thin_lens_seidel_f32

This is the single precision twin of C<thin_lens_seidel>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<thin_lens_seidel>.

Call: C<< thin_lens_seidel_f32($power, $lens_index, $shape, $position, $height, $lagrange) >>.

Result: A hash reference of type Seidel sums. Keys: C<spherical>, C<coma>, C<astigmatism>, C<petzval>, C<distortion>. The five Seidel sums for the lens.

Example:

    use Math::RiceMath::Paraxial qw(thin_lens_seidel_f32);

    my $result = thin_lens_seidel_f32(10, 1.5, 0.5, 0, 0.01, 0.001);
    printf "spherical: %.17g\n", $result->{spherical};
    printf "coma: %.17g\n", $result->{coma};
    printf "astigmatism: %.17g\n", $result->{astigmatism};
    printf "petzval: %.17g\n", $result->{petzval};
    printf "distortion: %.17g\n", $result->{distortion};

See L</thin_lens_seidel> for the full input table.

=head2 best_form_shape

Tells you the lens shape that gives the least spherical error. Use it to choose the curves of a simple lens.

Call: C<< best_form_shape($lens_index, $position) >>. Single precision: C<best_form_shape_f32> with the same arguments.

Inputs:

C<lens_index>: Type: number. Unit: none. index of the glass. Limits: Finite and above 1.

C<position>: Type: number. Unit: none. the object position factor. Limits: Finite.

Result: A number. The shape factor of the best lens.

Errors:

C<InvalidInput>: it fails when an input is not finite, C<lens_index> is not above 1, or the result is not finite. Read C<field> to see which input to correct.

C<NoValue>: the result has no finite value. Use smaller or other inputs.

Example:

    use Math::RiceMath::Paraxial qw(best_form_shape);

    my $result = best_form_shape(1.5, 0);
    printf "%.17g\n", $result;

Printed result:

    -0

Method: The shape that sets the spherical sum to its smallest value.

=head2 best_form_shape_f32

This is the single precision twin of C<best_form_shape>. It converts the inputs to binary32. The return type, inputs, limits and errors are the same as for C<best_form_shape>.

Call: C<< best_form_shape_f32($lens_index, $position) >>.

Result: A number. The shape factor of the best lens.

Example:

    use Math::RiceMath::Paraxial qw(best_form_shape_f32);

    my $result = best_form_shape_f32(1.5, 0);
    printf "%.17g\n", $result;

See L</best_form_shape> for the full input table.

=head1 ERRORS

A native failure throws an object of a subclass of
L<Math::RiceMath::Paraxial::Error>. Catch it with C<eval>. Save C<$@> at
once. Check the class with C<isa>.

=over 4

=item C<Math::RiceMath::Paraxial::Error::InvalidInput>

An input is outside its domain.

=item C<Math::RiceMath::Paraxial::Error::NoValue>

The inputs have no finite result.

=item C<Math::RiceMath::Paraxial::Error::NullPointer>

A required C pointer is null.

=item C<Math::RiceMath::Paraxial::Error::Panic>

The C boundary caught a panic.

=item C<Math::RiceMath::Paraxial::Error::UnknownError>

An unknown native error.

=item C<Math::RiceMath::Paraxial::Error::LibraryNotFound>

The shared library could not be loaded. This object has a C<reason> and no
native status.

=back

The error object has these methods:

=over 4

=item C<status>

The full C status code.

=item C<kind>

The low byte of the status code.

=item C<kind_name>

The name of the kind, for example C<invalid_input>.

=item C<position>

The zero-based index of the C argument, or undef. This can differ from
the Perl argument position. Perl supplies the C output and length arguments.

=item C<field>

The name of the input field that is wrong.

=item C<reason>

A short text that tells what is wrong.

=item C<expected>, C<found>, C<index>, C<expected_value>, C<found_value>

More detail. Each one is undef when the call gives no such detail.

=back

Each call owns its detail record. A later call does not change an error
object that you hold. The text form of the object joins the kind name, the
field and the reason with colons. A wrong number of arguments or a wrong
Perl structure can also raise an ordinary Perl error.

Set C<RICEMATH_PARAXIAL_LIB> to select a native library file. A missing
override throws C<LibraryNotFound> on the first call. Otherwise discovery
checks optional C<Alien::RiceMath>, installed
C<auto/share/dist/Math-RiceMath-Paraxial> folders under C<@INC>, optional
C<FFI::CheckLib>, system library paths, then the repository
C<target/release> folder. Linux uses C<.so>, macOS uses C<.dylib>, and
Windows uses C<.dll>. No optional module is a required dependency.

=head1 NUMBER TYPES AND ACCURACY

A number is a Perl number. A call without a suffix computes in binary64
(double precision). A call with the suffix C<_f32> converts the inputs to
binary32 (single precision). Numeric results are Perl numbers. Structured
results keep the hash or array form stated for each function.

An integer, a floating-point value or a numeric string is converted to the
C floating-point type by FFI::Platypus. These calls do not use exact integer
arithmetic or exact decimal arithmetic. A string does not increase the
precision. Use numeric values that meet the stated input domain.

A structure is a hash reference. A function does not change an input. The
result is a new hash. A pair of numbers is an array reference, also in list
context.

Use one length unit for all lengths, the vacuum wavelength, inverse length
for curvature and radians for angles. Light moves along increasing z.
Mirrors are unfolded.

The test suite compares every function with values from an independent
calculation made with high-precision arithmetic. It also compares the Perl
results, bit by bit, with the results of the Rust code for the same inputs.
The Perl module adds no rounding of its own. The largest errors for each
function are in the validation report:
L<https://github.com/ricemath/ricemath-paraxial/blob/main/docs/validation-report.json>

=head1 SEE ALSO

L<Math::RiceMath::Paraxial::Error>, L<Math::RiceMath::Paraxial::FFI>,
L<Math::RiceMath>, L<FFI::Platypus>.

Full documentation:
L<https://github.com/ricemath/ricemath-paraxial/blob/HEAD/docs/perl.md>

Project site: L<https://ricemath.com/>

=head1 SUPPORT

Report faults and ask questions at
L<https://github.com/ricemath/ricemath-paraxial/issues>.

This documentation is also at
L<https://metacpan.org/pod/Math::RiceMath::Paraxial>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. L<https://justanyone.com>

This library is free software. Use it under the terms of MIT OR Apache-2.0.

=cut
