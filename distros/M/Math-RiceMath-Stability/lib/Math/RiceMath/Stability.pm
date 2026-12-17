package Math::RiceMath::Stability;
use 5.020;
use strict;
use warnings;
use Exporter       qw(import);
use Symbol         qw(qualify_to_ref);
use File::Basename ();
use File::Spec;
use Math::RiceMath::Stability::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;

# Discovery is lazy: importing the module does not require a native library.
sub library_names {
    my ($platform) = @_;
    return qw(ricemath_stability_capi.dll libricemath_stability_capi.dll)
        if $platform eq 'MSWin32';
    return ('libricemath_stability_capi.dylib') if $platform eq 'darwin';
    return ('libricemath_stability_capi.so');
}

sub first_library {
    my ( $names, $directories ) = @_;
    for my $directory ( @{$directories} ) {
        next if !defined $directory || ref $directory || !length $directory;
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $directory, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub alien_library {
    my @paths;
    my $loaded = eval { require Alien::RiceMath; @paths = Alien::RiceMath->dynamic_libs(); 1 };
    return if !$loaded;
    return ( grep { defined && !ref && -f } @paths )[0];
}

sub system_library {
    my ($platform) = @_;
    my @paths;
    my $loaded = eval {
        require FFI::CheckLib;
        @paths = FFI::CheckLib::find_lib( lib => 'ricemath_stability_capi' );
        1;
    };
    @paths = () if !$loaded;
    my ($found) = grep { defined && !ref && -f } @paths;
    return $found if defined $found;
    my $variable
        = $platform eq 'MSWin32' ? 'PATH'
        : $platform eq 'darwin'  ? 'DYLD_LIBRARY_PATH'
        :                          'LD_LIBRARY_PATH';
    my $separator   = $platform eq 'MSWin32' ? qr/;/xms : qr/:/xms;
    my @directories = split $separator, $ENV{$variable} // q{};
    push @directories, qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    return first_library( [ library_names($platform) ], \@directories );
}

sub library_missing {
    my ($override) = @_;
    my $names      = join q{, }, library_names($^O);
    return Math::RiceMath::Stability::Error::LibraryNotFound->throw(
        {   message => "Library not found: RICEMATH_STABILITY_LIB ($override); $names; "
                . 'https://github.com/ricemath/ricemath-stability/releases'
        }
    );
}

sub library {
    my $override = $ENV{RICEMATH_STABILITY_LIB};
    if ( defined $override && length $override ) {
        return $override if -f $override;
        return library_missing($override);
    }
    my $alien = alien_library();
    return $alien if defined $alien;
    my @names  = library_names($^O);
    my @shares = map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Stability) ) }
        grep { !ref } @INC;
    my $share = first_library( \@names, \@shares );
    return $share if defined $share;
    my $system = system_library($^O);
    return $system if defined $system;
    my $root = File::Spec->rel2abs(
        File::Spec->catdir( File::Basename::dirname(__FILE__), qw(.. .. .. ..) ) );
    my $repo = first_library( \@names, [ File::Spec->catdir( $root, qw(target release) ) ] );
    return $repo if defined $repo;
    return library_missing('unset');
}

my @table = (
    [qw(euler_load rm_stability_euler_load e i l_eff)],
    [qw(stepped_column_factor rm_stability_stepped_column_factor e i1 l1 n1 i2 l2 n2)],
    [qw(euler_load_foundation rm_stability_euler_load_foundation e i l k_f)],
    [qw(euler_stress rm_stability_euler_stress e slenderness)],
    [qw(euler_slenderness rm_stability_euler_slenderness e stress)],
    [qw(secant_max_stress rm_stability_secant_max_stress sigma e slenderness ecc)],
    [qw(secant_yield_stress rm_stability_secant_yield_stress yield_stress e slenderness ecc)],
    [   qw(secant_max_stress_unequal rm_stability_secant_max_stress_unequal sigma e slenderness ecc_a ecc_b)
    ],
    [   qw(secant_yield_stress_unequal rm_stability_secant_yield_stress_unequal yield_stress e slenderness ecc_a ecc_b)
    ],
    [qw(k_braced rm_stability_k_braced ga gb)],
    [qw(k_sway rm_stability_k_sway ga gb)],
    [qw(g_for_k_braced rm_stability_g_for_k_braced k gb)],
    [qw(g_for_k_sway rm_stability_g_for_k_sway k gb)],
    [qw(stability_functions rm_stability_stability_functions p)],
    [qw(amplification_uniform_load rm_stability_amplification_uniform_load p)],
    [qw(amplification_point_load rm_stability_amplification_point_load p)],
    [qw(amplification_end_moments rm_stability_amplification_end_moments p beta)],
    [qw(amplification_fixed_uniform_end rm_stability_amplification_fixed_uniform_end p)],
    [qw(amplification_fixed_uniform_mid rm_stability_amplification_fixed_uniform_mid p)],
    [qw(amplification_fixed_point_load rm_stability_amplification_fixed_point_load p)],
    [   qw(deflection_amplification_uniform_load rm_stability_deflection_amplification_uniform_load p)
    ],
    [qw(deflection_amplification_point_load rm_stability_deflection_amplification_point_load p)],
    [   qw(deflection_amplification_fixed_uniform_load rm_stability_deflection_amplification_fixed_uniform_load p)
    ],
    [   qw(deflection_amplification_fixed_point_load rm_stability_deflection_amplification_fixed_point_load p)
    ],
    [qw(johnson_transition rm_stability_johnson_transition yield_stress e)],
    [qw(johnson_stress rm_stability_johnson_stress yield_stress e slenderness)],
    [qw(rankine_stress rm_stability_rankine_stress yield_stress e slenderness)],
    [qw(tangent_modulus rm_stability_tangent_modulus e sigma_02 n sigma)],
    [qw(tangent_modulus_stress rm_stability_tangent_modulus_stress e sigma_02 n slenderness)],
    [qw(ltb_moment rm_stability_ltb_moment e g iy j cw l k kw)],
    [qw(ltb_length rm_stability_ltb_length e g iy j cw m)],
    [qw(ltb_moment_monosymmetric rm_stability_ltb_moment_monosymmetric e g iy j cw beta_x l)],
    [qw(plate_k_compression rm_stability_plate_k_compression alpha)],
    [qw(plate_k_biaxial rm_stability_plate_k_biaxial alpha phi)],
    [qw(plate_critical_stress rm_stability_plate_critical_stress k e nu t b)],
    [qw(plate_k_compression_clamped rm_stability_plate_k_compression_clamped alpha)],
    [qw(plate_k_compression_free_edge rm_stability_plate_k_compression_free_edge alpha nu)],
    [qw(torsional_load rm_stability_torsional_load e g j cw l_z r0)],
    [qw(flexural_torsional_symmetric rm_stability_flexural_torsional_symmetric py pz h)],
    [qw(flexural_torsional_load rm_stability_flexural_torsional_load px py pz x0 y0 r0)],
);

for my $row (@table) {
    my ( $name, $c_name, @args ) = @{$row};
    my $pair
        = $name eq 'euler_load_foundation'
        || $name eq 'stability_functions'
        || $name eq 'plate_k_compression'
        || $name eq 'plate_k_biaxial'
        || $name eq 'plate_k_compression_clamped';
    for my $suffix ( q{}, '_f32' ) {
        my $public = $name . $suffix;
        push @EXPORT_OK, $public;
        *{ qualify_to_ref( $public, __PACKAGE__ ) } = sub {
            state $call = Math::RiceMath::Stability::FFI::binding( $c_name . $suffix,
                \@args, $pair, $suffix ? 'float' : 'double' );
            return $call->(@_);
        };
    }
}
1;
__END__
=encoding utf8

=head1 NAME

Math::RiceMath::Stability - Elastic buckling and stability formulas for columns, frames, beams and plates, through a verified Rust core

=head1 VERSION

This document describes version v0.1.2 of Math::RiceMath::Stability.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Stability qw(euler_load euler_stress plate_k_compression);

    # Units: N and mm.
    printf "euler_load: %.10g N\n", euler_load( 200000.0, 1000000.0, 3000.0 );
    printf "euler_stress: %.10g N/mm^2\n", euler_stress( 200000.0, 100.0 );
    my $plate = plate_k_compression(2.4);
    printf "plate_k_compression: k=%.10g m=%.10g\n", $plate->{k}, $plate->{m};

This program prints these lines:

    euler_load: 219324.5422 N
    euler_stress: 197.392088 N/mm^2
    plate_k_compression: k=4.134444444 m=2

=head1 DESCRIPTION

Math::RiceMath::Stability calculates elastic stability values of pure mechanics.
It covers the buckling of columns, frame effective length factors, secant and
other column rules, moment amplification, lateral-torsional buckling of beams,
plate buckling coefficients, and torsional and flexural-torsional buckling.

The module has no formulas of its own. It calls the verified Rust core through
the C<ricemath-stability-capi> C shared library. It uses L<FFI::Platypus> for
the calls. Get prebuilt binaries at
L<https://github.com/ricemath/ricemath-stability/releases>. Or set
C<RICEMATH_STABILITY_LIB> to the path of the shared library file.

Use one set of units for all inputs. Angles are in radians. Names and argument
order match the Rust API. Functions use double precision. A function with the
suffix C<_f32> rounds the inputs and the result to single precision.

The search for the native library runs in this order. First, C<RICEMATH_STABILITY_LIB>.
A missing explicit path raises C<LibraryNotFound> at once. Otherwise the module
searches Alien::RiceMath, the share directories of installed distributions,
FFI::CheckLib, platform library paths and standard library directories. The last
search checks C<target/release> under the repository root. Linux uses C<.so>.
macOS uses C<.dylib>. Windows uses C<.dll>. Alien::RiceMath and FFI::CheckLib are
optional. Importing the module does not need the native library.

=head1 INSTALLATION

Install the prebuilt C<ricemath-stability-capi> shared library from
L<https://github.com/ricemath/ricemath-stability/releases>. Or set
C<RICEMATH_STABILITY_LIB> to the path of the library file. Then run:

    cpanm Math::RiceMath::Stability

The module needs Perl 5.20 or newer and L<FFI::Platypus> 2.00 or newer.

=head1 EXPORTS

The module exports nothing by default. Import the functions that you need by
name from C<@EXPORT_OK>:

    use Math::RiceMath::Stability qw(euler_load euler_load_f32);

Every function in the L</FUNCTIONS> section is in C<@EXPORT_OK>. Each function
has a twin with the suffix C<_f32>. C<@Math::RiceMath::Stability::EXPORT_OK> holds
all names.

=head1 FUNCTIONS

Use one set of units for all inputs, for example N and mm. Angles are in radians. Arguments are positional, in the order of the inputs. Every function has a single-precision twin with the suffix C<< _f32 >>. The twin has the same arguments and the same result shape.

=head2 euler_load

Tells you the force at which a long, thin, straight column starts to bend sideways. You need it when you check that a column is not too slim for its load.

B<Call:> C<< euler_load($e, $i, $l_eff) >> and C<< euler_load_f32(...) >>, after C<< use Math::RiceMath::Stability qw(euler_load); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< e >> - Type number. Unit: e.g. Pa. elastic modulus of the material, a stress. Limits: Finite, above 0.

C<< i >> - Type number. Unit: length to the power 4. second moment of area of the cross-section. Limits: Finite, above 0.

C<< l_eff >> - Type number. Unit: length. effective length of the column. Limits: Finite, above 0.

B<Result:> A number. The critical force, in the force unit that fits C<< e >> and the lengths.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< e >>, C<< i >> or C<< l_eff >> is not finite or is 0 or less. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(euler_load);
    printf "euler_load: %.10g N\n", euler_load(200000.0, 1000000.0, 3000.0);

Output:

    euler_load: 219324.5422 N

B<Method:> Euler's elastic buckling formula: pi squared times stiffness over effective length squared.

=head2 euler_load_f32

Single-precision twin of L</euler_load>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< euler_load_f32($e, $i, $l_eff) >>.

The inputs, limits, units and errors are the same as L</euler_load>.

B<Example:>

    use Math::RiceMath::Stability qw(euler_load_f32);
    printf "euler_load_f32: %.10g N\n", euler_load_f32(200000.0, 1000000.0, 3000.0);



=head2 euler_stress

Tells you the stress at which a column of a given slenderness starts to bend sideways. Use it when you know the slenderness and not the section.

B<Call:> C<< euler_stress($e, $slenderness) >> and C<< euler_stress_f32(...) >>, after C<< use Math::RiceMath::Stability qw(euler_stress); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< slenderness >> - Type number. Unit: no unit. effective length divided by radius of gyration. Limits: Finite, above 0.

B<Result:> A number. The critical stress, in the unit of C<< e >>.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< e >> or C<< slenderness >> is not finite or is 0 or less. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(euler_stress);
    printf "euler_stress: %.10g N/mm^2\n", euler_stress(200000.0, 100.0);

Output:

    euler_stress: 197.392088 N/mm^2

B<Method:> Euler stress: pi squared times C<< e >> over slenderness squared.

=head2 euler_stress_f32

Single-precision twin of L</euler_stress>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< euler_stress_f32($e, $slenderness) >>.

The inputs, limits, units and errors are the same as L</euler_stress>.

B<Example:>

    use Math::RiceMath::Stability qw(euler_stress_f32);
    printf "euler_stress_f32: %.10g N/mm^2\n", euler_stress_f32(200000.0, 100.0);



=head2 euler_slenderness

Tells you how slim a column may be before a given stress makes it bend sideways. It is the reverse of C<< euler_stress >>.

B<Call:> C<< euler_slenderness($e, $stress) >> and C<< euler_slenderness_f32(...) >>, after C<< use Math::RiceMath::Stability qw(euler_slenderness); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< stress >> - Type number. Unit: see meaning. target stress, same unit as C<< e >>. Limits: Finite, above 0.

B<Result:> A number. The slenderness (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< e >> or C<< stress >> is not finite or is 0 or less. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(euler_slenderness);
    printf "euler_slenderness: %.10g\n", euler_slenderness(200000.0, 150.0);

Output:

    euler_slenderness: 114.7147442

B<Method:> Solves the Euler stress formula for the slenderness.

=head2 euler_slenderness_f32

Single-precision twin of L</euler_slenderness>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< euler_slenderness_f32($e, $stress) >>.

The inputs, limits, units and errors are the same as L</euler_slenderness>.

B<Example:>

    use Math::RiceMath::Stability qw(euler_slenderness_f32);
    printf "euler_slenderness_f32: %.10g\n", euler_slenderness_f32(200000.0, 150.0);



=head2 euler_load_foundation

Tells you the force at which a column that rests on an elastic bed starts to bend, and how many half waves the bent shape has. The bed can be soil or a row of springs along the column.

B<Call:> C<< euler_load_foundation($e, $i, $l, $k_f) >> and C<< euler_load_foundation_f32(...) >>, after C<< use Math::RiceMath::Stability qw(euler_load_foundation); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< i >> - Type number. Unit: length to the power 4. second moment of area. Limits: Finite, above 0.

C<< l >> - Type number. Unit: length. length of the column. Limits: Finite, above 0.

C<< k_f >> - Type number. Unit: force per length squared. stiffness of the bed. Limits: Finite, 0 or more.

B<Result:> A hash reference. Key C<< k >> is the critical force (force). Key C<< m >> is the number of half waves (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< e >>, C<< i >> or C<< l >> is 0 or less; C<< k_f >> is below 0; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(euler_load_foundation);
    my $r = euler_load_foundation(200000.0, 1000000.0, 3000.0, 0.5);
    printf "euler_load_foundation: load=%.10g m=%.10g\n", $r->{k}, $r->{m};

Output:

    euler_load_foundation: load=675269.8686 m=1

B<Method:> Tries whole numbers of half waves and takes the one with the lowest force.

=head2 euler_load_foundation_f32

Single-precision twin of L</euler_load_foundation>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< euler_load_foundation_f32($e, $i, $l, $k_f) >>.

The inputs, limits, units and errors are the same as L</euler_load_foundation>.

B<Example:>

    use Math::RiceMath::Stability qw(euler_load_foundation_f32);
    my $r = euler_load_foundation_f32(200000.0, 1000000.0, 3000.0, 0.5);
    printf "euler_load_foundation_f32: load=%.10g m=%.10g\n", $r->{k}, $r->{m};



=head2 stepped_column_factor

Tells you by what factor you must multiply the force pattern of a column made of two segments of different stiffness to reach its buckling load. Use it for a column that has a thicker part and a thinner part.

B<Call:> C<< stepped_column_factor($e, $i1, $l1, $n1, $i2, $l2, $n2) >> and C<< stepped_column_factor_f32(...) >>, after C<< use Math::RiceMath::Stability qw(stepped_column_factor); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< i1 >> - Type number. Unit: length to the power 4. second moment of area of segment 1. Limits: Finite, above 0.

C<< l1 >> - Type number. Unit: length. length of segment 1. Limits: Finite, above 0.

C<< n1 >> - Type number. Unit: force. axial force in segment 1. Limits: Finite, above 0.

C<< i2 >> - Type number. Unit: length to the power 4. second moment of area of segment 2. Limits: Finite, above 0.

C<< l2 >> - Type number. Unit: length. length of segment 2. Limits: Finite, above 0.

C<< n2 >> - Type number. Unit: force. axial force in segment 2. Limits: Finite, above 0.

B<Result:> A number. The factor (no unit). Multiply C<< n1 >> and C<< n2 >> by it to get the buckling forces.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: An input is 0 or less or is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

C<< Math::RiceMath::Stability::Error::NotConverged >>: the root search ended before it found a result. Check the inputs; they may be extreme.

B<Example:>

    use Math::RiceMath::Stability qw(stepped_column_factor);
    printf "stepped_column_factor: %.10g\n", stepped_column_factor(200000.0, 1000000.0, 1500.0, 1000.0, 500000.0, 1500.0, 1000.0);

Output:

    stepped_column_factor: 45.93850882

B<Method:> Finds the first root of the buckling condition of the two segments by a root search.

=head2 stepped_column_factor_f32

Single-precision twin of L</stepped_column_factor>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< stepped_column_factor_f32($e, $i1, $l1, $n1, $i2, $l2, $n2) >>.

The inputs, limits, units and errors are the same as L</stepped_column_factor>.

B<Example:>

    use Math::RiceMath::Stability qw(stepped_column_factor_f32);
    printf "stepped_column_factor_f32: %.10g\n", stepped_column_factor_f32(200000.0, 1000000.0, 1500.0, 1000.0, 500000.0, 1500.0, 1000.0);



=head2 secant_max_stress

Tells you the largest stress in a column when the load does not push exactly on the centre line. Use it to see how much a small offset adds to the stress.

B<Call:> C<< secant_max_stress($sigma, $e, $slenderness, $ecc) >> and C<< secant_max_stress_f32(...) >>, after C<< use Math::RiceMath::Stability qw(secant_max_stress); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< sigma >> - Type number. Unit: stress. average stress, force over area. Limits: Finite, 0 or more, and below the Euler stress of the column.

C<< e >> - Type number. Unit: see meaning. elastic modulus, same unit. Limits: Finite, above 0.

C<< slenderness >> - Type number. Unit: no unit. effective length over radius of gyration. Limits: Finite, above 0.

C<< ecc >> - Type number. Unit: no unit. offset ratio, offset times distance to the edge over radius of gyration squared. Limits: Finite, 0 or more.

B<Result:> A number. The largest stress, in the unit of C<< sigma >>.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< sigma >> is below 0, or is at or above the Euler stress; C<< e >> or C<< slenderness >> is 0 or less; C<< ecc >> is below 0; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(secant_max_stress);
    printf "secant_max_stress: %.10g N/mm^2\n", secant_max_stress(100.0, 200000.0, 100.0, 0.2);

Output:

    secant_max_stress: 145.7193843 N/mm^2

B<Method:> The secant formula of a column with pinned ends and an offset load.

=head2 secant_max_stress_f32

Single-precision twin of L</secant_max_stress>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< secant_max_stress_f32($sigma, $e, $slenderness, $ecc) >>.

The inputs, limits, units and errors are the same as L</secant_max_stress>.

B<Example:>

    use Math::RiceMath::Stability qw(secant_max_stress_f32);
    printf "secant_max_stress_f32: %.10g N/mm^2\n", secant_max_stress_f32(100.0, 200000.0, 100.0, 0.2);



=head2 secant_yield_stress

Tells you the average stress at which an offset column first starts to yield (the material starts to deform for good). It is the reverse of C<< secant_max_stress >>.

B<Call:> C<< secant_yield_stress($yield_stress, $e, $slenderness, $ecc) >> and C<< secant_yield_stress_f32(...) >>, after C<< use Math::RiceMath::Stability qw(secant_yield_stress); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< yield_stress >> - Type number. Unit: stress. yield stress of the material. Limits: Finite, above 0.

C<< e >> - Type number. Unit: see meaning. elastic modulus, same unit. Limits: Finite, above 0.

C<< slenderness >> - Type number. Unit: see meaning. no unit. Limits: Finite, above 0.

C<< ecc >> - Type number. Unit: no unit. offset ratio, as for C<< secant_max_stress >>. Limits: Finite, above 0.

B<Result:> A number. The average stress at first yield, in the unit of C<< yield_stress >>.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: An input is not finite or is 0 or less. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

C<< Math::RiceMath::Stability::Error::NotConverged >>: the root search ended before it found a result. Check the inputs; they may be extreme.

B<Example:>

    use Math::RiceMath::Stability qw(secant_yield_stress);
    printf "secant_yield_stress: %.10g N/mm^2\n", secant_yield_stress(250.0, 200000.0, 100.0, 0.2);

Output:

    secant_yield_stress: 138.944935 N/mm^2

B<Method:> Searches by bisection for the stress at which the largest stress equals the yield stress.

=head2 secant_yield_stress_f32

Single-precision twin of L</secant_yield_stress>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< secant_yield_stress_f32($yield_stress, $e, $slenderness, $ecc) >>.

The inputs, limits, units and errors are the same as L</secant_yield_stress>.

B<Example:>

    use Math::RiceMath::Stability qw(secant_yield_stress_f32);
    printf "secant_yield_stress_f32: %.10g N/mm^2\n", secant_yield_stress_f32(250.0, 200000.0, 100.0, 0.2);



=head2 secant_max_stress_unequal

Tells you the largest stress in a column when the load is offset by different amounts at the two ends. Use it when the load does not push at the same distance from the centre line at both ends.

B<Call:> C<< secant_max_stress_unequal($sigma, $e, $slenderness, $ecc_a, $ecc_b) >> and C<< secant_max_stress_unequal_f32(...) >>, after C<< use Math::RiceMath::Stability qw(secant_max_stress_unequal); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< sigma >> - Type number. Unit: stress. average stress, force over area. Limits: Finite, 0 or more, and below the Euler stress.

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< slenderness >> - Type number. Unit: no unit. effective length over radius of gyration. Limits: Finite, above 0.

C<< ecc_a >> - Type number. Unit: no unit. offset ratio at end A. Limits: Finite; its size is at most C<< ecc_b >>; it may be negative.

C<< ecc_b >> - Type number. Unit: no unit. offset ratio at end B. Limits: Finite, 0 or more.

B<Result:> A number. The largest compressive stress, in the unit of C<< sigma >>.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< sigma >> is below 0 or not below the Euler stress; C<< e >> or C<< slenderness >> is 0 or less; C<< ecc_b >> is below 0; the size of C<< ecc_a >> is above C<< ecc_b >>; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(secant_max_stress_unequal);
    printf "secant_max_stress_unequal: %.10g N/mm^2\n", secant_max_stress_unequal(100.0, 200000.0, 100.0, 0.1, 0.2);

Output:

    secant_max_stress_unequal: 134.7374247 N/mm^2

B<Method:> The secant formula with a different offset at each end. It uses the plain secant formula when the two offsets are equal.

=head2 secant_max_stress_unequal_f32

Single-precision twin of L</secant_max_stress_unequal>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< secant_max_stress_unequal_f32($sigma, $e, $slenderness, $ecc_a, $ecc_b) >>.

The inputs, limits, units and errors are the same as L</secant_max_stress_unequal>.

B<Example:>

    use Math::RiceMath::Stability qw(secant_max_stress_unequal_f32);
    printf "secant_max_stress_unequal_f32: %.10g N/mm^2\n", secant_max_stress_unequal_f32(100.0, 200000.0, 100.0, 0.1, 0.2);



=head2 secant_yield_stress_unequal

Tells you the average stress at which the largest stress of a column with different end offsets reaches the yield stress.

B<Call:> C<< secant_yield_stress_unequal($yield_stress, $e, $slenderness, $ecc_a, $ecc_b) >> and C<< secant_yield_stress_unequal_f32(...) >>, after C<< use Math::RiceMath::Stability qw(secant_yield_stress_unequal); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< yield_stress >> - Type number. Unit: stress. yield stress. Limits: Finite, above 0.

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< slenderness >> - Type number. Unit: no unit. effective length over radius of gyration. Limits: Finite, above 0.

C<< ecc_a >> - Type number. Unit: no unit. offset ratio at end A. Limits: Finite; its size is at most C<< ecc_b >>; it may be negative.

C<< ecc_b >> - Type number. Unit: no unit. offset ratio at end B. Limits: Finite, 0 or more.

B<Result:> A number. The average stress at first yield, in the unit of C<< yield_stress >>.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< yield_stress >>, C<< e >> or C<< slenderness >> is 0 or less; C<< ecc_b >> is below 0; the size of C<< ecc_a >> is above C<< ecc_b >>; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

C<< Math::RiceMath::Stability::Error::NotConverged >>: the root search ended before it found a result. Check the inputs; they may be extreme.

B<Example:>

    use Math::RiceMath::Stability qw(secant_yield_stress_unequal);
    printf "secant_yield_stress_unequal: %.10g N/mm^2\n", secant_yield_stress_unequal(250.0, 200000.0, 100.0, 0.1, 0.2);

Output:

    secant_yield_stress_unequal: 146.8688607 N/mm^2

B<Method:> Searches by bisection for the average stress at which the largest stress equals the yield stress.

=head2 secant_yield_stress_unequal_f32

Single-precision twin of L</secant_yield_stress_unequal>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< secant_yield_stress_unequal_f32($yield_stress, $e, $slenderness, $ecc_a, $ecc_b) >>.

The inputs, limits, units and errors are the same as L</secant_yield_stress_unequal>.

B<Example:>

    use Math::RiceMath::Stability qw(secant_yield_stress_unequal_f32);
    printf "secant_yield_stress_unequal_f32: %.10g N/mm^2\n", secant_yield_stress_unequal_f32(250.0, 200000.0, 100.0, 0.1, 0.2);



=head2 johnson_transition

Tells you the slenderness where two column rules meet. Below it the column fails by yielding. Above it the column bends sideways.

B<Call:> C<< johnson_transition($yield_stress, $e) >> and C<< johnson_transition_f32(...) >>, after C<< use Math::RiceMath::Stability qw(johnson_transition); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< yield_stress >> - Type number. Unit: stress. yield stress. Limits: Finite, above 0.

C<< e >> - Type number. Unit: see meaning. elastic modulus, same unit. Limits: Finite, above 0.

B<Result:> A number. The transition slenderness (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< yield_stress >> or C<< e >> is not finite or is 0 or less. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(johnson_transition);
    printf "johnson_transition: %.10g\n", johnson_transition(250.0, 200000.0);

Output:

    johnson_transition: 125.6637061

B<Method:> Makes the parabola and the Euler curve meet with the same slope, and gives the slenderness at that point.

=head2 johnson_transition_f32

Single-precision twin of L</johnson_transition>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< johnson_transition_f32($yield_stress, $e) >>.

The inputs, limits, units and errors are the same as L</johnson_transition>.

B<Example:>

    use Math::RiceMath::Stability qw(johnson_transition_f32);
    printf "johnson_transition_f32: %.10g\n", johnson_transition_f32(250.0, 200000.0);



=head2 johnson_stress

Tells you the failure stress of a column of a given slenderness, for short and long columns with one rule. Use it when a column may yield before it bends.

B<Call:> C<< johnson_stress($yield_stress, $e, $slenderness) >> and C<< johnson_stress_f32(...) >>, after C<< use Math::RiceMath::Stability qw(johnson_stress); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< yield_stress >> - Type number. Unit: stress. yield stress. Limits: Finite, above 0.

C<< e >> - Type number. Unit: see meaning. elastic modulus, same unit. Limits: Finite, above 0.

C<< slenderness >> - Type number. Unit: see meaning. no unit. Limits: Finite, 0 or more.

B<Result:> A number. The stress, in the unit of C<< yield_stress >>. A slenderness of 0 gives the yield stress.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< yield_stress >> or C<< e >> is 0 or less; C<< slenderness >> is below 0; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(johnson_stress);
    printf "johnson_stress: %.10g N/mm^2\n", johnson_stress(250.0, 200000.0, 60.0);

Output:

    johnson_stress: 221.5034171 N/mm^2

B<Method:> A parabola below the transition slenderness, and the Euler stress above it.

=head2 johnson_stress_f32

Single-precision twin of L</johnson_stress>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< johnson_stress_f32($yield_stress, $e, $slenderness) >>.

The inputs, limits, units and errors are the same as L</johnson_stress>.

B<Example:>

    use Math::RiceMath::Stability qw(johnson_stress_f32);
    printf "johnson_stress_f32: %.10g N/mm^2\n", johnson_stress_f32(250.0, 200000.0, 60.0);



=head2 rankine_stress

Tells you the failure stress of a column by a second rule. This rule blends yielding and sideways bending in one smooth curve.

B<Call:> C<< rankine_stress($yield_stress, $e, $slenderness) >> and C<< rankine_stress_f32(...) >>, after C<< use Math::RiceMath::Stability qw(rankine_stress); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< yield_stress >> - Type number. Unit: stress. yield stress. Limits: Finite, above 0.

C<< e >> - Type number. Unit: see meaning. elastic modulus, same unit. Limits: Finite, above 0.

C<< slenderness >> - Type number. Unit: see meaning. no unit. Limits: Finite, 0 or more.

B<Result:> A number. The stress, in the unit of C<< yield_stress >>. A slenderness of 0 gives the yield stress.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< yield_stress >> or C<< e >> is 0 or less; C<< slenderness >> is below 0; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(rankine_stress);
    printf "rankine_stress: %.10g N/mm^2\n", rankine_stress(250.0, 200000.0, 100.0);

Output:

    rankine_stress: 110.3015081 N/mm^2

B<Method:> Combines the yield stress and the Euler stress as the reverse of the sum of their reverses.

=head2 rankine_stress_f32

Single-precision twin of L</rankine_stress>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< rankine_stress_f32($yield_stress, $e, $slenderness) >>.

The inputs, limits, units and errors are the same as L</rankine_stress>.

B<Example:>

    use Math::RiceMath::Stability qw(rankine_stress_f32);
    printf "rankine_stress_f32: %.10g N/mm^2\n", rankine_stress_f32(250.0, 200000.0, 100.0);



=head2 tangent_modulus

Tells you how stiff a material is at a given stress, when its stress-strain curve bends. Steel and aluminium without a clear yield point behave like this.

B<Call:> C<< tangent_modulus($e, $sigma_02, $n, $sigma) >> and C<< tangent_modulus_f32(...) >>, after C<< use Math::RiceMath::Stability qw(tangent_modulus); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< sigma_02 >> - Type number. Unit: stress. stress at 0.2 percent permanent strain. Limits: Finite, above 0.

C<< n >> - Type number. Unit: no unit. shape number of the curve. Limits: Finite, above 1.

C<< sigma >> - Type number. Unit: stress. stress at which you want the stiffness. Limits: Finite, 0 or more.

B<Result:> A number. The tangent modulus, in the unit of C<< e >>. At C<< sigma >> = 0 it equals C<< e >>.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< e >> or C<< sigma_02 >> is 0 or less; C<< n >> is 1 or less; C<< sigma >> is below 0; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(tangent_modulus);
    printf "tangent_modulus: %.10g N/mm^2\n", tangent_modulus(200000.0, 250.0, 10.0, 200.0);

Output:

    tangent_modulus: 63542.82416 N/mm^2

B<Method:> The tangent of a Ramberg-Osgood stress-strain curve.

=head2 tangent_modulus_f32

Single-precision twin of L</tangent_modulus>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< tangent_modulus_f32($e, $sigma_02, $n, $sigma) >>.

The inputs, limits, units and errors are the same as L</tangent_modulus>.

B<Example:>

    use Math::RiceMath::Stability qw(tangent_modulus_f32);
    printf "tangent_modulus_f32: %.10g N/mm^2\n", tangent_modulus_f32(200000.0, 250.0, 10.0, 200.0);



=head2 tangent_modulus_stress

Tells you the stress at which a column of a given slenderness starts to bend sideways, when the material stiffness falls as the stress grows.

B<Call:> C<< tangent_modulus_stress($e, $sigma_02, $n, $slenderness) >> and C<< tangent_modulus_stress_f32(...) >>, after C<< use Math::RiceMath::Stability qw(tangent_modulus_stress); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< sigma_02 >> - Type number. Unit: stress. stress at 0.2 percent permanent strain. Limits: Finite, above 0.

C<< n >> - Type number. Unit: no unit. shape number of the curve. Limits: Finite, above 1.

C<< slenderness >> - Type number. Unit: no unit. effective length over radius of gyration. Limits: Finite, above 0.

B<Result:> A number. The critical stress, in the unit of C<< e >>.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< e >>, C<< sigma_02 >> or C<< slenderness >> is 0 or less; C<< n >> is 1 or less; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

C<< Math::RiceMath::Stability::Error::NotConverged >>: the root search ended before it found a result. Check the inputs; they may be extreme.

B<Example:>

    use Math::RiceMath::Stability qw(tangent_modulus_stress);
    printf "tangent_modulus_stress: %.10g N/mm^2\n", tangent_modulus_stress(200000.0, 250.0, 10.0, 60.0);

Output:

    tangent_modulus_stress: 196.0729488 N/mm^2

B<Method:> Searches by bisection for the stress at which the Euler stress with the tangent modulus equals the stress.

=head2 tangent_modulus_stress_f32

Single-precision twin of L</tangent_modulus_stress>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< tangent_modulus_stress_f32($e, $sigma_02, $n, $slenderness) >>.

The inputs, limits, units and errors are the same as L</tangent_modulus_stress>.

B<Example:>

    use Math::RiceMath::Stability qw(tangent_modulus_stress_f32);
    printf "tangent_modulus_stress_f32: %.10g N/mm^2\n", tangent_modulus_stress_f32(200000.0, 250.0, 10.0, 60.0);



=head2 k_braced

Tells you how long a column behaves, as a share of its real length, when the frame cannot sway. Use the answer with C<< euler_load >>.

B<Call:> C<< k_braced($ga, $gb) >> and C<< k_braced_f32(...) >>, after C<< use Math::RiceMath::Stability qw(k_braced); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< ga >> - Type number. Unit: no unit. stiffness ratio at one end, the sum of column stiffness over the sum of beam stiffness. Limits: Finite, above 0. Tested from 0.000001 to 1000000.

C<< gb >> - Type number. Unit: see meaning. same ratio at the other end. Limits: Finite, above 0.

B<Result:> A number. The effective length factor K (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< ga >> or C<< gb >> is not finite or is 0 or less; or the result is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotConverged >>: the root search ended before it found a result. Check the inputs; they may be extreme.

B<Example:>

    use Math::RiceMath::Stability qw(k_braced);
    printf "k_braced: %.10g\n", k_braced(1.0, 1.0);

Output:

    k_braced: 0.7742650686

B<Method:> Solves the alignment chart equation for a frame that cannot sway, by a root search.

=head2 k_braced_f32

Single-precision twin of L</k_braced>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< k_braced_f32($ga, $gb) >>.

The inputs, limits, units and errors are the same as L</k_braced>.

B<Example:>

    use Math::RiceMath::Stability qw(k_braced_f32);
    printf "k_braced_f32: %.10g\n", k_braced_f32(1.0, 1.0);



=head2 k_sway

Tells you how long a column behaves, as a share of its real length, when the frame can sway. The answer is more than 1.

B<Call:> C<< k_sway($ga, $gb) >> and C<< k_sway_f32(...) >>, after C<< use Math::RiceMath::Stability qw(k_sway); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< ga >> - Type number. Unit: no unit. stiffness ratio at one end. Limits: Finite, above 0. Tested from 0.000001 to 1000000.

C<< gb >> - Type number. Unit: see meaning. same ratio at the other end. Limits: Finite, above 0.

B<Result:> A number. The effective length factor K (no unit), above 1.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< ga >> or C<< gb >> is not finite or is 0 or less; or the result is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotConverged >>: the root search ended before it found a result. Check the inputs; they may be extreme.

B<Example:>

    use Math::RiceMath::Stability qw(k_sway);
    printf "k_sway: %.10g\n", k_sway(1.0, 1.0);

Output:

    k_sway: 1.317275103

B<Method:> Solves the alignment chart equation for a frame that can sway, by a root search.

=head2 k_sway_f32

Single-precision twin of L</k_sway>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< k_sway_f32($ga, $gb) >>.

The inputs, limits, units and errors are the same as L</k_sway>.

B<Example:>

    use Math::RiceMath::Stability qw(k_sway_f32);
    printf "k_sway_f32: %.10g\n", k_sway_f32(1.0, 1.0);



=head2 g_for_k_braced

Tells you what end stiffness ratio one end of a braced frame column needs to reach a target effective length factor. It is the reverse of C<< k_braced >>.

B<Call:> C<< g_for_k_braced($k, $gb) >> and C<< g_for_k_braced_f32(...) >>, after C<< use Math::RiceMath::Stability qw(g_for_k_braced); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< k >> - Type number. Unit: no unit. target effective length factor. Limits: Finite, above 0.5 and below 1.

C<< gb >> - Type number. Unit: no unit. end stiffness ratio of the other end. Limits: Finite, above 0.

B<Result:> A number. The end stiffness ratio of the first end (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< k >> is not above 0.5 and below 1; C<< gb >> is 0 or less; an input is not finite; the target cannot be reached with this C<< gb >>. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(g_for_k_braced);
    printf "g_for_k_braced: %.10g\n", g_for_k_braced(0.8, 1.0);

Output:

    g_for_k_braced: 1.54403179

B<Method:> Solves the alignment equation of the braced frame for the stiffness ratio of one end.

=head2 g_for_k_braced_f32

Single-precision twin of L</g_for_k_braced>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< g_for_k_braced_f32($k, $gb) >>.

The inputs, limits, units and errors are the same as L</g_for_k_braced>.

B<Example:>

    use Math::RiceMath::Stability qw(g_for_k_braced_f32);
    printf "g_for_k_braced_f32: %.10g\n", g_for_k_braced_f32(0.8, 1.0);



=head2 g_for_k_sway

Tells you what end stiffness ratio one end of a sway frame column needs to reach a target effective length factor. It is the reverse of C<< k_sway >>.

B<Call:> C<< g_for_k_sway($k, $gb) >> and C<< g_for_k_sway_f32(...) >>, after C<< use Math::RiceMath::Stability qw(g_for_k_sway); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< k >> - Type number. Unit: no unit. target effective length factor. Limits: Finite, above 1.

C<< gb >> - Type number. Unit: no unit. end stiffness ratio of the other end. Limits: Finite, above 0.

B<Result:> A number. The end stiffness ratio of the first end (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< k >> is not above 1; C<< gb >> is 0 or less; an input is not finite; the target cannot be reached with this C<< gb >>. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(g_for_k_sway);
    printf "g_for_k_sway: %.10g\n", g_for_k_sway(1.5, 1.0);

Output:

    g_for_k_sway: 2.469126625

B<Method:> Solves the alignment equation of the sway frame for the stiffness ratio of one end.

=head2 g_for_k_sway_f32

Single-precision twin of L</g_for_k_sway>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< g_for_k_sway_f32($k, $gb) >>.

The inputs, limits, units and errors are the same as L</g_for_k_sway>.

B<Example:>

    use Math::RiceMath::Stability qw(g_for_k_sway_f32);
    printf "g_for_k_sway_f32: %.10g\n", g_for_k_sway_f32(1.5, 1.0);



=head2 stability_functions

Tells you the two stiffness numbers of a beam that carries a compression force. They change the stiffness of a member in a frame analysis when it is loaded in compression.

B<Call:> C<< stability_functions($p) >> and C<< stability_functions_f32(...) >>, after C<< use Math::RiceMath::Stability qw(stability_functions); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< p >> - Type number. Unit: no unit. compression force over the Euler force. Limits: Finite, 0 or more, and below 4.

B<Result:> A hash reference. Key C<< k >> is C<< s >>, the first stability function. Key C<< m >> is C<< c >>, the second one (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< p >> is below 0, is 4 or more, or is not finite; or a result is not finite. Method C<< field >> gives the first input that fails. Correct that input.

B<Example:>

    use Math::RiceMath::Stability qw(stability_functions);
    my $r = stability_functions(0.5);
    printf "stability_functions: s=%.10g\n", $r->{k};

Output:

    stability_functions: s=3.294465474

B<Method:> Closed formulas with sine and cosine of the load ratio; a series avoids loss of digits for small arguments.

=head2 stability_functions_f32

Single-precision twin of L</stability_functions>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< stability_functions_f32($p) >>.

The inputs, limits, units and errors are the same as L</stability_functions>.

B<Example:>

    use Math::RiceMath::Stability qw(stability_functions_f32);
    my $r = stability_functions_f32(0.5);
    printf "stability_functions_f32: s=%.10g\n", $r->{k};



=head2 amplification_uniform_load

Tells you by how much a compression force makes the bending of a column grow, when the sideways load is spread along the column.

B<Call:> C<< amplification_uniform_load($p) >> and C<< amplification_uniform_load_f32(...) >>, after C<< use Math::RiceMath::Stability qw(amplification_uniform_load); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< p >> - Type number. Unit: no unit. compression force over the Euler force of the column. Limits: Finite, 0 or more, and below 1.

B<Result:> A number. The factor by which the bending grows (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< p >> is below 0, is 1 or more, or is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_uniform_load);
    printf "amplification_uniform_load: %.10g\n", amplification_uniform_load(0.5);

Output:

    amplification_uniform_load: 2.029944629

B<Method:> A closed formula from the beam-column equation for pinned ends.

=head2 amplification_uniform_load_f32

Single-precision twin of L</amplification_uniform_load>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< amplification_uniform_load_f32($p) >>.

The inputs, limits, units and errors are the same as L</amplification_uniform_load>.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_uniform_load_f32);
    printf "amplification_uniform_load_f32: %.10g\n", amplification_uniform_load_f32(0.5);



=head2 amplification_point_load

Tells you by how much a compression force makes the bending of a column grow, when one sideways load acts at mid-span.

B<Call:> C<< amplification_point_load($p) >> and C<< amplification_point_load_f32(...) >>, after C<< use Math::RiceMath::Stability qw(amplification_point_load); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< p >> - Type number. Unit: no unit. compression force over the Euler force. Limits: Finite, 0 or more, and below 1.

B<Result:> A number. The factor by which the bending grows (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< p >> is below 0, is 1 or more, or is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_point_load);
    printf "amplification_point_load: %.10g\n", amplification_point_load(0.5);

Output:

    amplification_point_load: 1.816828127

B<Method:> A closed formula from the beam-column equation for pinned ends.

=head2 amplification_point_load_f32

Single-precision twin of L</amplification_point_load>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< amplification_point_load_f32($p) >>.

The inputs, limits, units and errors are the same as L</amplification_point_load>.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_point_load_f32);
    printf "amplification_point_load_f32: %.10g\n", amplification_point_load_f32(0.5);



=head2 amplification_end_moments

Tells you by how much a compression force makes the bending of a column grow, when moments act at the two ends.

B<Call:> C<< amplification_end_moments($p, $beta) >> and C<< amplification_end_moments_f32(...) >>, after C<< use Math::RiceMath::Stability qw(amplification_end_moments); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< p >> - Type number. Unit: no unit. compression force over the Euler force. Limits: Finite, 0 or more, and below 1.

C<< beta >> - Type number. Unit: no unit. ratio of the two end moments. Limits: Finite, from -1 to 1.

B<Result:> A number. The factor by which the bending grows (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< p >> is below 0, is 1 or more, or is not finite; C<< beta >> is outside -1 to 1 or not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_end_moments);
    printf "amplification_end_moments: %.10g\n", amplification_end_moments(0.5, 0.5);

Output:

    amplification_end_moments: 1.712017584

B<Method:> A closed formula from the beam-column equation for pinned ends.

=head2 amplification_end_moments_f32

Single-precision twin of L</amplification_end_moments>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< amplification_end_moments_f32($p, $beta) >>.

The inputs, limits, units and errors are the same as L</amplification_end_moments>.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_end_moments_f32);
    printf "amplification_end_moments_f32: %.10g\n", amplification_end_moments_f32(0.5, 0.5);



=head2 amplification_fixed_uniform_end

Tells you by how much a compression force makes the bending at the ends of a column grow, when both ends are fixed and the sideways load is spread along the column.

B<Call:> C<< amplification_fixed_uniform_end($p) >> and C<< amplification_fixed_uniform_end_f32(...) >>, after C<< use Math::RiceMath::Stability qw(amplification_fixed_uniform_end); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< p >> - Type number. Unit: no unit. compression force over the Euler force of the column. Limits: Finite, 0 or more, and below 4.

B<Result:> A number. The factor by which the bending at the ends grows (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< p >> is below 0, is 4 or more, or is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_fixed_uniform_end);
    printf "amplification_fixed_uniform_end: %.10g\n", amplification_fixed_uniform_end(1.0);

Output:

    amplification_fixed_uniform_end: 1.215854204

B<Method:> A closed formula from the beam-column equation.

=head2 amplification_fixed_uniform_end_f32

Single-precision twin of L</amplification_fixed_uniform_end>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< amplification_fixed_uniform_end_f32($p) >>.

The inputs, limits, units and errors are the same as L</amplification_fixed_uniform_end>.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_fixed_uniform_end_f32);
    printf "amplification_fixed_uniform_end_f32: %.10g\n", amplification_fixed_uniform_end_f32(1.0);



=head2 amplification_fixed_uniform_mid

Tells you by how much a compression force makes the bending at mid-span of a column grow, when both ends are fixed and the sideways load is spread along the column.

B<Call:> C<< amplification_fixed_uniform_mid($p) >> and C<< amplification_fixed_uniform_mid_f32(...) >>, after C<< use Math::RiceMath::Stability qw(amplification_fixed_uniform_mid); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< p >> - Type number. Unit: no unit. compression force over the Euler force of the column. Limits: Finite, 0 or more, and below 4.

B<Result:> A number. The factor by which the bending at mid-span grows (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< p >> is below 0, is 4 or more, or is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_fixed_uniform_mid);
    printf "amplification_fixed_uniform_mid: %.10g\n", amplification_fixed_uniform_mid(1.0);

Output:

    amplification_fixed_uniform_mid: 1.388010227

B<Method:> A closed formula from the beam-column equation.

=head2 amplification_fixed_uniform_mid_f32

Single-precision twin of L</amplification_fixed_uniform_mid>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< amplification_fixed_uniform_mid_f32($p) >>.

The inputs, limits, units and errors are the same as L</amplification_fixed_uniform_mid>.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_fixed_uniform_mid_f32);
    printf "amplification_fixed_uniform_mid_f32: %.10g\n", amplification_fixed_uniform_mid_f32(1.0);



=head2 amplification_fixed_point_load

Tells you by how much a compression force makes the bending of a column grow, when both ends are fixed and one sideways load acts at mid-span.

B<Call:> C<< amplification_fixed_point_load($p) >> and C<< amplification_fixed_point_load_f32(...) >>, after C<< use Math::RiceMath::Stability qw(amplification_fixed_point_load); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< p >> - Type number. Unit: no unit. compression force over the Euler force of the column. Limits: Finite, 0 or more, and below 4.

B<Result:> A number. The factor by which the bending grows (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< p >> is below 0, is 4 or more, or is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_fixed_point_load);
    printf "amplification_fixed_point_load: %.10g\n", amplification_fixed_point_load(1.0);

Output:

    amplification_fixed_point_load: 1.273239545

B<Method:> A closed formula from the beam-column equation.

=head2 amplification_fixed_point_load_f32

Single-precision twin of L</amplification_fixed_point_load>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< amplification_fixed_point_load_f32($p) >>.

The inputs, limits, units and errors are the same as L</amplification_fixed_point_load>.

B<Example:>

    use Math::RiceMath::Stability qw(amplification_fixed_point_load_f32);
    printf "amplification_fixed_point_load_f32: %.10g\n", amplification_fixed_point_load_f32(1.0);



=head2 deflection_amplification_uniform_load

Tells you by how much a compression force makes the sideways deflection of a column grow, when the ends are pinned and the sideways load is spread along the column.

B<Call:> C<< deflection_amplification_uniform_load($p) >> and C<< deflection_amplification_uniform_load_f32(...) >>, after C<< use Math::RiceMath::Stability qw(deflection_amplification_uniform_load); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< p >> - Type number. Unit: no unit. compression force over the Euler force of the column. Limits: Finite, 0 or more, and below 1.

B<Result:> A number. The factor by which the sideways deflection grows (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< p >> is below 0, is 1 or more, or is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(deflection_amplification_uniform_load);
    printf "deflection_amplification_uniform_load: %.10g\n", deflection_amplification_uniform_load(0.5);

Output:

    deflection_amplification_uniform_load: 2.003620011

B<Method:> A closed formula from the beam-column equation.

=head2 deflection_amplification_uniform_load_f32

Single-precision twin of L</deflection_amplification_uniform_load>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< deflection_amplification_uniform_load_f32($p) >>.

The inputs, limits, units and errors are the same as L</deflection_amplification_uniform_load>.

B<Example:>

    use Math::RiceMath::Stability qw(deflection_amplification_uniform_load_f32);
    printf "deflection_amplification_uniform_load_f32: %.10g\n", deflection_amplification_uniform_load_f32(0.5);



=head2 deflection_amplification_point_load

Tells you by how much a compression force makes the sideways deflection of a column grow, when the ends are pinned and one sideways load acts at mid-span.

B<Call:> C<< deflection_amplification_point_load($p) >> and C<< deflection_amplification_point_load_f32(...) >>, after C<< use Math::RiceMath::Stability qw(deflection_amplification_point_load); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< p >> - Type number. Unit: no unit. compression force over the Euler force of the column. Limits: Finite, 0 or more, and below 1.

B<Result:> A number. The factor by which the sideways deflection grows (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< p >> is below 0, is 1 or more, or is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(deflection_amplification_point_load);
    printf "deflection_amplification_point_load: %.10g\n", deflection_amplification_point_load(0.5);

Output:

    deflection_amplification_point_load: 1.986287824

B<Method:> A closed formula from the beam-column equation.

=head2 deflection_amplification_point_load_f32

Single-precision twin of L</deflection_amplification_point_load>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< deflection_amplification_point_load_f32($p) >>.

The inputs, limits, units and errors are the same as L</deflection_amplification_point_load>.

B<Example:>

    use Math::RiceMath::Stability qw(deflection_amplification_point_load_f32);
    printf "deflection_amplification_point_load_f32: %.10g\n", deflection_amplification_point_load_f32(0.5);



=head2 deflection_amplification_fixed_uniform_load

Tells you by how much a compression force makes the sideways deflection of a column grow, when both ends are fixed and the sideways load is spread along the column.

B<Call:> C<< deflection_amplification_fixed_uniform_load($p) >> and C<< deflection_amplification_fixed_uniform_load_f32(...) >>, after C<< use Math::RiceMath::Stability qw(deflection_amplification_fixed_uniform_load); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< p >> - Type number. Unit: no unit. compression force over the Euler force of the column. Limits: Finite, 0 or more, and below 4.

B<Result:> A number. The factor by which the sideways deflection grows (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< p >> is below 0, is 4 or more, or is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(deflection_amplification_fixed_uniform_load);
    printf "deflection_amplification_fixed_uniform_load: %.10g\n", deflection_amplification_fixed_uniform_load(1.0);

Output:

    deflection_amplification_fixed_uniform_load: 1.328877796

B<Method:> A closed formula from the beam-column equation.

=head2 deflection_amplification_fixed_uniform_load_f32

Single-precision twin of L</deflection_amplification_fixed_uniform_load>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< deflection_amplification_fixed_uniform_load_f32($p) >>.

The inputs, limits, units and errors are the same as L</deflection_amplification_fixed_uniform_load>.

B<Example:>

    use Math::RiceMath::Stability qw(deflection_amplification_fixed_uniform_load_f32);
    printf "deflection_amplification_fixed_uniform_load_f32: %.10g\n", deflection_amplification_fixed_uniform_load_f32(1.0);



=head2 deflection_amplification_fixed_point_load

Tells you by how much a compression force makes the sideways deflection of a column grow, when both ends are fixed and one sideways load acts at mid-span.

B<Call:> C<< deflection_amplification_fixed_point_load($p) >> and C<< deflection_amplification_fixed_point_load_f32(...) >>, after C<< use Math::RiceMath::Stability qw(deflection_amplification_fixed_point_load); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< p >> - Type number. Unit: no unit. compression force over the Euler force of the column. Limits: Finite, 0 or more, and below 4.

B<Result:> A number. The factor by which the sideways deflection grows (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< p >> is below 0, is 4 or more, or is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(deflection_amplification_fixed_point_load);
    printf "deflection_amplification_fixed_point_load: %.10g\n", deflection_amplification_fixed_point_load(1.0);

Output:

    deflection_amplification_fixed_point_load: 1.328877796

B<Method:> A closed formula from the beam-column equation.

=head2 deflection_amplification_fixed_point_load_f32

Single-precision twin of L</deflection_amplification_fixed_point_load>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< deflection_amplification_fixed_point_load_f32($p) >>.

The inputs, limits, units and errors are the same as L</deflection_amplification_fixed_point_load>.

B<Example:>

    use Math::RiceMath::Stability qw(deflection_amplification_fixed_point_load_f32);
    printf "deflection_amplification_fixed_point_load_f32: %.10g\n", deflection_amplification_fixed_point_load_f32(1.0);



=head2 ltb_moment

Tells you the bending moment at which a deep, narrow beam twists and falls sideways. You need it when a beam has no side support along its span.

B<Call:> C<< ltb_moment($e, $g, $iy, $j, $cw, $l, $k, $kw) >> and C<< ltb_moment_f32(...) >>, after C<< use Math::RiceMath::Stability qw(ltb_moment); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< g >> - Type number. Unit: stress. shear modulus. Limits: Finite, above 0.

C<< iy >> - Type number. Unit: length to the power 4. second moment of area about the weak axis. Limits: Finite, above 0.

C<< j >> - Type number. Unit: length to the power 4. torsion constant. Limits: Finite, above 0.

C<< cw >> - Type number. Unit: length to the power 6. warping constant. Limits: Finite, 0 or more.

C<< l >> - Type number. Unit: length. span between side supports. Limits: Finite, above 0.

C<< k >> - Type number. Unit: no unit. effective length factor for sideways bending. Limits: Finite, above 0.

C<< kw >> - Type number. Unit: no unit. effective length factor for warping. Limits: Finite, above 0.

B<Result:> A number. The critical moment (force times length).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< cw >> is below 0; any other input is 0 or less; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(ltb_moment);
    printf "ltb_moment: %.10g N mm\n", ltb_moment(200000.0, 77000.0, 1000000.0, 10000.0, 1000000000.0, 3000.0, 1.0, 1.0);

Output:

    ltb_moment: 14730348.01 N mm

B<Method:> The elastic formula for a beam with equal end moments, with one term for twisting and one for warping.

=head2 ltb_moment_f32

Single-precision twin of L</ltb_moment>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< ltb_moment_f32($e, $g, $iy, $j, $cw, $l, $k, $kw) >>.

The inputs, limits, units and errors are the same as L</ltb_moment>.

B<Example:>

    use Math::RiceMath::Stability qw(ltb_moment_f32);
    printf "ltb_moment_f32: %.10g N mm\n", ltb_moment_f32(200000.0, 77000.0, 1000000.0, 10000.0, 1000000000.0, 3000.0, 1.0, 1.0);



=head2 ltb_length

Tells you how long a beam may span between side supports before a given moment makes it fall sideways. It is the reverse of C<< ltb_moment >> with both factors at 1.

B<Call:> C<< ltb_length($e, $g, $iy, $j, $cw, $m) >> and C<< ltb_length_f32(...) >>, after C<< use Math::RiceMath::Stability qw(ltb_length); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< g >> - Type number. Unit: stress. shear modulus. Limits: Finite, above 0.

C<< iy >> - Type number. Unit: length to the power 4. weak axis second moment of area. Limits: Finite, above 0.

C<< j >> - Type number. Unit: length to the power 4. torsion constant. Limits: Finite, above 0.

C<< cw >> - Type number. Unit: length to the power 6. warping constant. Limits: Finite, 0 or more.

C<< m >> - Type number. Unit: force times length. target moment. Limits: Finite, above 0.

B<Result:> A number. The span (length).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< cw >> is below 0; any other input is 0 or less; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(ltb_length);
    printf "ltb_length: %.10g mm\n", ltb_length(200000.0, 77000.0, 1000000.0, 10000.0, 1000000000.0, 10000000.0);

Output:

    ltb_length: 4175.416181 mm

B<Method:> Solves the critical moment formula for the span.

=head2 ltb_length_f32

Single-precision twin of L</ltb_length>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< ltb_length_f32($e, $g, $iy, $j, $cw, $m) >>.

The inputs, limits, units and errors are the same as L</ltb_length>.

B<Example:>

    use Math::RiceMath::Stability qw(ltb_length_f32);
    printf "ltb_length_f32: %.10g mm\n", ltb_length_f32(200000.0, 77000.0, 1000000.0, 10000.0, 1000000000.0, 10000000.0);



=head2 ltb_moment_monosymmetric

Tells you the bending moment at which a beam with unequal flanges twists and falls sideways. Use it when the section has one line of symmetry.

B<Call:> C<< ltb_moment_monosymmetric($e, $g, $iy, $j, $cw, $beta_x, $l) >> and C<< ltb_moment_monosymmetric_f32(...) >>, after C<< use Math::RiceMath::Stability qw(ltb_moment_monosymmetric); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< g >> - Type number. Unit: stress. shear modulus. Limits: Finite, above 0.

C<< iy >> - Type number. Unit: length to the power 4. second moment of area about the weak axis. Limits: Finite, above 0.

C<< j >> - Type number. Unit: length to the power 4. torsion constant. Limits: Finite, above 0.

C<< cw >> - Type number. Unit: length to the power 6. warping constant. Limits: Finite, 0 or more.

C<< beta_x >> - Type number. Unit: length. asymmetry length of the section. Limits: Finite; it may be negative. A positive value puts the larger flange in compression.

C<< l >> - Type number. Unit: length. span between side supports. Limits: Finite, above 0.

B<Result:> A number. The critical moment (force times length).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< cw >> is below 0; C<< e >>, C<< g >>, C<< iy >>, C<< j >> or C<< l >> is 0 or less; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(ltb_moment_monosymmetric);
    printf "ltb_moment_monosymmetric: %.10g N mm\n", ltb_moment_monosymmetric(200000.0, 77000.0, 1000000.0, 10000.0, 1000000000.0, 50.0, 3000.0);

Output:

    ltb_moment_monosymmetric: 21200864.24 N mm

B<Method:> The elastic formula for a beam with one line of symmetry, with a term for the asymmetry of the section.

=head2 ltb_moment_monosymmetric_f32

Single-precision twin of L</ltb_moment_monosymmetric>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< ltb_moment_monosymmetric_f32($e, $g, $iy, $j, $cw, $beta_x, $l) >>.

The inputs, limits, units and errors are the same as L</ltb_moment_monosymmetric>.

B<Example:>

    use Math::RiceMath::Stability qw(ltb_moment_monosymmetric_f32);
    printf "ltb_moment_monosymmetric_f32: %.10g N mm\n", ltb_moment_monosymmetric_f32(200000.0, 77000.0, 1000000.0, 10000.0, 1000000000.0, 50.0, 3000.0);



=head2 plate_k_compression

Tells you the buckling coefficient of a flat rectangular plate that is pushed along its length. Use it before C<< plate_critical_stress >>.

B<Call:> C<< plate_k_compression($alpha) >> and C<< plate_k_compression_f32(...) >>, after C<< use Math::RiceMath::Stability qw(plate_k_compression); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< alpha >> - Type number. Unit: no unit. length over width of the plate. Limits: Finite, above 0. Tested from 0.1 to 1000000.

B<Result:> A hash reference. Key C<< k >> is the buckling coefficient (no unit). Key C<< m >> is the number of half waves, as a number (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< alpha >> is not finite or is 0 or less. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(plate_k_compression);
    my $r = plate_k_compression(2.4);
    printf "plate_k_compression: k=%.10g m=%.10g\n", $r->{k}, $r->{m};

Output:

    plate_k_compression: k=4.134444444 m=2

B<Method:> Takes the lowest coefficient over the whole numbers of half waves, for a plate with simply supported edges.

=head2 plate_k_compression_f32

Single-precision twin of L</plate_k_compression>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< plate_k_compression_f32($alpha) >>.

The inputs, limits, units and errors are the same as L</plate_k_compression>.

B<Example:>

    use Math::RiceMath::Stability qw(plate_k_compression_f32);
    my $r = plate_k_compression_f32(2.4);
    printf "plate_k_compression_f32: k=%.10g m=%.10g\n", $r->{k}, $r->{m};



=head2 plate_k_biaxial

Tells you the buckling coefficient of a flat plate that is pushed along its length and also pushed or pulled across its width.

B<Call:> C<< plate_k_biaxial($alpha, $phi) >> and C<< plate_k_biaxial_f32(...) >>, after C<< use Math::RiceMath::Stability qw(plate_k_biaxial); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< alpha >> - Type number. Unit: no unit. length over width. Limits: Finite, above 0. Tested from 0.1 to 1000000.

C<< phi >> - Type number. Unit: no unit. cross stress over length stress. Limits: Finite, at most 2. A negative value means a pull.

B<Result:> A hash reference. Key C<< k >> is the buckling coefficient (no unit). Key C<< m >> is the number of half waves, as a number (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< alpha >> is 0 or less; C<< phi >> is above 2; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(plate_k_biaxial);
    my $r = plate_k_biaxial(2.4, 0.5);
    printf "plate_k_biaxial: k=%.10g m=%.10g\n", $r->{k}, $r->{m};

Output:

    plate_k_biaxial: k=2.044745132 m=1

B<Method:> Takes the lowest coefficient over the whole numbers of half waves, with the cross stress added.

=head2 plate_k_biaxial_f32

Single-precision twin of L</plate_k_biaxial>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< plate_k_biaxial_f32($alpha, $phi) >>.

The inputs, limits, units and errors are the same as L</plate_k_biaxial>.

B<Example:>

    use Math::RiceMath::Stability qw(plate_k_biaxial_f32);
    my $r = plate_k_biaxial_f32(2.4, 0.5);
    printf "plate_k_biaxial_f32: k=%.10g m=%.10g\n", $r->{k}, $r->{m};



=head2 plate_critical_stress

Tells you the stress at which a flat plate starts to buckle, when you know its coefficient, material, thickness and width.

B<Call:> C<< plate_critical_stress($k, $e, $nu, $t, $b) >> and C<< plate_critical_stress_f32(...) >>, after C<< use Math::RiceMath::Stability qw(plate_critical_stress); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< k >> - Type number. Unit: no unit. buckling coefficient. Limits: Finite, above 0.

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< nu >> - Type number. Unit: no unit. Poisson's ratio of the material, how much it gets thinner when you stretch it. Limits: Finite, above -1 and at most 0.5.

C<< t >> - Type number. Unit: length. plate thickness. Limits: Finite, above 0.

C<< b >> - Type number. Unit: length, same unit as C<< t >>. plate width. Limits: Finite, above 0.

B<Result:> A number. The critical stress, in the unit of C<< e >>.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< k >>, C<< e >>, C<< t >> or C<< b >> is 0 or less; C<< nu >> is outside its range; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(plate_critical_stress);
    printf "plate_critical_stress: %.10g N/mm^2\n", plate_critical_stress(4.0, 200000.0, 0.3, 10.0, 200.0);

Output:

    plate_critical_stress: 1807.619854 N/mm^2

B<Method:> The classic plate buckling formula: C<< k >> times a stiffness term times thickness over width, squared.

=head2 plate_critical_stress_f32

Single-precision twin of L</plate_critical_stress>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< plate_critical_stress_f32($k, $e, $nu, $t, $b) >>.

The inputs, limits, units and errors are the same as L</plate_critical_stress>.

B<Example:>

    use Math::RiceMath::Stability qw(plate_critical_stress_f32);
    printf "plate_critical_stress_f32: %.10g N/mm^2\n", plate_critical_stress_f32(4.0, 200000.0, 0.3, 10.0, 200.0);



=head2 plate_k_compression_clamped

Tells you the buckling coefficient of a plate that is pressed on two opposite edges and clamped on its long sides, and the number of half waves.

B<Call:> C<< plate_k_compression_clamped($alpha) >> and C<< plate_k_compression_clamped_f32(...) >>, after C<< use Math::RiceMath::Stability qw(plate_k_compression_clamped); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< alpha >> - Type number. Unit: no unit. plate length over plate width. Limits: Finite, above 0.

B<Result:> A hash reference. Key C<< k >> is the buckling coefficient (no unit). Key C<< m >> is the number of half waves, as a number (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< alpha >> is 0 or less or is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

C<< Math::RiceMath::Stability::Error::NotConverged >>: the root search ended before it found a result. Check the inputs; they may be extreme.

B<Example:>

    use Math::RiceMath::Stability qw(plate_k_compression_clamped);
    my $r = plate_k_compression_clamped(2.4);
    printf "plate_k_compression_clamped: k=%.10g m=%.10g\n", $r->{k}, $r->{m};

Output:

    plate_k_compression_clamped: k=7.055214638 m=4

B<Method:> Solves the buckling equation of the clamped plate for each half-wave count and takes the lowest coefficient.

=head2 plate_k_compression_clamped_f32

Single-precision twin of L</plate_k_compression_clamped>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< plate_k_compression_clamped_f32($alpha) >>.

The inputs, limits, units and errors are the same as L</plate_k_compression_clamped>.

B<Example:>

    use Math::RiceMath::Stability qw(plate_k_compression_clamped_f32);
    my $r = plate_k_compression_clamped_f32(2.4);
    printf "plate_k_compression_clamped_f32: k=%.10g m=%.10g\n", $r->{k}, $r->{m};



=head2 plate_k_compression_free_edge

Tells you the buckling coefficient of a plate that is pressed on two opposite edges, held on one long side and free on the other.

B<Call:> C<< plate_k_compression_free_edge($alpha, $nu) >> and C<< plate_k_compression_free_edge_f32(...) >>, after C<< use Math::RiceMath::Stability qw(plate_k_compression_free_edge); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< alpha >> - Type number. Unit: no unit. plate length over plate width. Limits: Finite, above 0.

C<< nu >> - Type number. Unit: no unit. Poisson's ratio. Limits: Finite, 0 or more and at most 0.5.

B<Result:> A number. The buckling coefficient C<< k >> (no unit).

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< alpha >> is 0 or less; C<< nu >> is outside 0 to 0.5; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

C<< Math::RiceMath::Stability::Error::NotConverged >>: the root search ended before it found a result. Check the inputs; they may be extreme.

B<Example:>

    use Math::RiceMath::Stability qw(plate_k_compression_free_edge);
    printf "plate_k_compression_free_edge: %.10g\n", plate_k_compression_free_edge(2.4, 0.3);

Output:

    plate_k_compression_free_edge: 0.5938289385

B<Method:> Finds the lowest root of the buckling equation of the plate with one free edge.

=head2 plate_k_compression_free_edge_f32

Single-precision twin of L</plate_k_compression_free_edge>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< plate_k_compression_free_edge_f32($alpha, $nu) >>.

The inputs, limits, units and errors are the same as L</plate_k_compression_free_edge>.

B<Example:>

    use Math::RiceMath::Stability qw(plate_k_compression_free_edge_f32);
    printf "plate_k_compression_free_edge_f32: %.10g\n", plate_k_compression_free_edge_f32(2.4, 0.3);



=head2 torsional_load

Tells you the force at which a thin open section, such as an angle or a channel, starts to twist along its length.

B<Call:> C<< torsional_load($e, $g, $j, $cw, $l_z, $r0) >> and C<< torsional_load_f32(...) >>, after C<< use Math::RiceMath::Stability qw(torsional_load); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< e >> - Type number. Unit: stress. elastic modulus. Limits: Finite, above 0.

C<< g >> - Type number. Unit: stress. shear modulus. Limits: Finite, above 0.

C<< j >> - Type number. Unit: length to the power 4. torsion constant. Limits: Finite, above 0.

C<< cw >> - Type number. Unit: length to the power 6. warping constant. Limits: Finite, 0 or more.

C<< l_z >> - Type number. Unit: length. effective length for twisting. Limits: Finite, above 0.

C<< r0 >> - Type number. Unit: length. polar radius of gyration about the shear centre. Limits: Finite, above 0.

B<Result:> A number. The force at which twisting starts.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< cw >> is below 0; any other input is 0 or less; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(torsional_load);
    printf "torsional_load: %.10g N\n", torsional_load(200000.0, 77000.0, 10000.0, 1000000000.0, 3000.0, 100.0);

Output:

    torsional_load: 98932.45422 N

B<Method:> Adds the twist stiffness of the section and its warping stiffness, then divides by the polar radius squared.

=head2 torsional_load_f32

Single-precision twin of L</torsional_load>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< torsional_load_f32($e, $g, $j, $cw, $l_z, $r0) >>.

The inputs, limits, units and errors are the same as L</torsional_load>.

B<Example:>

    use Math::RiceMath::Stability qw(torsional_load_f32);
    printf "torsional_load_f32: %.10g N\n", torsional_load_f32(200000.0, 77000.0, 10000.0, 1000000000.0, 3000.0, 100.0);



=head2 flexural_torsional_symmetric

Tells you the buckling force of a column that bends and twists together, when the section has one line of symmetry.

B<Call:> C<< flexural_torsional_symmetric($py, $pz, $h) >> and C<< flexural_torsional_symmetric_f32(...) >>, after C<< use Math::RiceMath::Stability qw(flexural_torsional_symmetric); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< py >> - Type number. Unit: force. Euler force for bending. Limits: Finite, above 0.

C<< pz >> - Type number. Unit: force. force for pure twisting. Limits: Finite, above 0.

C<< h >> - Type number. Unit: no unit. shape factor. Limits: Above 0 and at most 1.

B<Result:> A number. The smaller force at which bending and twisting buckle together.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: C<< py >>, C<< pz >> or C<< h >> is 0 or less; C<< h >> is above 1; an input is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

B<Example:>

    use Math::RiceMath::Stability qw(flexural_torsional_symmetric);
    printf "flexural_torsional_symmetric: %.10g N\n", flexural_torsional_symmetric(1000.0, 800.0, 0.8);

Output:

    flexural_torsional_symmetric: 609.6117968 N

B<Method:> Solves a quadratic equation and takes the smaller root.

=head2 flexural_torsional_symmetric_f32

Single-precision twin of L</flexural_torsional_symmetric>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< flexural_torsional_symmetric_f32($py, $pz, $h) >>.

The inputs, limits, units and errors are the same as L</flexural_torsional_symmetric>.

B<Example:>

    use Math::RiceMath::Stability qw(flexural_torsional_symmetric_f32);
    printf "flexural_torsional_symmetric_f32: %.10g N\n", flexural_torsional_symmetric_f32(1000.0, 800.0, 0.8);



=head2 flexural_torsional_load

Tells you the buckling force of a column that bends and twists together, when the section has no line of symmetry.

B<Call:> C<< flexural_torsional_load($px, $py, $pz, $x0, $y0, $r0) >> and C<< flexural_torsional_load_f32(...) >>, after C<< use Math::RiceMath::Stability qw(flexural_torsional_load); >>. The C<< _f32 >> call has the same arguments. It rounds the inputs and the result to single precision (C C<< float >>).

B<Inputs:>

C<< px >> - Type number. Unit: force. Euler force about the first axis. Limits: Finite, above 0.

C<< py >> - Type number. Unit: force. Euler force about the second axis. Limits: Finite, above 0.

C<< pz >> - Type number. Unit: force. force for pure twisting. Limits: Finite, above 0.

C<< x0 >> - Type number. Unit: length. shear centre offset in the first direction. Limits: Finite; it may be negative.

C<< y0 >> - Type number. Unit: length. shear centre offset in the second direction. Limits: Finite; it may be negative.

C<< r0 >> - Type number. Unit: length. polar radius about the shear centre. Limits: Finite, above 0. Its square must be above C<< x0 >> squared plus C<< y0 >> squared.

B<Result:> A number. The smallest force at which bending and twisting buckle together.

B<Errors:>

C<< Math::RiceMath::Stability::Error::InvalidInput >>: A force or C<< r0 >> is 0 or less; an offset is not finite. Method C<< field >> gives the first input that fails. Correct that input.

C<< Math::RiceMath::Stability::Error::NotFinite >>: the result is too large for the type. Use smaller values.

C<< Math::RiceMath::Stability::Error::NotConverged >>: the root search ended before it found a result. Check the inputs; they may be extreme.

B<Example:>

    use Math::RiceMath::Stability qw(flexural_torsional_load);
    printf "flexural_torsional_load: %.10g N\n", flexural_torsional_load(1000.0, 900.0, 800.0, 10.0, 5.0, 100.0);

Output:

    flexural_torsional_load: 764.4207776 N

B<Method:> Finds the lowest root of the coupled cubic equation by a root search.

=head2 flexural_torsional_load_f32

Single-precision twin of L</flexural_torsional_load>. It has the same arguments and the same result shape. It rounds the inputs and the result to single precision (C C<float>). Then it widens the result to a Perl number.

B<Call:> C<< flexural_torsional_load_f32($px, $py, $pz, $x0, $y0, $r0) >>.

The inputs, limits, units and errors are the same as L</flexural_torsional_load>.

B<Example:>

    use Math::RiceMath::Stability qw(flexural_torsional_load_f32);
    printf "flexural_torsional_load_f32: %.10g N\n", flexural_torsional_load_f32(1000.0, 900.0, 800.0, 10.0, 5.0, 100.0);



=head1 ERRORS

A call with the wrong number of arguments dies with a text message that names
the expected arguments. A native failure dies with an object. Its class derives
from C<Math::RiceMath::Stability::Error>. Catch it with C<eval>, save C<$@> at
once, and test C<ref> before C<< ->isa >>:

    my $ok = eval { euler_load( 0, 1, 1 ); 1 };
    if ( !$ok ) {
        my $error = $@;
        die $error if !ref $error || !$error->isa('Math::RiceMath::Stability::Error');
        print $error->kind_name, "\n";
    }

Rethrow an exception that you do not know.

The classes below C<Math::RiceMath::Stability::Error::> are:

=over 4

=item C<InvalidInput>

An input is not finite or is outside its limits.

=item C<NotFinite>

The result is not finite in the chosen precision.

=item C<NotConverged>

A root search did not converge.

=item C<NullPointer>

The C layer got a null output pointer.

=item C<Panic>

The C layer caught an internal panic.

=item C<UnknownError>

The C layer gave an error kind that the module does not know.

=item C<LibraryNotFound>

The shared library is missing. The message names C<RICEMATH_STABILITY_LIB>,
the library filenames for the platform, and the releases page.

=back

An exception object has these fields (methods):

=over 4

=item C<message>

The text. The object gives this text when you print it.

=item C<status>

The status code. It is C<kind + 256 * (position + 1)> when a position is present,
otherwise C<kind>.

=item C<kind> and C<kind_name>

The number and the name of the error kind, for example C<invalid_input>.

=item C<field>

The name of the input that failed, for example C<e>.

=item C<position>

The zero-based position of that argument, or C<undef>.

=item C<reason>

The reason text of the C layer.

=item C<expected>, C<found>, C<index>, C<expected_value>, C<found_value>

Details, or C<undef> when the C layer gives none. C<NotConverged> uses C<found>
for the number of steps.

=back

Each exception owns its details. A later call cannot change them.
C<LibraryNotFound> has a message and no status or detail fields.

=head1 NUMBER TYPES AND ACCURACY

A result is a Perl number. A pair function gives a hash reference with the keys
C<k> and C<m>. A function without a suffix works in double precision (C
C<double>). A function with the suffix C<_f32> rounds the inputs and the result
to single precision (C C<float>). It then widens the result to a Perl number. The
two precisions can give different results. Use a Perl with double-precision or
wider numbers to keep the double results.
Integer, string and floating-point inputs pass through L<FFI::Platypus> as
C<double> or C<float> arguments. This module does not have a separate integer
or string input check. Use numeric values in the limits of the called function.
The conversion can round a value that the selected precision cannot represent.

C<$Math::RiceMath::Stability::VERSION> is the version of the Perl module.

The library checks its results against an independent reference. The reference
is mpmath, a Python library that works with 60 digits. For many rows, numpy and
scipy give a second check. The validation report records 656 rows for C<float64>
(double precision) and 655 rows for C<float32> (single precision). Of these rows,
72 and 76 check that the function gives an error for bad input.

Each row has its own bound: the result may differ from the reference by
C<k * eps * scale>. Here C<eps> is the smallest step between two numbers of the
type, and C<scale> is the size of the expected result. The largest error is 4709
times C<eps * scale> for C<float64> and 4991 times C<eps * scale> for C<float32>.
Both are for C<secant_max_stress>. Near a critical load, a small change of an
input can change the result a lot. The error then grows. The report is evidence
for the tested cases. It is not a promise for every input.

=head1 SEE ALSO

L<Math::RiceMath::Stability::Error>, L<Math::RiceMath::Stability::FFI>,
L<Math::RiceMath>, L<FFI::Platypus>.

L<https://github.com/ricemath/ricemath-stability/blob/HEAD/docs/perl.md>

L<https://ricemath.com/>

=head1 SUPPORT

Report bugs and ask questions at
L<https://github.com/ricemath/ricemath-stability/issues>.

Read the documentation at L<https://metacpan.org/pod/Math::RiceMath::Stability>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. L<https://justanyone.com>

This library is free software. It is licensed under MIT OR Apache-2.0.

=cut
