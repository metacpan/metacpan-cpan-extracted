package Math::RiceMath::PlatesShells;

use 5.020;
use strict;
use warnings;

use Cwd            qw(abs_path);
use Exporter       qw(import);
use File::Basename qw(dirname);
use File::Spec;

our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my @functions = (
    [ circular_uniform   => 'rm_platesshells_circular_uniform',   [qw(plate edge a q r)],     5 ],
    [ annular_uniform    => 'rm_platesshells_annular_uniform',    [qw(plate edge a b q r)],   5 ],
    [ annular_inner_load => 'rm_platesshells_annular_inner_load', [qw(plate edge a b p r)],   5 ],
    [ circular_point     => 'rm_platesshells_circular_point',     [qw(plate edge a p r)],     5 ],
    [ circular_patch     => 'rm_platesshells_circular_patch',     [qw(plate edge a q c r)],   5 ],
    [ cylinder_edge      => 'rm_platesshells_cylinder_edge',      [qw(plate radius loads x)], 4 ],
    [ spherical_dome_weight => 'rm_platesshells_spherical_dome_weight', [qw(g radius phi)],   2 ],
    [ spherical_dome_snow   => 'rm_platesshells_spherical_dome_snow',   [qw(s radius phi)],   2 ],
    [ conical_roof_weight   => 'rm_platesshells_conical_roof_weight',   [qw(g alpha s)],      2 ],
    [   levy_simply_supported => 'rm_platesshells_levy_simply_supported',
        [qw(plate size q at terms)], 'Moments'
    ],
    [ levy_clamped => 'rm_platesshells_levy_clamped', [qw(plate size q at terms)],     'Moments' ],
    [ sphere_pressure    => 'rm_platesshells_sphere_pressure',    [qw(p radius)],      2 ],
    [ cylinder_pressure  => 'rm_platesshells_cylinder_pressure',  [qw(p radius)],      2 ],
    [ cone_pressure      => 'rm_platesshells_cone_pressure',      [qw(p alpha r0)],    2 ],
    [ ellipsoid_pressure => 'rm_platesshells_ellipsoid_pressure', [qw(p a b phi)],     2 ],
    [ torus_pressure     => 'rm_platesshells_torus_pressure',     [qw(p a r0 phi)],    2 ],
    [ navier_uniform => 'rm_platesshells_navier_uniform', [qw(plate size q at terms)], 'Moments' ],
    [   navier_patch => 'rm_platesshells_navier_patch',
        [qw(plate size q patch at terms)], 'Moments'
    ],
    [ navier_point => 'rm_platesshells_navier_point', [qw(plate size p load at terms)], 'Moments' ],
);

for my $row (@functions) {
    for my $single ( 0, 1 ) {
        my ( $name, $c_name, $args, $shape ) = @{$row};
        my $suffix = $single ? '_f32' : q{};
        my $public = $name . $suffix;
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install names from the fixed API table.
        no strict 'refs';
        *{$public} = sub {
            require Math::RiceMath::PlatesShells::FFI;
            my $call = Math::RiceMath::PlatesShells::FFI::binding( $c_name . $suffix,
                $args, $shape, $single );
            return $call->(@_);
        };
        push @EXPORT_OK, $name . $suffix;
    }
}

my $releases = 'https://github.com/ricemath/ricemath-plates-shells/releases';

sub library_filenames {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_plates_shells_capi.dll libricemath_plates_shells_capi.dll)
        if $os eq 'MSWin32';
    return ('libricemath_plates_shells_capi.dylib') if $os eq 'darwin';
    return ('libricemath_plates_shells_capi.so');
}

sub _not_found {
    my ($detail) = @_;
    require Math::RiceMath::PlatesShells::Error;
    return Math::RiceMath::PlatesShells::Error::LibraryNotFound->throw(
              message => 'Library not found: set RICEMATH_PLATES_SHELLS_LIB to the path of '
            . join( q{ or }, library_filenames() )
            . ". $detail Prebuilt archives: $releases" );
}

sub _first_in {
    my ( $dirs, $names ) = @_;
    for my $dir ( @{$dirs} ) {
        next if !defined $dir || $dir eq q{};
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub _path_dirs {
    my ($os) = @_;
    my $sep  = $os eq 'MSWin32' ? ';' : ':';
    my @vars = qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    push @vars, 'PATH' if $os eq 'MSWin32';
    return map { split /\Q$sep\E/xms, $ENV{$_} // q{} } @vars;
}

sub _alien_path {
    my $found = eval {
        require Alien::RiceMath;
        my @libs = grep { defined $_ && -f $_ } Alien::RiceMath->dynamic_libs;
        $libs[0];
    };
    return $found if defined $found && -f $found;
    return;
}

sub _checklib_path {
    my $found = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_plates_shells_capi' );
    };
    return $found if defined $found && -f $found;
    return;
}

sub find_library {
    my $os    = $^O;
    my @names = library_filenames($os);
    my $env   = $ENV{RICEMATH_PLATES_SHELLS_LIB};
    if ( defined $env && $env ne q{} ) {
        return $env if -f $env;
        return _not_found("RICEMATH_PLATES_SHELLS_LIB=$env does not exist.");
    }
    my $path = _alien_path();
    return $path if defined $path;
    my @share
        = map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-PlatesShells' ) }
        grep { !ref } @INC;
    $path = _first_in( \@share, \@names );
    return $path if defined $path;
    $path = _checklib_path();
    return $path if defined $path;
    $path
        = _first_in( [ _path_dirs($os), qw(/usr/local/lib /usr/lib /opt/homebrew/lib) ], \@names );
    return $path if defined $path;
    my $root = abs_path(__FILE__);
    $root = dirname($root) for 1 .. 5;
    $path = _first_in( [ File::Spec->catdir( $root, 'target', 'release' ) ], \@names );
    return $path if defined $path;
    return _not_found('No native library was found.');
}

1;

__END__

=head1 NAME

Math::RiceMath::PlatesShells - Deflections, moments and forces in thin plates and shells

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::PlatesShells qw(circular_uniform navier_uniform sphere_pressure_f32);
    my $plate = { e => 2e11, h => 0.02, nu => 0.3 };
    my $circle = circular_uniform( $plate, 0, 1, 1000, 0 );
    printf "circular: w=%.15g mr=%.15g\n", $circle->{w}, $circle->{mr};
    my $rectangle = navier_uniform( $plate, [ 2, 3 ], 1000, [ 1, 1.5 ], 25 );
    printf "navier: w=%.15g mx=%.15g\n", $rectangle->{w}, $rectangle->{mx};
    my $sphere = sphere_pressure_f32( 1e5, 2 );
    printf "sphere_f32: meridian=%.6g hoop=%.6g\n", $sphere->{n_meridian}, $sphere->{n_hoop};

=head1 DESCRIPTION

This library calculates deflections, slopes, moments and shear forces in thin plates. It also
calculates membrane forces in thin shells and edge bending of a long cylinder. It uses linear
elastic, isotropic material and small deflections. It calls the verified Rust core through the
ricemath-plates-shells-capi C shared library via L<FFI::Platypus>. The Perl binding has no mechanics
formulas. Use one consistent unit system. Give angles in radians. Get prebuilt native binaries at
L<https://github.com/ricemath/ricemath-plates-shells/releases>. Set C<RICEMATH_PLATES_SHELLS_LIB> to
select a shared library by its full path.

=head1 INSTALLATION

Install the prebuilt ricemath-plates-shells-capi shared library from
L<https://github.com/ricemath/ricemath-plates-shells/releases>. Set C<RICEMATH_PLATES_SHELLS_LIB> to
its full path, or install it in a system library path. Then install the Perl module:

    cpanm Math::RiceMath::PlatesShells

Use Perl 5.20 or later and FFI::Platypus 2.00 or later. C<cpanm> installs FFI::Platypus for you. The
CPAN distribution does not bundle the C library. The library loads on the first calculation call.

=head1 EXPORTS

Nothing is exported by default. Import names from C<@EXPORT_OK>:

    use Math::RiceMath::PlatesShells qw(circular_uniform sphere_pressure);

All functions below are in C<@EXPORT_OK>. The unsuffixed form uses C<double>. The C<_f32> form uses
C<float>. C<find_library> and C<library_filenames> are loader helpers, not optional exports.

=head1 FUNCTIONS

All arguments are positional. Physical numeric inputs must be finite. C<plate> is C<{ e => E, h =>
h, nu => nu }> with positive modulus C<e> and thickness C<h>. Poisson's ratio C<nu> is in (-1, 0.5].
Rigidity must be finite and positive. C<edge> is 0 for simply supported or 1 for clamped. Arrays are
array references. Results are new hash references of ordinary Perl numbers. Units follow the input
units. Deflection follows the load sign. Positive membrane force is tension; negative is
compression.

Circular and annular results have C<w> (deflection), C<slope>, C<mr> (radial moment), C<mt>
(tangential moment) and C<shear> (shear force). Rectangular results have C<w>, C<mx>, C<my> (bending
moments) and C<mxy> (twisting moment). Membrane results have C<n_meridian> and C<n_hoop> (forces per
unit length). Cylinder edge results have C<w>, C<slope>, C<mx> and C<qx> (shear force).

Every numeric call throws C<Math::RiceMath::PlatesShells::Error::InvalidInput> for an invalid plate,
nonfinite input, domain violation or checked numeric failure. See L</ERRORS> for shared failures and
error accessors. Series calls return only the requested partial sum. C<terms> is an integer in [1,
4294967295]. There is no automatic convergence rule. Examples use C<$plate = { e => 210e9, h =>
0.02, nu => 0.3 }> where needed. Import each function before use. Each C<_f32> form has the same
arguments, limits, result keys and errors as its linked double form. Its inputs and results use
C<float> rounding.

=head2 circular_uniform

Bending of a solid round plate under uniform pressure. C<circular_uniform( plate, edge, a, q, r )>.
C<a> is the radius and must be positive. C<q> is finite pressure. C<r> is in [0, a]. Returns the
circular result.

    print circular_uniform( $plate, 0, 1.5, 10000, 0.5 )->{w}, "\n";

=head2 circular_uniform_f32

C<float> form of L</circular_uniform>. Example: C<circular_uniform_f32( $plate, 0, 1.5,
10000, 0.5 )>.

=head2 circular_point

Bending of a solid round plate under a central force. C<circular_point( plate, edge, a, p, r )>.
C<a> is the positive radius. C<p> is the finite total force at the centre. C<r> is in (0, a]. The
centre is singular and is excluded. Returns the circular result.

    print circular_point( $plate, 0, 1.5, 5000, 0.5 )->{w}, "\n";

=head2 circular_point_f32

C<float> form of L</circular_point>. Example: C<circular_point_f32( $plate, 0, 1.5, 5000,
0.5 )>.

=head2 circular_patch

Bending of a solid round plate under pressure on a central disk. C<circular_patch( plate, edge, a,
q, c, r )>. C<a> is the positive plate radius. C<q> is finite pressure on the central disk. Its
radius C<c> is in (0, a]. C<r> is in [0, a]. Returns the circular result.

    print circular_patch( $plate, 1, 1.5, 10000, 0.4, 0.5 )->{w}, "\n";

=head2 circular_patch_f32

C<float> form of L</circular_patch>. Example: C<circular_patch_f32( $plate, 1, 1.5, 10000,
0.4, 0.5 )>.

=head2 annular_uniform

Bending of a ring plate under uniform pressure. C<annular_uniform( plate, edge, a, b, q, r )>. C<a>
is the positive outer radius. C<b> is the inner radius in (0, a). C<q> is finite pressure. C<r> is
in [b, a]. The inner edge is free. C<edge> sets the outer support. Returns the circular result.

    print annular_uniform( $plate, 0, 1.5, 0.3, 10000, 0.8 )->{w}, "\n";

=head2 annular_uniform_f32

C<float> form of L</annular_uniform>. Example: C<annular_uniform_f32( $plate, 0, 1.5, 0.3,
10000, 0.8 )>.

=head2 annular_inner_load

Bending of a ring plate under a load on its inner edge. C<annular_inner_load( plate, edge, a, b, p,
r )>. C<a> is the positive outer radius. C<b> is the inner radius in (0, a). C<p> is the finite
total force on the inner edge, not force per length. C<r> is in [b, a]. The inner edge is free.
C<edge> sets the outer support. Returns the circular result. Throws C<InvalidInput> outside these
limits.

    print annular_inner_load( $plate, 0, 1.5, 0.3, 500, 0.8 )->{w}, "\n";

=head2 annular_inner_load_f32

C<float> form of L</annular_inner_load>. Example: C<annular_inner_load_f32( $plate, 0, 1.5,
0.3, 500, 0.8 )>.

=head2 cylinder_edge

Bending near the loaded end of a long thin cylinder. C<cylinder_edge( plate, radius, loads, x )>.
C<plate> describes the wall material and thickness. C<radius> is positive. C<loads> is C<[m0, q0]>:
finite end moment and shear per unit circumference. C<x> is the nonnegative distance from the loaded
end. Returns the cylinder edge result.

    print cylinder_edge( $plate, 1, [ 100, 50 ], 0.2 )->{w}, "\n";

=head2 cylinder_edge_f32

C<float> form of L</cylinder_edge>. Example: C<cylinder_edge_f32( $plate, 1, [ 100, 50 ],
0.2 )>.

=head2 spherical_dome_weight

Membrane forces of a spherical dome under its own weight. C<spherical_dome_weight( g, radius, phi
)>. C<g> is finite weight per area of dome skin. Downward weight is positive. C<radius> is positive.
C<phi> is the angle from the top in [0, pi). Returns the membrane result.

    print spherical_dome_weight( 1000, 10, 0.5 )->{n_hoop}, "\n";

=head2 spherical_dome_weight_f32

C<float> form of L</spherical_dome_weight>. Example: C<spherical_dome_weight_f32( 1000, 10,
0.5 )>.

=head2 spherical_dome_snow

Membrane forces of a spherical dome under snow. C<spherical_dome_snow( s, radius, phi )>. C<s> is
finite load per area of ground. C<radius> is positive. C<phi> is the angle from the top in [0,
pi/2]. Returns the membrane result.

    print spherical_dome_snow( 800, 10, 0.5 )->{n_hoop}, "\n";

=head2 spherical_dome_snow_f32

C<float> form of L</spherical_dome_snow>. Example: C<spherical_dome_snow_f32( 800, 10, 0.5
)>.

=head2 conical_roof_weight

Membrane forces of a conical roof under its own weight. C<conical_roof_weight( g, alpha, s )>. C<g>
is finite weight per area of roof skin. C<alpha> is the half angle at the tip in [0, pi/2). C<s> is
the nonnegative distance from the tip along the roof surface. Returns the membrane result.

    print conical_roof_weight( 1000, 0.5, 4 )->{n_hoop}, "\n";

=head2 conical_roof_weight_f32

C<float> form of L</conical_roof_weight>. Example: C<conical_roof_weight_f32( 1000, 0.5, 4
)>.

=head2 levy_simply_supported

Levy series for uniform pressure on a rectangle with four simply supported edges.
C<levy_simply_supported( plate, size, q, at, terms )>. C<size> is C<[a, b]> with positive side
lengths. C<q> is finite pressure. C<at> is C<[x, y]> with x in [0, a] and y in [-b/2, b/2]. All
edges are simply supported. Returns the rectangular result.

    print levy_simply_supported( $plate, [ 2, 3 ], 1000, [ 1, 0.5 ], 25 )->{w}, "\n";

=head2 levy_simply_supported_f32

C<float> form of L</levy_simply_supported>. Example: C<levy_simply_supported_f32( $plate, [
2, 3 ], 1000, [ 1, 0.5 ], 25 )>.

=head2 levy_clamped

Levy series for uniform pressure with the edges y = +/-b/2 clamped. C<levy_clamped( plate, size, q,
at, terms )>. C<size> is C<[a, b]> with positive side lengths. C<q> is finite pressure. C<at> is
C<[x, y]> with x in [0, a] and y in [-b/2, b/2]. The edges at y = -b/2 and y = b/2 are clamped. The
other edges are simply supported. Returns the rectangular result.

    print levy_clamped( $plate, [ 2, 3 ], 1000, [ 1, 0.5 ], 25 )->{w}, "\n";

=head2 levy_clamped_f32

C<float> form of L</levy_clamped>. Example: C<levy_clamped_f32( $plate, [ 2, 3 ], 1000, [ 1,
0.5 ], 25 )>.

=head2 sphere_pressure

Membrane forces of a sphere under internal pressure. C<sphere_pressure( p, radius )>. C<p> is finite
internal pressure. C<radius> is the positive sphere radius. The two membrane forces are equal.
Returns the membrane result.

    print sphere_pressure( 100000.0, 2 )->{n_hoop}, "\n";

=head2 sphere_pressure_f32

C<float> form of L</sphere_pressure>. Example: C<sphere_pressure_f32( 100000.0, 2 )>.

=head2 cylinder_pressure

Membrane forces of a closed cylinder under internal pressure. C<cylinder_pressure( p, radius )>.
C<p> is finite internal pressure. C<radius> is the positive cylinder radius. The cylinder has closed
ends. The hoop force is twice the axial force. Returns the membrane result.

    print cylinder_pressure( 100000.0, 2 )->{n_hoop}, "\n";

=head2 cylinder_pressure_f32

C<float> form of L</cylinder_pressure>. Example: C<cylinder_pressure_f32( 100000.0, 2 )>.

=head2 cone_pressure

Membrane forces of a cone under internal pressure. C<cone_pressure( p, alpha, r0 )>. C<p> is finite
internal pressure. C<alpha> is the half angle at the tip in [0, pi/2). C<r0> is the positive radius
of the ring where the result is needed. Returns the membrane result.

    print cone_pressure( 100000.0, 0.5, 1.2 )->{n_hoop}, "\n";

=head2 cone_pressure_f32

C<float> form of L</cone_pressure>. Example: C<cone_pressure_f32( 100000.0, 0.5, 1.2 )>.

=head2 ellipsoid_pressure

Membrane forces of an ellipsoid of revolution under internal pressure. C<ellipsoid_pressure( p, a,
b, phi )>. C<p> is finite internal pressure. C<a> is the positive equatorial radius. C<b> is the
positive half height. C<phi> is the angle between the wall normal and the axis in [0, pi]. Returns
the membrane result.

    print ellipsoid_pressure( 100000.0, 2, 1, 0.7 )->{n_hoop}, "\n";

=head2 ellipsoid_pressure_f32

C<float> form of L</ellipsoid_pressure>. Example: C<ellipsoid_pressure_f32( 100000.0, 2, 1,
0.7 )>.

=head2 torus_pressure

Membrane forces of a torus under internal pressure. C<torus_pressure( p, a, r0, phi )>. C<p> is
finite internal pressure. C<a> is the positive tube radius. C<r0> is the radius from the ring axis
to the tube centre and must exceed a. C<phi> is any finite angle around the tube. Returns the
membrane result.

    print torus_pressure( 100000.0, 0.5, 2, 0.7 )->{n_hoop}, "\n";

=head2 torus_pressure_f32

C<float> form of L</torus_pressure>. Example: C<torus_pressure_f32( 100000.0, 0.5, 2, 0.7
)>.

=head2 navier_uniform

Navier series for uniform pressure on a simply supported rectangle. C<navier_uniform( plate, size,
q, at, terms )>. C<size> is C<[a, b]> with positive side lengths. C<q> is finite pressure. C<at> is
C<[x, y]> with x in [0, a] and y in [0, b]. All edges are simply supported. Returns the rectangular
result.

    print navier_uniform( $plate, [ 2, 3 ], 1000, [ 1, 1.5 ], 25 )->{w}, "\n";

=head2 navier_uniform_f32

C<float> form of L</navier_uniform>. Example: C<navier_uniform_f32( $plate, [ 2, 3 ], 1000,
[ 1, 1.5 ], 25 )>.

=head2 navier_patch

Navier series for pressure on a patch of a simply supported rectangle. C<navier_patch( plate, size,
q, patch, at, terms )>. C<size> is C<[a, b]> with positive side lengths. C<q> is finite pressure on
the patch. C<patch> is C<[xi, eta, u, v]>: centre and full side lengths. The sides u and v must be
positive. The whole patch must be inside the plate. C<at> is C<[x, y]> with x in [0, a] and y in [0,
b]. All edges are simply supported. Returns the rectangular result.

    print navier_patch( $plate, [ 2, 3 ], 1000, [ 1, 1.5, 0.5, 0.4 ], [ 1, 1.5 ], 25 )->{w}, "\n";

=head2 navier_patch_f32

C<float> form of L</navier_patch>. Example: C<navier_patch_f32( $plate, [ 2, 3 ], 1000, [ 1,
1.5, 0.5, 0.4 ], [ 1, 1.5 ], 25 )>.

=head2 navier_point

Navier series for a point force on a simply supported rectangle. C<navier_point( plate, size, p,
load, at, terms )>. C<size> is C<[a, b]> with positive side lengths. C<p> is finite total force.
C<load> and C<at> are C<[x, y]> with x in [0, a] and y in [0, b]. All edges are simply supported.
Use more terms near the load. Returns the rectangular result.

    print navier_point( $plate, [ 2, 3 ], 5000, [ 1, 1.5 ], [ 0.8, 1.2 ], 25 )->{w}, "\n";

=head2 navier_point_f32

C<float> form of L</navier_point>. Example: C<navier_point_f32( $plate, [ 2, 3 ], 5000, [ 1,
1.5 ], [ 0.8, 1.2 ], 25 )>.

=head1 ERRORS

Catch a failed call with C<eval>. Save C<$@> at once. Use C<< $error->isa >> to check the class. The
following classes inherit from L<Math::RiceMath::PlatesShells::Error>:

C<Math::RiceMath::PlatesShells::Error::InvalidInput>: A core input check fails. Correct the argument
named by C<field>.

C<Math::RiceMath::PlatesShells::Error::NullPointer>: The C boundary receives a required null
pointer.

C<Math::RiceMath::PlatesShells::Error::Panic>: The C boundary catches a Rust panic.

C<Math::RiceMath::PlatesShells::Error::UnknownError>: The C library reports an unknown error.
Unrecognized kinds also use this class.

C<Math::RiceMath::PlatesShells::Error::LibraryNotFound>: Library discovery finds no file, or the
explicit override path does not exist. It has a message and no numeric details.

C<Math::RiceMath::PlatesShells::Error::Ok>: The detail decoder can represent a successful C status
with this class. A successful calculation does not throw it.

C<status> is the full C status. C<kind> and C<kind_name> give its kind and name. C<field> and
C<reason> give the invalid argument and the reason. C<position> is the argument index from zero; -1
means unknown. C<expected>, C<found>, C<index>, C<expected_value> and C<found_value> return numeric
details, or C<undef> when not set. An invalid plate field has the position of C<plate>. The fields
C<m0> and C<q0> have the position of C<loads>. C<message> gives the text used when the object
becomes a string. C<throw> raises an instance from named fields. C<from_detail> constructs an object
from a C detail record.

Wrong argument counts raise a Perl usage error. FFI loading or conversion can also raise Perl
errors.

=head1 NUMBER TYPES AND ACCURACY

Names without a suffix use C<double> (64 bits). Names ending in C<_f32> use C<float> (32 bits). Perl
gives and takes ordinary numbers in both cases. Use the double form when you can. Counts and edge
codes stay integers. C<terms> is an unsigned 32-bit integer from 1 through 4294967295. C<edge> is
the integer 0 or 1. Supply these integer values exactly. There is no arbitrary precision integer or
decimal string interface. A numeric string passed through FFI does not preserve arbitrary precision.
Physical values use the selected floating point type and its rounding.

The reference calculations use 60 digits for the same formulas and partial sums. The largest
measured difference is 80.20 units of rounding for float64 and 58.97 for float32. These are measured
test results, not a bound for all inputs. Each reference row has its own limit C<|y - o| <= k * eps
* scale>. Here C<eps> is the rounding unit of the type. The Perl results keep the C library results
bit for bit in both precisions. Series accuracy refers to the requested partial sum, not the
infinite series.

=head1 SEE ALSO

L<Math::RiceMath::PlatesShells::Error>, L<Math::RiceMath::PlatesShells::FFI>, L<FFI::Platypus>,
L<Math::RiceMath>, L<https://github.com/ricemath/ricemath-plates-shells/blob/HEAD/docs/perl.md>,
L<https://github.com/ricemath/ricemath-plates-shells/blob/HEAD/docs/c-api.md>, and
L<https://ricemath.com/>.

=head1 SUPPORT

Report problems at L<https://github.com/ricemath/ricemath-plates-shells/issues>. Read the module
page at L<https://metacpan.org/pod/Math::RiceMath::PlatesShells>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See the LICENSE
file in this distribution. L<https://justanyone.com> is the home page of Kevin J. Rice.

=cut
