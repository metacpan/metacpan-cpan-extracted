package Math::RiceMath::Frame;

use 5.020;
use strict;
use warnings;
our $VERSION = 'v0.2.0';
use Carp           qw(croak);
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use Exporter 'import';
use Math::RiceMath::Frame::FFI;
use Math::RiceMath::Frame::UncertainTable;
our @EXPORT_OK;
my $repository_root = dirname( abs_path(__FILE__) );
$repository_root = dirname($repository_root) for 1 .. 4;

# Discovery stays lazy so documentation tools need no native installation.
sub library_names {
    my ($platform) = @_;
    return qw(ricemath_frame_capi.dll libricemath_frame_capi.dll) if $platform eq 'MSWin32';
    return 'libricemath_frame_capi.dylib'                         if $platform eq 'darwin';
    return 'libricemath_frame_capi.so';
}

sub find_library {
    my ( $dirs, $names ) = @_;
    for my $dir ( @{$dirs} ) {
        next if ref $dir || !length $dir;
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return abs_path($path) if -f $path;
        }
    }
    return;
}

sub optional_library {
    my ($alien) = @_;
    my @paths;
    my $ok;
    if ($alien) {
        $ok = eval { require Alien::RiceMath; @paths = Alien::RiceMath->dynamic_libs; 1; };
    }
    else {
        $ok = eval {
            require FFI::CheckLib;
            @paths = FFI::CheckLib::find_lib( lib => 'ricemath_frame_capi' );
            1;
        };
    }
    return if !$ok;
    for my $path (@paths) {
        return abs_path($path) if defined $path && -f $path;
    }
    return;
}

sub library_missing {
    my ($names) = @_;
    croak
        bless { message => 'C library missing: RICEMATH_FRAME_LIB='
            . ( $ENV{RICEMATH_FRAME_LIB} // q{} )
            . '; expected '
            . join( q{ or }, @{$names} )
            . '; install https://github.com/ricemath/ricemath-frame/releases' },
        'Math::RiceMath::Frame::Error::LibraryNotFound';
}

sub library_path {
    my @names = library_names($^O);
    if ( defined $ENV{RICEMATH_FRAME_LIB} && length $ENV{RICEMATH_FRAME_LIB} ) {
        return abs_path( $ENV{RICEMATH_FRAME_LIB} ) if -f $ENV{RICEMATH_FRAME_LIB};
        library_missing( \@names );
    }
    my @share = map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Frame) ) }
        grep { !ref } @INC;
    my $variable
        = $^O eq 'MSWin32' ? 'PATH'
        : $^O eq 'darwin'  ? 'DYLD_LIBRARY_PATH'
        :                    'LD_LIBRARY_PATH';
    my $separator = $^O eq 'MSWin32' ? qr/;/msx : qr/:/msx;
    my @dirs      = (
        split( $separator, $ENV{$variable} // q{} ),
        qw(/usr/local/lib /usr/lib /opt/homebrew/lib)
    );
    my $path = optional_library(1) // find_library( \@share, \@names ) // optional_library(0)
        // find_library( \@dirs,                                                          \@names )
        // find_library( [ File::Spec->catdir( $repository_root, 'target', 'release' ) ], \@names );
    return $path if defined $path;
    library_missing( \@names );
    return;
}

my @functions = (
    [ 'frame_local_stiffness',            'e a i l',                                  36 ],
    [ 'frame_global_stiffness',           'e a i start end',                          36 ],
    [ 'truss_global_stiffness',           'e a start end',                            16 ],
    [ 'frame_local_geometric_stiffness',  'n l',                                      36 ],
    [ 'frame_global_geometric_stiffness', 'n start end',                              36 ],
    [ 'fef_uniform',                      'w l',                                      6 ],
    [ 'fef_partial_uniform',              'w a b l',                                  6 ],
    [ 'fef_point',                        'p a l',                                    6 ],
    [ 'fef_couple',                       'm a l',                                    6 ],
    [ 'ldlt_solve',                       'a b',                                      0 ],
    [ 'work_len',                         'n',                                        1 ],
    [ 'check_slices',                     'n work disp react',                        1 ],
    [ 'local_load',                       'qx qy start end',                          2 ],
    [ 'projected_load',                   'qy start end',                             2 ],
    [ 'released_local_stiffness',         'e a i l release',                          36 ],
    [ 'timoshenko_local_stiffness',       'e g a a_shear i l',                        36 ],
    [ 'timoshenko_global_stiffness',      'e g a a_shear i start end',                36 ],
    [ 'released_fixed_end',               'l fef release',                            6 ],
    [ 'spring_local_stiffness',           'e a i l k1 k2',                            36 ],
    [ 'spring_fixed_end',                 'e i l k1 k2 fef',                          6 ],
    [ 'frame_solve',                      'frame work disp react',                    0 ],
    [ 'member_end_forces',                'frame disp out',                           0 ],
    [ 'frame_solve_with_axial',           'frame axial work disp react',              0 ],
    [ 'frame_solve_p_delta',              'frame max_iter tol axial work disp react', 0 ],
    [ 'frame_solve_prescribed',           'frame prescribed work disp react',         0 ],
    [ 'fef_thermal',                      'e a i alpha dt dt_grad depth',             6 ],
    [ 'truss_solve',                      'truss work disp react',                    0 ],
    [ 'bar_forces',                       'truss disp out',                           0 ],
    [ 'truss_solve_imposed',              'truss strain prescribed work disp react',  0 ],
    [ 'bar_forces_imposed',               'truss strain disp out',                    0 ],
    [ 'fef_linear',                       'w1 w2 a b l',                              6 ],
    [ 'fef_axial_uniform',                'n l',                                      6 ],
    [ 'fef_axial_point',                  'p a l',                                    6 ],
    [ 'section_forces',                   'q w n l x',                                3 ],
    [ 'section_deflection',               'd e i w l x',                              2 ],
    [ 'section_forces_point',             'q p a l x',                                3 ],
    [ 'section_forces_linear',            'q w1 w2 a b l x',                          3 ],
    [ 'section_forces_couple',            'q m a l x',                                3 ],
    [ 'section_deflection_point',         'd e i p a l x',                            2 ],
    [ 'section_deflection_couple',        'd e i m a l x',                            2 ],
    [ 'section_deflection_linear',        'd e i load l x',                           2 ],
    [ 'frame3d_rotation',                 'start end up',                             9 ],
    [ 'frame3d_local_stiffness',          'e g area iy iz j l',                       144 ],
    [ 'frame3d_global_stiffness',         'e g area iy iz j start end up',            144 ],
    [ 'frame3d_amplify_p_delta_af',       'first_order p p_cr',                       1 ],
    [ 'frame3d_combine',                  'cases factors',                            0 ],
);

for my $row (@functions) {
    my ( $base, $args, $length ) = @{$row};
    for my $single ( 0, 1 ) {
        my $name  = $base . ( $single ? '_f32' : q{} );
        my $cname = 'rm_frame_' . ( $base eq 'work_len' ? $base : $name );
        push @EXPORT_OK, $name;
        Math::RiceMath::Frame::FFI::arguments( $name, $args );
        my $call;
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install table entries by public name.
        my $measured = !$single && exists $Math::RiceMath::Frame::UncertainTable::TABLE{$base};
        my $uncertain;
        *{$name} = sub {
            if ($measured) {
                for my $arg (@_) {
                    next if !ref $arg;
                    $uncertain //= Math::RiceMath::Frame::FFI::uncertain_binding($base);
                    return $uncertain->(@_);
                }
            }
            $call //= Math::RiceMath::Frame::FFI::binding( $name, $cname, $args, $length, $single );
            return $call->(@_);
        };
    }
}

# Inclined supports and banded storage take arrays with lengths, not fixed records.
for my $base (
    qw(inclined_rotation inclined_restrain inclined_restore half_bandwidth band_from_dense band_ldlt_solve)
    )
{
    for my $name ( $base, "${base}_f32" ) {
        push @EXPORT_OK, $name;
        my $call;
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install entries by public name.
        *{$name} = sub {
            $call //= Math::RiceMath::Frame::FFI::skew_band_binding($name);
            return $call->(@_);
        };
    }
}

1;

__END__

=encoding UTF-8

=head1 NAME

Math::RiceMath::Frame - Calculate plane frame and truss movements and forces

=head1 VERSION

Version v0.2.0.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Frame qw(work_len fef_uniform local_load);
    print "work numbers: ", work_len(6), "\n";
    my $forces = fef_uniform(-10, 4);
    print "end forces: ", join(" ", @{$forces}), "\n";
    my $load = local_load(3, -10, [0, 0], [4, 0]);
    print "along, across: ", join(" ", @{$load}), "\n";

=head1 DESCRIPTION

This library calculates displacements, reactions and member forces of plane frames and trusses. It calls the verified Rust core through the C<ricemath-frame-capi> C shared library with L<FFI::Platypus>. It calculates mechanics only. It does not check whether a design is safe. Use one consistent set of units. A qualified person must check the results.

=head1 INSTALLATION

Use Perl 5.20 or later and FFI::Platypus 2.00 or later. Install the prebuilt C<ricemath-frame-capi> shared library for your platform from L<https://github.com/ricemath/ricemath-frame/releases>. Set C<RICEMATH_FRAME_LIB> to the path of the shared library. Then run C<cpanm Math::RiceMath::Frame>. Native discovery supports Linux C<.so>, macOS C<.dylib> and Windows C<.dll>. An explicit C<RICEMATH_FRAME_LIB> takes priority. A missing explicit path fails. Without it, discovery checks optional Alien::RiceMath, installed share directories, optional FFI::CheckLib, system paths, then the repository release directory. The native library loads on the first function call.

=head1 EXPORTS

Nothing is exported by default. C<@EXPORT_OK> lists the optional imports. Import each function that you use, as in the SYNOPSIS.

=head1 FUNCTIONS

Plain function names use f64. Each C<_f32> twin uses f32 for floating-point values. Counts stay integers. All calls can throw the loading and binding errors in L</ERRORS>. The entries below name the core errors for each function. Numeric inputs must be finite. Points and vectors are array references. Matrices are flat arrays in row order. End forces use C<[N1, V1, M1, N2, V2, M2]>. End movements use C<[u1, v1, theta1, u2, v2, theta2]>. Local x goes from start to end. Local y is x turned by +90 degrees. Global X points right. Global Y points up. Counterclockwise turns are positive. Rotations are in radians. Release codes are 0 neither, 1 start, 2 end, 3 both.

Models are hash references of record arrays: C<nodes =E<gt> [[x, y], ...]>, C<bars =E<gt> [[start, end, e, area], ...]> (truss), C<members =E<gt> [[start, end, e, area, inertia, release], ...]> (frame), C<supports =E<gt> [[node, fix_x, fix_y, fix_r, kx, ky, kr], ...]>, C<loads =E<gt> [[node, fx, fy, moment], ...]>, C<member_loads =E<gt> [[member, N1, V1, M1, N2, V2, M2], ...]> (frame). Missing groups are empty. Indices start at zero and must name existing records. Coordinates and loads must be finite. Modulus, area and inertia must be positive. Member endpoints must differ. Fix flags are 0 or 1. Springs are finite and nonnegative. A component cannot be both fixed and on a spring. Supports at the same node combine. Truss rotational fields must be zero. Member loads add. The frame solver applies the member releases to those loads. For a frame, C<n = 3 * number_of_nodes>. For a truss, C<n = 2 * number_of_nodes>. Work needs at least C<n * (n + 1)> entries. Displacement and reaction arrays need exactly n entries. Frame entries are C<[ux, uy, rz]> per node. Truss entries are C<[ux, uy]> per node. Use distinct arrays for distinct arguments. Solver buffers can change on error. Do not use a partial result as a successful solve.

Model examples below use this setup. Import the functions named in each example.

    my $frame = { nodes => [[0, 0], [4, 0]], members => [[0, 1, 200000000, 0.004, 8e-05, 0]], supports => [[0, 1, 1, 1, 0, 0, 0]], loads => [[1, 0, -10, 5]], };
    my $truss = { nodes => [[0, 0], [3, 0], [3, 4]], bars => [[0, 1, 200000000, 0.002], [1, 2, 200000000, 0.002], [0, 2, 200000000, 0.002]], supports => [[0, 1, 1, 0, 0, 0, 0], [1, 0, 1, 0, 0, 0, 0]], loads => [[2, 10, 0, 0]], };
    my @disp = (0) x 6; my @react = (0) x 6; my @work = (0) x 42;

=head2 frame_local_stiffness

Call: C<frame_local_stiffness( $e, $a, $i, $l )>. Tells you how stiff one beam is, in the axes of the beam. Use it when you want the stiffness of a single beam of known length and material. B<Inputs:> C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$a>: cross-section area (number; length squared); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$l>: member length (number; length); finite, more than 0. B<Returns:> array reference of 36 numbers, row by row. A 6 by 6 table in the order C<[u1, v1, turn1, u2, v2, turn2]>: along, across and turn at the start, then at the end. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = frame_local_stiffness( 200000.0, 0.01, 0.0001, 4.0 )>.

=head2 frame_local_stiffness_f32

Single-precision version of L</frame_local_stiffness>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame_local_stiffness_f32( 200000.0, 0.01, 0.0001, 4.0 )>.

=head2 frame_global_stiffness

Call: C<frame_global_stiffness( $e, $a, $i, $start, $end )>. Tells you how stiff one beam is, when it lies at any angle in the structure. You give the two end points of the beam. B<Inputs:> C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$a>: cross-section area (number; length squared); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$start>: start point [x, y] (array reference of 2 numbers; length); finite, not the same as end. C<$end>: end point [x, y] (array reference of 2 numbers; length); finite, not the same as start. B<Returns:> array reference of 36 numbers, row by row. A 6 by 6 table in global axes, in the order C<[x1, y1, turn1, x2, y2, turn2]>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = frame_global_stiffness( 200000.0, 0.01, 0.0001, [ 0, 0 ], [ 3, 4 ] )>.

=head2 frame_global_stiffness_f32

Single-precision version of L</frame_global_stiffness>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame_global_stiffness_f32( 200000.0, 0.01, 0.0001, [ 0, 0 ], [ 3, 4 ] )>.

=head2 truss_global_stiffness

Call: C<truss_global_stiffness( $e, $a, $start, $end )>. Tells you how stiff one truss bar is, when it lies at any angle. A truss bar only pulls or pushes along its length. B<Inputs:> C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$a>: cross-section area (number; length squared); finite, more than 0. C<$start>: start point [x, y] (array reference of 2 numbers; length); finite, not the same as end. C<$end>: end point [x, y] (array reference of 2 numbers; length); finite, not the same as start. B<Returns:> array reference of 16 numbers, row by row. A 4 by 4 table in the order C<[x1, y1, x2, y2]>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = truss_global_stiffness( 200000.0, 0.01, [ 0, 0 ], [ 3, 4 ] )>.

=head2 truss_global_stiffness_f32

Single-precision version of L</truss_global_stiffness>. Use the same inputs, limits and return shape. The same errors apply. Example: C<truss_global_stiffness_f32( 200000.0, 0.01, [ 0, 0 ], [ 3, 4 ] )>.

=head2 frame_local_geometric_stiffness

Call: C<frame_local_geometric_stiffness( $n, $l )>. Tells you how an axial force changes the stiffness of one beam, in the axes of the beam. A pull makes the beam stiffer. A push makes it softer. Use it for second-order work. B<Inputs:> C<$n>: axial force of the member (a pull is positive) (number; force); finite. C<$l>: member length (number; length); finite, more than 0. B<Returns:> array reference of 36 numbers, row by row. A 6 by 6 table in the order C<[u1, v1, turn1, u2, v2, turn2]>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = frame_local_geometric_stiffness( 100.0, 4.0 )>.

=head2 frame_local_geometric_stiffness_f32

Single-precision version of L</frame_local_geometric_stiffness>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame_local_geometric_stiffness_f32( 100.0, 4.0 )>.

=head2 frame_global_geometric_stiffness

Call: C<frame_global_geometric_stiffness( $n, $start, $end )>. Tells you how an axial force changes the stiffness of one beam that lies at any angle. You give the two end points of the beam. B<Inputs:> C<$n>: axial force of the member (a pull is positive) (number; force); finite. C<$start>: start point [x, y] (array reference of 2 numbers; length); finite, not the same as end. C<$end>: end point [x, y] (array reference of 2 numbers; length); finite, not the same as start. B<Returns:> array reference of 36 numbers, row by row. A 6 by 6 table in global axes, in the order C<[x1, y1, turn1, x2, y2, turn2]>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = frame_global_geometric_stiffness( 100.0, [ 0, 0 ], [ 3, 4 ] )>.

=head2 frame_global_geometric_stiffness_f32

Single-precision version of L</frame_global_geometric_stiffness>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame_global_geometric_stiffness_f32( 100.0, [ 0, 0 ], [ 3, 4 ] )>.

=head2 fef_uniform

Call: C<fef_uniform( $w, $l )>. Tells you the end forces of a beam that carries an even load along its whole length. Use it for the weight of a floor on a beam. B<Inputs:> C<$w>: even transverse load (number; force per length); finite. C<$l>: member length (number; length); finite, more than 0. B<Returns:> array reference of 6 numbers. Six end forces. The shear is C<-w·l/2> at each end. The moments are C<-w·l²/12> at the start and C<w·l²/12> at the end. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = fef_uniform( -10.0, 4.0 )>.

=head2 fef_uniform_f32

Single-precision version of L</fef_uniform>. Use the same inputs, limits and return shape. The same errors apply. Example: C<fef_uniform_f32( -10.0, 4.0 )>.

=head2 fef_partial_uniform

Call: C<fef_partial_uniform( $w, $a, $b, $l )>. Tells you the end forces of a beam when an even load covers only a part of it. Use it for a stack of goods on a part of a beam. B<Inputs:> C<$w>: even transverse load (number; force per length); finite. C<$a>: place (or start of the load), measured from the start node (number; length); finite, from 0 to l. C<$b>: end of the load, measured from the start node (number; length); more than a, up to l. C<$l>: member length (number; length); finite, more than 0. B<Returns:> array reference of 6 numbers. Six end forces. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = fef_partial_uniform( -10.0, 1.0, 3.0, 4.0 )>.

=head2 fef_partial_uniform_f32

Single-precision version of L</fef_partial_uniform>. Use the same inputs, limits and return shape. The same errors apply. Example: C<fef_partial_uniform_f32( -10.0, 1.0, 3.0, 4.0 )>.

=head2 fef_point

Call: C<fef_point( $p, $a, $l )>. Tells you the end forces of a beam that carries one force at one place. Use it for a machine that stands on a beam. B<Inputs:> C<$p>: force across the member (number; force); finite. C<$a>: place (or start of the load), measured from the start node (number; length); finite, from 0 to l. C<$l>: member length (number; length); finite, more than 0. B<Returns:> array reference of 6 numbers. Six end forces. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = fef_point( -20.0, 1.0, 4.0 )>.

=head2 fef_point_f32

Single-precision version of L</fef_point>. Use the same inputs, limits and return shape. The same errors apply. Example: C<fef_point_f32( -20.0, 1.0, 4.0 )>.

=head2 fef_couple

Call: C<fef_couple( $m, $a, $l )>. Tells you the end forces of a beam that carries one turning force at one place. Use it for a bracket that pushes a moment into a beam. B<Inputs:> C<$m>: moment (number; force times length); finite. C<$a>: place (or start of the load), measured from the start node (number; length); finite, from 0 to l. C<$l>: member length (number; length); finite, more than 0. B<Returns:> array reference of 6 numbers. Six end forces. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = fef_couple( 15.0, 1.0, 4.0 )>.

=head2 fef_couple_f32

Single-precision version of L</fef_couple>. Use the same inputs, limits and return shape. The same errors apply. Example: C<fef_couple_f32( 15.0, 1.0, 4.0 )>.

=head2 ldlt_solve

Call: C<ldlt_solve( $a, $b )>. Solves a small system of equations C<A x = b> for the symmetric matrix C<A>. The solvers use the same method. The lower triangle must define a positive definite matrix. B<Inputs:> C<$a>: the matrix, row by row (only the lower part is read) (array reference of numbers; as the system); n * n numbers. C<$b>: right-hand side; the input array stays unchanged (array reference of numbers; as the system); n numbers. B<Returns:> Hash reference with keys C<a> (factored matrix) and C<b> (solution). Both are copies. The input arrays stay unchanged. B<Errors:> C<InvalidInput> for inputs outside these limits; C<Unstable> for a failed pivot or a mechanism. Example: C<my $a = [ 4, 1, 1, 3 ]; my $b = [ 1, 2 ]; my $r = ldlt_solve( $a, $b )>.

=head2 ldlt_solve_f32

Single-precision version of L</ldlt_solve>. Use the same inputs, limits and return shape. The same errors apply. Example: C<ldlt_solve_f32( $a, $b )>.

=head2 work_len

Call: C<work_len( $n )>. Tells you how much work space the solvers need. You give the number of degrees of freedom, and you get the size of the work list to prepare. B<Inputs:> C<$n>: number of degrees of freedom (integer; count); 0 or more; n * (n + 1) must fit the integer type. B<Returns:> integer. The number C<n * (n + 1)>. B<Errors:> C<InvalidInput> if the work count overflows the native integer type. Example: C<my $r = work_len(6)>.

=head2 work_len_f32

Integer alias of L</work_len>. Inputs, limits, return count and errors are the same. Example: C<work_len_f32(6)>.

=head2 check_slices

Call: C<check_slices( $n, $work, $disp, $react )>. Checks that the work, movement and reaction lists are long enough for C<n> degrees of freedom. Use it before you call a solver. B<Inputs:> C<$n>: number of degrees of freedom (integer; count); 0 or more; n * (n + 1) must fit the integer type. C<$work>: work list that the solver uses (array reference of numbers; as the system); at least n * (n + 1) numbers. C<$disp>: movement of each degree of freedom (array reference of numbers; length and radian); one number for each degree of freedom. C<$react>: support force at each degree of freedom (the function fills it) (array reference of numbers; force and moment); one number for each degree of freedom. B<Returns:> Integer C<n> on success. It does not change the arrays. B<Errors:> C<InvalidInput> for inputs outside these limits. Example: C<my $r = check_slices( 6, [ (0) x 42 ], [ (0) x 6 ], [ (0) x 6 ] )>.

=head2 check_slices_f32

Call: C<check_slices_f32( $n, $work, $disp, $react )>. Same inputs, limits, return shape and errors as L</check_slices>. It checks lengths only. Array values stay unchanged. With the example values above: C<check_slices_f32( 6, [ (0) x 42 ], [ (0) x 6 ], [ (0) x 6 ] )>.

=head2 local_load

Call: C<local_load( $qx, $qy, $start, $end )>. Turns a load that you know in global directions into the directions along and across a member. Use it before the C<fef_> functions, when a load does not follow the member. B<Inputs:> C<$qx>: load in global X (number; force per length); finite. C<$qy>: load in global Y (number; force per length); finite. C<$start>: start point [x, y] (array reference of 2 numbers; length); finite, not the same as end. C<$end>: end point [x, y] (array reference of 2 numbers; length); finite, not the same as start. B<Returns:> array reference of 2 numbers. Two numbers C<[along, across]>, the load for each length in local axes. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = local_load( 3.0, -10.0, [ 0, 0 ], [ 4, 0 ] )>.

=head2 local_load_f32

Single-precision version of L</local_load>. Use the same inputs, limits and return shape. The same errors apply. Example: C<local_load_f32( 3.0, -10.0, [ 0, 0 ], [ 4, 0 ] )>.

=head2 projected_load

Call: C<projected_load( $qy, $start, $end )>. Turns a vertical load that is given for each horizontal length into a load for each member length. Use it for snow on a sloping roof rafter. B<Inputs:> C<$qy>: load in global Y (number; force per length); finite. C<$start>: start point [x, y] (array reference of 2 numbers; length); finite, not the same as end. C<$end>: end point [x, y] (array reference of 2 numbers; length); finite, not the same as start. B<Returns:> array reference of 2 numbers. Two numbers C<[along, across]>, the load for each member length in local axes. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = projected_load( -2.0, [ 0, 0 ], [ 4, 3 ] )>.

=head2 projected_load_f32

Single-precision version of L</projected_load>. Use the same inputs, limits and return shape. The same errors apply. Example: C<projected_load_f32( -2.0, [ 0, 0 ], [ 4, 3 ] )>.

=head2 released_local_stiffness

Call: C<released_local_stiffness( $e, $a, $i, $l, $release )>. Tells you how stiff a beam is when one or both ends have a hinge. Use it for a beam that is pinned to its neighbour. B<Inputs:> C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$a>: cross-section area (number; length squared); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$l>: member length (number; length); finite, more than 0. C<$release>: which member ends are hinges (integer: 0 Neither, 1 Start, 2 End, 3 Both; none); 0, 1, 2 or 3. B<Returns:> array reference of 36 numbers, row by row. A 6 by 6 table in local axes. A hinged end carries no moment. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = released_local_stiffness( 200000.0, 0.01, 0.0001, 4.0, 2 )>.

=head2 released_local_stiffness_f32

Single-precision version of L</released_local_stiffness>. Use the same inputs, limits and return shape. The same errors apply. Example: C<released_local_stiffness_f32( 200000.0, 0.01, 0.0001, 4.0, 2 )>.

=head2 timoshenko_local_stiffness

Call: C<timoshenko_local_stiffness( $e, $g, $a, $a_shear, $i, $l )>. Tells you how stiff one beam is when the beam can also bend by shear. Use it for a short, deep beam. B<Inputs:> C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$g>: shear modulus (number; force per area); finite, more than 0. C<$a>: cross-section area (number; length squared); finite, more than 0. C<$a_shear>: shear area of the cross-section (number; length squared); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$l>: member length (number; length); finite, more than 0. B<Returns:> array reference of 36 numbers, row by row. A 6 by 6 table in local axes, in the order C<[u1, v1, turn1, u2, v2, turn2]>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = timoshenko_local_stiffness( 200000.0, 80000.0, 0.01, 0.005, 0.0001, 4.0 )>.

=head2 timoshenko_local_stiffness_f32

Single-precision version of L</timoshenko_local_stiffness>. Use the same inputs, limits and return shape. The same errors apply. Example: C<timoshenko_local_stiffness_f32( 200000.0, 80000.0, 0.01, 0.005, 0.0001, 4.0 )>.

=head2 timoshenko_global_stiffness

Call: C<timoshenko_global_stiffness( $e, $g, $a, $a_shear, $i, $start, $end )>. Tells you how stiff one shear-flexible beam is when it lies at any angle. You give the two end points. B<Inputs:> C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$g>: shear modulus (number; force per area); finite, more than 0. C<$a>: cross-section area (number; length squared); finite, more than 0. C<$a_shear>: shear area of the cross-section (number; length squared); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$start>: start point [x, y] (array reference of 2 numbers; length); finite, not the same as end. C<$end>: end point [x, y] (array reference of 2 numbers; length); finite, not the same as start. B<Returns:> array reference of 36 numbers, row by row. A 6 by 6 table in global axes, in the order C<[x1, y1, turn1, x2, y2, turn2]>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = timoshenko_global_stiffness( 200000.0, 80000.0, 0.01, 0.005, 0.0001, [ 0, 0 ], [ 3, 4 ] )>.

=head2 timoshenko_global_stiffness_f32

Single-precision version of L</timoshenko_global_stiffness>. Use the same inputs, limits and return shape. The same errors apply. Example: C<timoshenko_global_stiffness_f32( 200000.0, 80000.0, 0.01, 0.005, 0.0001, [ 0, 0 ], [ 3, 4 ] )>.

=head2 released_fixed_end

Call: C<released_fixed_end( $l, $fef, $release )>. Changes the end forces of a load when a member has a hinge. Use it after one of the C<fef_> functions, for a member with a hinge. B<Inputs:> C<$l>: member length (number; length); finite, more than 0. C<$fef>: six end forces from a fef function (array reference of 6 numbers; force and moment); all finite. C<$release>: which member ends are hinges (integer: 0 Neither, 1 Start, 2 End, 3 Both; none); 0, 1, 2 or 3. B<Returns:> array reference of 6 numbers. Six end forces for the member with the hinge. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $fef = fef_uniform( -10.0, 4.0 ); my $r = released_fixed_end( 4.0, $fef, 1 )>.

=head2 released_fixed_end_f32

Single-precision version of L</released_fixed_end>. Use the same inputs, limits and return shape. The same errors apply. Example: C<released_fixed_end_f32( 4.0, $fef, 1 )>.

=head2 spring_local_stiffness

Call: C<spring_local_stiffness( $e, $a, $i, $l, $k1, $k2 )>. Tells you how stiff a beam is when each end sits in a rotation spring. A very stiff spring acts like a held end. A zero spring acts like a hinge. B<Inputs:> C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$a>: cross-section area (number; length squared); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$l>: member length (number; length); finite, more than 0. C<$k1>: spring stiffness of the start end (number; moment per radian); finite, 0 or more. C<$k2>: spring stiffness of the end end (number; moment per radian); finite, 0 or more. B<Returns:> array reference of 36 numbers, row by row. A 6 by 6 table in local axes. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = spring_local_stiffness( 200000.0, 0.01, 0.0001, 4.0, 500.0, 800.0 )>.

=head2 spring_local_stiffness_f32

Single-precision version of L</spring_local_stiffness>. Use the same inputs, limits and return shape. The same errors apply. Example: C<spring_local_stiffness_f32( 200000.0, 0.01, 0.0001, 4.0, 500.0, 800.0 )>.

=head2 spring_fixed_end

Call: C<spring_fixed_end( $e, $i, $l, $k1, $k2, $fef )>. Changes the end forces of a load when the member ends sit in rotation springs. Use it after one of the C<fef_> functions. B<Inputs:> C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$l>: member length (number; length); finite, more than 0. C<$k1>: spring stiffness of the start end (number; moment per radian); finite, 0 or more. C<$k2>: spring stiffness of the end end (number; moment per radian); finite, 0 or more. C<$fef>: six end forces from a fef function (array reference of 6 numbers; force and moment); all finite. B<Returns:> array reference of 6 numbers. Six end forces for the member with springs. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $fef = fef_uniform( -10.0, 4.0 ); my $r = spring_fixed_end( 200000.0, 0.0001, 4.0, 500.0, 800.0, $fef )>.

=head2 spring_fixed_end_f32

Single-precision version of L</spring_fixed_end>. Use the same inputs, limits and return shape. The same errors apply. Example: C<spring_fixed_end_f32( 200000.0, 0.0001, 4.0, 500.0, 800.0, $fef )>.

=head2 fef_thermal

Call: C<fef_thermal( $e, $a, $i, $alpha, $dt, $dt_grad, $depth )>. Tells you the end forces that heat puts into a beam that cannot grow or bend. Use it when a beam is warmer than the air, or when its top is warmer than its bottom. B<Inputs:> C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$a>: cross-section area (number; length squared); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$alpha>: expansion for each degree of temperature (number; 1 per degree of temperature); finite. C<$dt>: change of temperature of the whole member (number; degrees of temperature); finite. C<$dt_grad>: top temperature minus bottom temperature (number; degrees of temperature); finite. C<$depth>: height of the cross-section (number; length); finite, more than 0. B<Returns:> array reference of 6 numbers. Six end forces in local axes: an axial pair and a moment pair. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = fef_thermal( 200000.0, 0.01, 0.0001, 1.2e-05, 20.0, 5.0, 0.3 )>.

=head2 fef_thermal_f32

Single-precision version of L</fef_thermal>. Use the same inputs, limits and return shape. The same errors apply. Example: C<fef_thermal_f32( 200000.0, 0.01, 0.0001, 1.2e-05, 20.0, 5.0, 0.3 )>.

=head2 fef_linear

Call: C<fef_linear( $w1, $w2, $a, $b, $l )>. Tells you the end forces of a beam that carries a load that grows or falls in a straight line. Use it for the push of soil or water on a wall. B<Inputs:> C<$w1>: load at a (number; force per length); finite. C<$w2>: load at b (number; force per length); finite. C<$a>: place (or start of the load), measured from the start node (number; length); finite, from 0 to l. C<$b>: end of the load, measured from the start node (number; length); more than a, up to l. C<$l>: member length (number; length); finite, more than 0. B<Returns:> array reference of 6 numbers. Six end forces. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = fef_linear( 0.0, -12.0, 0.0, 4.0, 4.0 )>.

=head2 fef_linear_f32

Single-precision version of L</fef_linear>. Use the same inputs, limits and return shape. The same errors apply. Example: C<fef_linear_f32( 0.0, -12.0, 0.0, 4.0, 4.0 )>.

=head2 fef_axial_uniform

Call: C<fef_axial_uniform( $n, $l )>. Tells you the end forces of a beam that carries an even load along its own axis. Use it for friction along a pipe. B<Inputs:> C<$n>: even load along the member axis (number; force per length); finite. C<$l>: member length (number; length); finite, more than 0. B<Returns:> array reference of 6 numbers. Six end forces. Only the two axial values are not zero. Each is half of the total load, with a minus sign. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = fef_axial_uniform( 2.0, 4.0 )>.

=head2 fef_axial_uniform_f32

Single-precision version of L</fef_axial_uniform>. Use the same inputs, limits and return shape. The same errors apply. Example: C<fef_axial_uniform_f32( 2.0, 4.0 )>.

=head2 fef_axial_point

Call: C<fef_axial_point( $p, $a, $l )>. Tells you the end forces of a beam that carries one push or pull along its axis at one place. B<Inputs:> C<$p>: force along the member (number; force); finite. C<$a>: place (or start of the load), measured from the start node (number; length); finite, from 0 to l. C<$l>: member length (number; length); finite, more than 0. B<Returns:> array reference of 6 numbers. Six end forces. Only the two axial values are not zero. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = fef_axial_point( 8.0, 1.0, 4.0 )>.

=head2 fef_axial_point_f32

Single-precision version of L</fef_axial_point>. Use the same inputs, limits and return shape. The same errors apply. Example: C<fef_axial_point_f32( 8.0, 1.0, 4.0 )>.

=head2 frame_solve

Call: C<frame_solve( $frame, $work, $disp, $react )>. Tells you how a whole frame moves under its loads, and what force and moment each support gives. Use it for any frame of beams, with or without hinges. B<Inputs:> C<$frame>: the frame model (hash reference (the model); model); must pass the model check. C<$work>: work list that the solver uses (array reference of numbers; as the system); at least n * (n + 1) numbers. C<$disp>: movement of each degree of freedom (array reference of numbers; length and radian); one number for each degree of freedom. C<$react>: support force at each degree of freedom (the function fills it) (array reference of numbers; force and moment); one number for each degree of freedom. B<Returns:> nothing (C<undef>). C<disp> holds the movement and turn of each node. C<react> holds the support force or moment at each degree of freedom. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite; C<Unstable> for a failed pivot or a mechanism. Example: C<my $model = $frame; frame_solve( $model, \@work, \@disp, \@react )>.

=head2 frame_solve_f32

Single-precision version of L</frame_solve>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame_solve_f32( $model, \@work, \@disp, \@react )>.

=head2 member_end_forces

Call: C<member_end_forces( $frame, $disp, $out )>. Tells you the forces at both ends of each member after you solved a frame. Use it to see what each beam carries. B<Inputs:> C<$frame>: the frame model (hash reference (the model); model); must pass the model check. C<$disp>: movement of each degree of freedom (array reference of numbers; length and radian); one number for each degree of freedom. C<$out>: list that the function fills (array reference of numbers; force); six numbers for each member. B<Returns:> C<undef>. The flat C<out> array holds six values per member: C<[N1, V1, M1, N2, V2, M2]> in local axes: axial force, shear force and moment at the start and at the end. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $model = $frame; frame_solve( $model, \@work, \@disp, \@react ); my @out = (0) x 6; member_end_forces( $model, \@disp, \@out )>.

=head2 member_end_forces_f32

Single-precision version of L</member_end_forces>. Use the same inputs, limits and return shape. The same errors apply. Example: C<member_end_forces_f32( $model, \@disp, \@out )>.

=head2 frame_solve_with_axial

Call: C<frame_solve_with_axial( $frame, $axial, $work, $disp, $react )>. Tells you how a frame moves when you give the axial force of each member. A pull makes the frame stiffer. A push makes it softer. B<Inputs:> C<$frame>: the frame model (hash reference (the model); model); must pass the model check. C<$axial>: axial force of each member (array reference of numbers; force); one finite number for each member. C<$work>: work list that the solver uses (array reference of numbers; as the system); at least n * (n + 1) numbers. C<$disp>: movement of each degree of freedom (array reference of numbers; length and radian); one number for each degree of freedom. C<$react>: support force at each degree of freedom (the function fills it) (array reference of numbers; force and moment); one number for each degree of freedom. B<Returns:> nothing (C<undef>). C<disp> holds the movement and turn of each node. C<react> holds the support force or moment at each degree of freedom. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite; C<Unstable> for a failed pivot or a mechanism. Example: C<my $model = $frame; my @axial = (50); frame_solve_with_axial( $model, \@axial, \@work, \@disp, \@react )>.

=head2 frame_solve_with_axial_f32

Single-precision version of L</frame_solve_with_axial>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame_solve_with_axial_f32( $model, \@axial, \@work, \@disp, \@react )>.

=head2 frame_solve_p_delta

Call: C<frame_solve_p_delta( $frame, $max_iter, $tol, $axial, $work, $disp, $react )>. Tells you how a frame moves when its own axial forces change its stiffness. The function repeats the solve until the axial forces stop changing. B<Inputs:> C<$frame>: the frame model (hash reference (the model); model); must pass the model check. C<$max_iter>: most number of rounds (integer; count); more than 0. C<$tol>: stop limit for the change between rounds (number; as the movements); finite, more than 0. C<$axial>: axial force of each member (array reference of numbers; force); one finite number for each member. C<$work>: work list that the solver uses (array reference of numbers; as the system); at least n * (n + 1) numbers. C<$disp>: movement of each degree of freedom (array reference of numbers; length and radian); one number for each degree of freedom. C<$react>: support force at each degree of freedom (the function fills it) (array reference of numbers; force and moment); one number for each degree of freedom. B<Returns:> integer (the number of rounds). The number of rounds that it used. C<axial> holds the final axial force of each member. C<disp> and C<react> hold the answer. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite; C<Unstable> for a failed pivot or a mechanism; NoValue if the iteration does not converge. Example: C<my $model = $frame; my @axial = (0); my $r = frame_solve_p_delta( $model, 20, 1e-9, \@axial, \@work, \@disp, \@react )>.

=head2 frame_solve_p_delta_f32

Single-precision version of L</frame_solve_p_delta>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame_solve_p_delta_f32( $model, 20, 1e-9, \@axial, \@work, \@disp, \@react )>.

=head2 frame_solve_prescribed

Call: C<frame_solve_prescribed( $frame, $prescribed, $work, $disp, $react )>. Tells you how a frame behaves when a support moves by a known amount, for example a support that settles. B<Inputs:> C<$frame>: the frame model (hash reference (the model); model); must pass the model check. C<$prescribed>: imposed movement of each degree of freedom (array reference of numbers; length and radian); one number for each degree of freedom; not zero only at a fixed component. C<$work>: work list that the solver uses (array reference of numbers; as the system); at least n * (n + 1) numbers. C<$disp>: movement of each degree of freedom (array reference of numbers; length and radian); one number for each degree of freedom. C<$react>: support force at each degree of freedom (the function fills it) (array reference of numbers; force and moment); one number for each degree of freedom. B<Returns:> nothing (C<undef>). C<disp> holds the movement and turn of each node. C<react> holds the support force or moment at each degree of freedom. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite; C<Unstable> for a failed pivot or a mechanism. Example: C<my $model = $frame; my @prescribed = ( 0, -0.01, 0, 0, 0, 0 ); frame_solve_prescribed( $model, \@prescribed, \@work, \@disp, \@react )>.

=head2 frame_solve_prescribed_f32

Single-precision version of L</frame_solve_prescribed>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame_solve_prescribed_f32( $model, \@prescribed, \@work, \@disp, \@react )>.

=head2 truss_solve

Call: C<truss_solve( $truss, $work, $disp, $react )>. Tells you how a whole truss moves under its loads, and what force each support gives. Use it when all members are pinned bars. B<Inputs:> C<$truss>: the truss model (hash reference (the model); model); must pass the model check. C<$work>: work list that the solver uses (array reference of numbers; as the system); at least n * (n + 1) numbers. C<$disp>: movement of each degree of freedom (array reference of numbers; length); one number for each degree of freedom. C<$react>: support force at each degree of freedom (the function fills it) (array reference of numbers; force); one number for each degree of freedom. B<Returns:> nothing (C<undef>). C<disp> holds the movement of each node. C<react> holds the support force at each degree of freedom. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite; C<Unstable> for a failed pivot or a mechanism. Example: C<my $model = $truss; truss_solve( $model, \@work, \@disp, \@react )>.

=head2 truss_solve_f32

Single-precision version of L</truss_solve>. Use the same inputs, limits and return shape. The same errors apply. Example: C<truss_solve_f32( $model, \@work, \@disp, \@react )>.

=head2 bar_forces

Call: C<bar_forces( $truss, $disp, $out )>. Tells you the pull or push in each bar of a truss after you solved it. Use it when you want to know which bars are in tension. B<Inputs:> C<$truss>: the truss model (hash reference (the model); model); must pass the model check. C<$disp>: movement of each degree of freedom (array reference of numbers; length); one number for each degree of freedom. C<$out>: list that the function fills (array reference of numbers; force); one number (or row) for each bar or member. B<Returns:> nothing (C<undef>). C<out> holds the axial force of each bar. A pull is positive. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $model = $truss; truss_solve( $model, \@work, \@disp, \@react ); my @out = (0) x 3; bar_forces( $model, \@disp, \@out )>.

=head2 bar_forces_f32

Single-precision version of L</bar_forces>. Use the same inputs, limits and return shape. The same errors apply. Example: C<bar_forces_f32( $model, \@disp, \@out )>.

=head2 truss_solve_imposed

Call: C<truss_solve_imposed( $truss, $strain, $prescribed, $work, $disp, $react )>. Tells you how a truss moves when some bars have an imposed strain (for example from heat) or when a support moves by a known amount. B<Inputs:> C<$truss>: the truss model (hash reference (the model); model); must pass the model check. C<$strain>: imposed strain of each bar (a longer bar is positive) (array reference of numbers; none); one finite number for each bar. C<$prescribed>: imposed movement of each degree of freedom (array reference of numbers; length); one number for each degree of freedom; not zero only at a fixed component. C<$work>: work list that the solver uses (array reference of numbers; as the system); at least n * (n + 1) numbers. C<$disp>: movement of each degree of freedom (array reference of numbers; length); one number for each degree of freedom. C<$react>: support force at each degree of freedom (the function fills it) (array reference of numbers; force); one number for each degree of freedom. B<Returns:> nothing (C<undef>). C<disp> holds the movement of each node. C<react> holds the support force at each degree of freedom. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite; C<Unstable> for a failed pivot or a mechanism. Example: C<my $model = $truss; my @strain = ( 1e-05, 0, 0 ); my @prescribed = (0) x 6; truss_solve_imposed( $model, \@strain, \@prescribed, \@work, \@disp, \@react )>.

=head2 truss_solve_imposed_f32

Single-precision version of L</truss_solve_imposed>. Use the same inputs, limits and return shape. The same errors apply. Example: C<truss_solve_imposed_f32( $model, \@strain, \@prescribed, \@work, \@disp, \@react )>.

=head2 bar_forces_imposed

Call: C<bar_forces_imposed( $truss, $strain, $disp, $out )>. Tells you the pull or push in each bar of a truss that you solved with an imposed strain. The strain itself does not count as a force. B<Inputs:> C<$truss>: the truss model (hash reference (the model); model); must pass the model check. C<$strain>: imposed strain of each bar (a longer bar is positive) (array reference of numbers; none); one finite number for each bar. C<$disp>: movement of each degree of freedom (array reference of numbers; length); one number for each degree of freedom. C<$out>: list that the function fills (array reference of numbers; force); one number (or row) for each bar or member. B<Returns:> nothing (C<undef>). C<out> holds the axial force of each bar. A pull is positive. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $model = $truss; my @strain = ( 1e-05, 0, 0 ); truss_solve_imposed( $model, \@strain, [ (0) x 6 ], \@work, \@disp, \@react ); my @out = (0) x 3; bar_forces_imposed( $model, \@strain, \@disp, \@out )>.

=head2 bar_forces_imposed_f32

Single-precision version of L</bar_forces_imposed>. Use the same inputs, limits and return shape. The same errors apply. Example: C<bar_forces_imposed_f32( $model, \@strain, \@disp, \@out )>.

=head2 section_forces

Call: C<section_forces( $q, $w, $n, $l, $x )>. Tells you the axial force, shear force and moment at one place along a member. Use it to find the place where the moment is largest. B<Inputs:> C<$q>: six end forces from member_end_forces (array reference of 6 numbers; force and moment); all finite. C<$w>: even transverse load (number; force per length); finite. C<$n>: even load along the member axis (number; force per length); finite. C<$l>: member length (number; length); finite, more than 0. C<$x>: place along the member, measured from the start node (number; length); finite, from 0 to l. B<Returns:> array reference of 3 numbers. Three numbers C<[N, V, M]> at C<x>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = section_forces( [ 0, 20, 13.3333333333, 0, 20, -13.3333333333 ], -10.0, 0.0, 4.0, 2.0 )>.

=head2 section_forces_f32

Single-precision version of L</section_forces>. Use the same inputs, limits and return shape. The same errors apply. Example: C<section_forces_f32( [ 0, 20, 13.3333333333, 0, 20, -13.3333333333 ], -10.0, 0.0, 4.0, 2.0 )>.

=head2 section_deflection

Call: C<section_deflection( $d, $e, $i, $w, $l, $x )>. Tells you how far a member bends at one place along its length. Use it to check the sag of a beam. B<Inputs:> C<$d>: six end movements in local axes (array reference of 6 numbers; length and radian); all finite. C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$w>: even transverse load (number; force per length); finite. C<$l>: member length (number; length); finite, more than 0. C<$x>: place along the member, measured from the start node (number; length); finite, from 0 to l. B<Returns:> array reference of 2 numbers. Two numbers C<[u, v]>: the movement along the member and across it at C<x>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = section_deflection( [ 0, 0, 0, 0, -0.01, -0.004 ], 200000.0, 0.0001, -10.0, 4.0, 2.0 )>.

=head2 section_deflection_f32

Single-precision version of L</section_deflection>. Use the same inputs, limits and return shape. The same errors apply. Example: C<section_deflection_f32( [ 0, 0, 0, 0, -0.01, -0.004 ], 200000.0, 0.0001, -10.0, 4.0, 2.0 )>.

=head2 section_forces_point

Call: C<section_forces_point( $q, $p, $a, $l, $x )>. Tells you the axial force, shear force and moment at one place along a member that carries one point force. Use it to find the largest moment. B<Inputs:> C<$q>: six end forces from member_end_forces (array reference of 6 numbers; force and moment); all finite. C<$p>: force across the member (number; force); finite. C<$a>: place (or start of the load), measured from the start node (number; length); finite, from 0 to l. C<$l>: member length (number; length); finite, more than 0. C<$x>: place along the member, measured from the start node (number; length); finite, from 0 to l. B<Returns:> array reference of 3 numbers. Three numbers C<[N, V, M]> at C<x>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = section_forces_point( [ 0, 15, 10, 0, 5, -5 ], -20.0, 1.0, 4.0, 2.0 )>.

=head2 section_forces_point_f32

Single-precision version of L</section_forces_point>. Use the same inputs, limits and return shape. The same errors apply. Example: C<section_forces_point_f32( [ 0, 15, 10, 0, 5, -5 ], -20.0, 1.0, 4.0, 2.0 )>.

=head2 section_forces_linear

Call: C<section_forces_linear( $q, $w1, $w2, $a, $b, $l, $x )>. Tells you the axial force, shear force and moment at one place along a member that carries a load that grows or falls in a straight line. B<Inputs:> C<$q>: six end forces from member_end_forces (array reference of 6 numbers; force and moment); all finite. C<$w1>: load at a (number; force per length); finite. C<$w2>: load at b (number; force per length); finite. C<$a>: place (or start of the load), measured from the start node (number; length); finite, from 0 to l. C<$b>: end of the load, measured from the start node (number; length); more than a, up to l. C<$l>: member length (number; length); finite, more than 0. C<$x>: place along the member, measured from the start node (number; length); finite, from 0 to l. B<Returns:> array reference of 3 numbers. Three numbers C<[N, V, M]> at C<x>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = section_forces_linear( [ 0, 12, 8, 0, 12, -8 ], 0.0, -12.0, 0.0, 4.0, 4.0, 2.0 )>.

=head2 section_forces_linear_f32

Single-precision version of L</section_forces_linear>. Use the same inputs, limits and return shape. The same errors apply. Example: C<section_forces_linear_f32( [ 0, 12, 8, 0, 12, -8 ], 0.0, -12.0, 0.0, 4.0, 4.0, 2.0 )>.

=head2 section_forces_couple

Call: C<section_forces_couple( $q, $m, $a, $l, $x )>. Tells you the axial force, shear force and moment at one place along a member that carries one turning force (a couple). The moment jumps at the place of the couple. B<Inputs:> C<$q>: six end forces from member_end_forces (array reference of 6 numbers; force and moment); all finite. C<$m>: moment (number; force times length); finite. C<$a>: place (or start of the load), measured from the start node (number; length); finite, from 0 to l. C<$l>: member length (number; length); finite, more than 0. C<$x>: place along the member, measured from the start node (number; length); finite, from 0 to l. B<Returns:> array reference of 3 numbers. Three numbers C<[N, V, M]> at C<x>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = section_forces_couple( [ 0, 3, 2, 0, -3, 1 ], 15.0, 1.0, 4.0, 2.0 )>.

=head2 section_forces_couple_f32

Single-precision version of L</section_forces_couple>. Use the same inputs, limits and return shape. The same errors apply. Example: C<section_forces_couple_f32( [ 0, 3, 2, 0, -3, 1 ], 15.0, 1.0, 4.0, 2.0 )>.

=head2 section_deflection_point

Call: C<section_deflection_point( $d, $e, $i, $p, $a, $l, $x )>. Tells you how far a member bends at one place when it carries one point force. B<Inputs:> C<$d>: six end movements in local axes (array reference of 6 numbers; length and radian); all finite. C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$p>: force across the member (number; force); finite. C<$a>: place (or start of the load), measured from the start node (number; length); finite, from 0 to l. C<$l>: member length (number; length); finite, more than 0. C<$x>: place along the member, measured from the start node (number; length); finite, from 0 to l. B<Returns:> array reference of 2 numbers. Two numbers C<[u, v]>: the movement along the member and across it at C<x>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = section_deflection_point( [ 0, 0, 0, 0, -0.01, -0.004 ], 200000.0, 0.0001, -20.0, 1.0, 4.0, 2.0 )>.

=head2 section_deflection_point_f32

Single-precision version of L</section_deflection_point>. Use the same inputs, limits and return shape. The same errors apply. Example: C<section_deflection_point_f32( [ 0, 0, 0, 0, -0.01, -0.004 ], 200000.0, 0.0001, -20.0, 1.0, 4.0, 2.0 )>.

=head2 section_deflection_couple

Call: C<section_deflection_couple( $d, $e, $i, $m, $a, $l, $x )>. Tells you how far a member bends at one place when it carries one turning force (a couple). B<Inputs:> C<$d>: six end movements in local axes (array reference of 6 numbers; length and radian); all finite. C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$m>: moment (number; force times length); finite. C<$a>: place (or start of the load), measured from the start node (number; length); finite, from 0 to l. C<$l>: member length (number; length); finite, more than 0. C<$x>: place along the member, measured from the start node (number; length); finite, from 0 to l. B<Returns:> array reference of 2 numbers. Two numbers C<[u, v]>: the movement along the member and across it at C<x>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = section_deflection_couple( [ 0, 0, 0, 0, -0.01, -0.004 ], 200000.0, 0.0001, 15.0, 1.0, 4.0, 2.0 )>.

=head2 section_deflection_couple_f32

Single-precision version of L</section_deflection_couple>. Use the same inputs, limits and return shape. The same errors apply. Example: C<section_deflection_couple_f32( [ 0, 0, 0, 0, -0.01, -0.004 ], 200000.0, 0.0001, 15.0, 1.0, 4.0, 2.0 )>.

=head2 section_deflection_linear

Call: C<section_deflection_linear( $d, $e, $i, $load, $l, $x )>. Tells you how far a member bends at one place when it carries a load that grows or falls in a straight line. B<Inputs:> C<$d>: six end movements in local axes (array reference of 6 numbers; length and radian); all finite. C<$e>: modulus of elasticity (number; force per area); finite, more than 0. C<$i>: second moment of area (number; length to the 4th power); finite, more than 0. C<$load>: linear load: w1 at a, w2 at b (array reference C<[w1, w2, a, b]>; force per length and length); 0 E<lt>= a E<lt> b E<lt>= l. C<$l>: member length (number; length); finite, more than 0. C<$x>: place along the member, measured from the start node (number; length); finite, from 0 to l. B<Returns:> array reference of 2 numbers. Two numbers C<[u, v]>: the movement along the member and across it at C<x>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<my $r = section_deflection_linear( [ 0, 0, 0, 0, -0.01, -0.004 ], 200000.0, 0.0001, [ 0, -12, 0, 4 ], 4.0, 2.0 )>.

=head2 section_deflection_linear_f32

Single-precision version of L</section_deflection_linear>. Use the same inputs, limits and return shape. The same errors apply. Example: C<section_deflection_linear_f32( [ 0, 0, 0, 0, -0.01, -0.004 ], 200000.0, 0.0001, [ 0, -12, 0, 4 ], 4.0, 2.0 )>.

=head2 frame3d_rotation

Call: C<frame3d_rotation( $start, $end, $up )>. Gives the local axes of a space member as a flat 3 by 3 matrix, one axis per row. C<$start>, C<$end> and C<$up> are array references of 3 numbers. The ends must differ and C<$up> must not lie along the member. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<frame3d_rotation( [0,0,0], [2,3,6], [0,0,1] )>.

=head2 frame3d_rotation_f32

Single-precision version of L</frame3d_rotation>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame3d_rotation_f32( [0,0,0], [2,3,6], [0,0,1] )>.

=head2 frame3d_local_stiffness

Call: C<frame3d_local_stiffness( $e, $g, $area, $iy, $iz, $j, $l )>. Gives the 12 by 12 stiffness of a space member in its local axes, as a flat array of 144 numbers. All inputs are finite and more than 0, in one consistent set of units. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<frame3d_local_stiffness( 200, 80, 5, 2, 3, 1, 4 )>.

=head2 frame3d_local_stiffness_f32

Single-precision version of L</frame3d_local_stiffness>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame3d_local_stiffness_f32( 200, 80, 5, 2, 3, 1, 4 )>.

=head2 frame3d_global_stiffness

Call: C<frame3d_global_stiffness( $e, $g, $area, $iy, $iz, $j, $start, $end, $up )>. Gives the stiffness of a space member in global axes, as a flat array of 144 numbers. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<frame3d_global_stiffness( 200, 80, 5, 2, 3, 1, [0,0,0], [2,3,6], [0,0,1] )>.

=head2 frame3d_global_stiffness_f32

Single-precision version of L</frame3d_global_stiffness>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame3d_global_stiffness_f32( 200, 80, 5, 2, 3, 1, [0,0,0], [2,3,6], [0,0,1] )>.

=head2 frame3d_amplify_p_delta_af

Call: C<frame3d_amplify_p_delta_af( $first_order, $p, $p_cr )>. Returns an array reference of one number, C<$first_order / (1 - $p / $p_cr)>. C<$p> is at least 0 and less than C<$p_cr>. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<frame3d_amplify_p_delta_af( 2, 30, 100 )>.

=head2 frame3d_amplify_p_delta_af_f32

Single-precision version of L</frame3d_amplify_p_delta_af>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame3d_amplify_p_delta_af_f32( 2, 30, 100 )>.

=head2 frame3d_combine

Call: C<frame3d_combine( $cases, $factors )>. Adds result vectors times factors. C<$cases> is an array of equally long array references and C<$factors> holds one number per case. B<Errors:> C<InvalidInput> for inputs outside these limits; C<NoValue> for a result that is not finite. Example: C<frame3d_combine( [[1,2],[3,4]], [2,-1] )>.

=head2 frame3d_combine_f32

Single-precision version of L</frame3d_combine>. Use the same inputs, limits and return shape. The same errors apply. Example: C<frame3d_combine_f32( [[1,2],[3,4]], [2,-1] )>.

=head2 inclined_rotation

C<inclined_rotation( $cos, $sin )>. Gives the node rotation matrix as nine numbers in row order. cos^2 + sin^2 must be 1.

=head2 inclined_rotation_f32

C<inclined_rotation_f32( $cos, $sin )>. Gives the node rotation matrix as nine numbers in row order. cos^2 + sin^2 must be 1. It works in f32.

=head2 inclined_restrain

C<inclined_restrain( $k, $f, $node, $cos, $sin )>. Rotates node $node (from 0) of the dense row-order system and fixes its local y movement. Returns a hash with new arrays k and f.

=head2 inclined_restrain_f32

C<inclined_restrain_f32( $k, $f, $node, $cos, $sin )>. Rotates node $node (from 0) of the dense row-order system and fixes its local y movement. Returns a hash with new arrays k and f. It works in f32.

=head2 inclined_restore

C<inclined_restore( $v, $node, $cos, $sin )>. Returns a new array with the values of node $node turned back to global axes.

=head2 inclined_restore_f32

C<inclined_restore_f32( $v, $node, $cos, $sin )>. Returns a new array with the values of node $node turned back to global axes. It works in f32.

=head2 half_bandwidth

C<half_bandwidth( $a, $n )>. Gives the half-bandwidth of the symmetric n by n matrix in row order.

=head2 half_bandwidth_f32

C<half_bandwidth_f32( $a, $n )>. Gives the half-bandwidth of the symmetric n by n matrix in row order. It works in f32.

=head2 band_from_dense

C<band_from_dense( $a, $n, $bw )>. Returns the lower band of the matrix, n * (bw + 1) numbers.

=head2 band_from_dense_f32

C<band_from_dense_f32( $a, $n, $bw )>. Returns the lower band of the matrix, n * (bw + 1) numbers. It works in f32.

=head2 band_ldlt_solve

C<band_ldlt_solve( $band, $bw, $b )>. Solves the banded system. Returns a hash with new arrays band (the factors) and b (the solution).

=head2 band_ldlt_solve_f32

C<band_ldlt_solve_f32( $band, $bw, $b )>. Solves the banded system. Returns a hash with new arrays band (the factors) and b (the solution). It works in f32.

=head1 ERRORS

Catch errors with C<eval>. A nonzero C status throws an object derived from L<Math::RiceMath::Frame::Error>. Test its class with C<isa>. The subclasses are C<Math::RiceMath::Frame::Error::InvalidInput> (invalid input), C<Math::RiceMath::Frame::Error::Unstable> (a failed pivot or a mechanism), C<Math::RiceMath::Frame::Error::NoValue> (no finite result or no convergence), C<Math::RiceMath::Frame::Error::NullPointer> (a required C pointer is null), C<Math::RiceMath::Frame::Error::Panic> (a caught Rust panic), and C<Math::RiceMath::Frame::Error::UnknownError> (an unrecognized C status kind). Each native error owns its detail. C<status> gives the C status number. C<kind> and C<kind_name> give its numeric kind and name. C<field> names the input. C<reason> explains the failure. C<position> gives the zero-based C argument position, or C<undef>. C<expected> and C<found> give lengths. C<index> gives an index, such as the failed degree of freedom. C<expected_value> and C<found_value> give values. Unset numeric details are C<undef>. C<message> gives the printable message. The object also converts to that message when printed. C<Math::RiceMath::Frame::Error::LibraryNotFound> is thrown when discovery fails. Its C<message> names C<RICEMATH_FRAME_LIB>, the filenames and the release URL. Its native detail accessors return C<undef>. Wrong argument counts, record widths and reference types can throw plain Perl messages from the binding. FFI::Platypus can also report loading errors.

=head1 NUMBER TYPES AND ACCURACY

Plain calls use f64. The C<_f32> twins convert inputs and results through f32. Both accept and return Perl numbers. An f32 result is rounded to f32 before it becomes a Perl number. Counts and indices use native C<size_t> integers. Flags and release codes use C<int32_t>. Use exact nonnegative integers for counts and indices. Their arithmetic must fit the native integer type. The binding supplies no decimal-string or arbitrary-precision interface. Perl and FFI::Platypus perform scalar conversion. Use numeric values rather than depend on conversion of nonnumeric strings. No additional integer or string validation is promised by this wrapper. Results have the same bits as the Rust core for the same converted inputs. The Rust validation report compares 21 functions in both precisions against a 60-digit reference: 42 report lines and 4802 compared results. The largest measured error is 6578 for C<truss_solve>. Its unit is C<eps * scale + tiny>. Each fixture has its own bound. These are measured errors, not a universal accuracy guarantee.

=head1 SEE ALSO

L<Math::RiceMath::Frame::Error>, L<Math::RiceMath::Frame::FFI>, L<Math::RiceMath>, L<FFI::Platypus>, L<https://github.com/ricemath/ricemath-frame/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report faults or ask questions at L<https://github.com/ricemath/ricemath-frame/issues>. The module page is L<https://metacpan.org/pod/Math::RiceMath::Frame>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See the distribution LICENSE. Author home page: L<https://justanyone.com>.

=cut
