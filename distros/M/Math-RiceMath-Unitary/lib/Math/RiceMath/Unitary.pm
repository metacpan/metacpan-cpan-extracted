package Math::RiceMath::Unitary;
use strict;
use warnings;
use Exporter 'import';
use Carp qw(croak);
use Math::RiceMath::Unitary::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my @table = (
    [ 'weyl_chamber',       'rm_unitary_weyl_chamber',       'phases:R4',              'Chamber' ],
    [ 'zxz_angles',         'rm_unitary_zxz_angles',         'u:Mat2',                 'Euler' ],
    [ 'xyx_angles',         'rm_unitary_xyx_angles',         'u:Mat2',                 'Euler' ],
    [ 'xzx_angles',         'rm_unitary_xzx_angles',         'u:Mat2',                 'Euler' ],
    [ 'yzy_angles',         'rm_unitary_yzy_angles',         'u:Mat2',                 'Euler' ],
    [ 'zyz_angles',         'rm_unitary_zyz_angles',         'u:Mat2',                 'Euler' ],
    [ 'u3_angles',          'rm_unitary_u3_angles',          'u:Mat2',                 'Euler' ],
    [ 'zsx_angles',         'rm_unitary_zsx_angles',         'u:Mat2',                 'R4' ],
    [ 'psx_angles',         'rm_unitary_psx_angles',         'u:Mat2',                 'R4' ],
    [ 'rx',                 'rm_unitary_rx',                 'theta:T',                'Mat2' ],
    [ 'ry',                 'rm_unitary_ry',                 'theta:T',                'Mat2' ],
    [ 'rz',                 'rm_unitary_rz',                 'theta:T',                'Mat2' ],
    [ 'u3',                 'rm_unitary_u3',                 'theta:T phi:T lambda:T', 'Mat2' ],
    [ 'canonical_gate',     'rm_unitary_canonical_gate',     'a:T b:T c:T',            'Mat4' ],
    [ 'kron',               'rm_unitary_kron',               'a:Mat2 b:Mat2',          'Mat4' ],
    [ 'rxx',                'rm_unitary_rxx',                'theta:T',                'Mat4' ],
    [ 'ryy',                'rm_unitary_ryy',                'theta:T',                'Mat4' ],
    [ 'rzz',                'rm_unitary_rzz',                'theta:T',                'Mat4' ],
    [ 'cphase',             'rm_unitary_cphase',             'phi:T',                  'Mat4' ],
    [ 'fsim',               'rm_unitary_fsim',               'theta:T phi:T',          'Mat4' ],
    [ 'controlled',         'rm_unitary_controlled',         'u:Mat2',                 'Mat4' ],
    [ 'makhlin_invariants', 'rm_unitary_makhlin_invariants', 'u:Mat4',                 'R3' ],
    [ 'makhlin_from_weyl',  'rm_unitary_makhlin_from_weyl',  'c:R3',                   'R3' ],
    [ 'entangling_power_from_weyl', 'rm_unitary_entangling_power_from_weyl', 'c:R3',   'T' ],
    [ 'entangling_power',           'rm_unitary_entangling_power',           'u:Mat4', 'T' ],
    [ 'locally_equivalent', 'rm_unitary_locally_equivalent', 'u:Mat4 v:Mat4 tol:T',    'Bool' ],
    [ 'kron_factor',        'rm_unitary_kron_factor',        'u:Mat4',                 'Local' ],
    [ 'operator_schmidt_from_weyl', 'rm_unitary_operator_schmidt_from_weyl', 'c:R3',   'R4' ],
    [   'operator_entanglement_from_weyl', 'rm_unitary_operator_entanglement_from_weyl', 'c:R3',
        'T'
    ],
    [ 'operator_entanglement',             'rm_unitary_operator_entanglement', 'u:Mat4', 'T' ],
    [ 'unitarity_defect',                  'd:Size u:Slice',         'T' ],
    [ 'trace_overlap',                     'd:Size u:Slice v:Slice', 'Complex' ],
    [ 'frobenius_distance',                'd:Size u:Slice v:Slice', 'T' ],
    [ 'phase_invariant_distance',          'd:Size u:Slice v:Slice', 'T' ],
    [ 'diamond_distance_from_phases',      'phases:Phases',          'T' ],
    [ 'diamond_distance_one_qubit',        'u:Mat2 v:Mat2',          'T' ],
    [ 'canonical_overlap',                 'c:R3 e:R3',              'Complex' ],
    [ 'canonical_process_fidelity',        'c:R3 e:R3',              'T' ],
    [ 'canonical_average_gate_infidelity', 'c:R3 e:R3',              'T' ],
    [ 'process_fidelity',                  'd:Size u:Slice v:Slice', 'T' ],
    [ 'average_gate_fidelity',             'd:Size u:Slice v:Slice', 'T' ],
    [ 'average_gate_infidelity',           'd:Size u:Slice v:Slice', 'T' ],
    [ 'special_unitary',                   'u:Mat4',                 'Special' ],
    [ 'magic_basis',                       'u:Mat4',                 'Mat4' ],
    [ 'from_magic_basis',                  'y:Mat4',                 'Mat4' ],
    [ 'symmetric_unitary_eigen',           'm:Mat4',                 'Eigen' ],
    [ 'kak_decompose',                     'u:Mat4',                 'Kak' ],
    [ 'three_cnot_angles',                 'c:R3',                   'R3' ],
    [ 'three_cnot_circuit',                'angles:R3',              'Mat4' ],
    [ 'synthesize',                        'u:Mat4',                 'Mat4' ],
    [ 'weyl_coordinates',                  'u:Mat4',                 'R3' ],
    [ 'mirror_weyl_coordinates',           'u:Mat4',                 'R3' ],
    [ 'mirror_from_weyl',                  'c:R3',                   'R3' ],
    [ 'cnot_count_from_weyl',              'c:R3 tol:T',             'Count' ],
    [ 'cnot_count',                        'u:Mat4 tol:T',           'Count' ],
    [ 'is_perfect_entangler',              'c:R3',                   'Bool' ],
);

sub abi_type {
    my ( $type, $scalar, $bits ) = @_;
    return $scalar . '*'                            if $type eq 'T';
    return 'size_t'                                 if $type eq 'Size';
    return 'uint32*'                                if $type eq 'Count';
    return ( $scalar . '[]', 'size_t' )             if $type eq 'Slice' || $type eq 'Phases';
    return 'sint32*'                                if $type eq 'Bool';
    return $scalar . '[' . substr( $type, 1 ) . ']' if $type =~ m{\AR[34]\z}x;
    return 'record(Math::RiceMath::Unitary::FFI::' . $type . $bits . ')*';
}

sub result_fields {
    my ($type) = @_;
    return qw(theta phi lambda phase)  if $type eq 'Euler';
    return qw(theta raw c moves count) if $type eq 'Chamber';
    return qw(phase a b)               if $type eq 'Local';
    return qw(re im)                   if $type eq 'Complex';
    return qw(phases o)                if $type eq 'Eigen';
    return qw(phase a0 a1 c b0 b1)     if $type eq 'Kak';
    return 'm';
}

sub input_values {
    my ( $name, $args, @values ) = @_;
    my @converted;
    for my $i ( 0 .. $#{$args} ) {
        my $type = $args->[$i][1];
        if ( $type eq 'Slice' || $type eq 'Phases' ) {
            my $data = $values[$i];
            croak "$name: $args->[$i][0] requires an array"
                if ref($data) ne 'ARRAY' || ( $type eq 'Slice' && @{$data} % 2 );
            push @converted, $data, scalar( @{$data} ) / ( $type eq 'Slice' ? 2 : 1 );
        }
        else { push @converted, $values[$i]; }
    }
    return @converted;
}

sub record_values {
    my ( $name, $args, $bits, @values ) = @_;
    for my $i ( 0 .. $#{$args} ) {
        my $type = $args->[$i][1];
        if ( $type =~ m{\AMat[24]\z}x ) {
            my $class  = 'Math::RiceMath::Unitary::FFI::' . $type . $bits;
            my $data   = $values[$i];
            my $length = $type eq 'Mat2' ? 8 : 32;
            croak "$name: $args->[$i][0] requires $length scalars"
                if ref($data) ne 'HASH'
                || ref( $data->{m} ) ne 'ARRAY'
                || @{ $data->{m} } != $length;
            $values[$i] = $class->new( m => $data->{m} );
        }
        elsif ( $type =~ m{\AR([34])\z}x ) {
            croak "$name: $args->[$i][0] requires $1 scalars"
                if ref( $values[$i] ) ne 'ARRAY' || @{ $values[$i] } != $1;
        }
    }
    return @values;
}

sub bind_call {
    my ( $row,  $suffix, $scalar, $bits ) = @_;
    my ( $name, $cname,  $args,   $out )  = @{$row};
    my @args  = map { [ split /:/x, $_ ] } split m{\s+}x, $args;
    my @types = map { $_->[1] eq 'T' ? $scalar : abi_type( $_->[1], $scalar, $bits ) } @args;
    my $call;
    return sub {
        $call //= Math::RiceMath::Unitary::FFI::instance()->function(
            $cname . $suffix,
            [   @types,
                (   $out eq 'Special'
                    ? ( abi_type( 'Mat4', $scalar, $bits ), $scalar . '*' )
                    : abi_type( $out, $scalar, $bits )
                ),
                'record(Math::RiceMath::Unitary::FFI::Detail)*'
            ],
            'sint32'
        );
        my @values = @_;
        croak "$name expects " . scalar(@args) . " arguments" if @values != @args;
        @values = record_values( $name, \@args, $bits, @values );
        my $class     = 'Math::RiceMath::Unitary::FFI::' . $out . $bits;
        my $is_struct = $out                            !~ m{\A(?:R[34]|T|Bool|Count|Special)\z}x;
        my $value     = $is_struct ? $class->new : $out =~ m{\AR([34])\z}x ? [ (0) x $1 ] : [0];
        my $detail    = Math::RiceMath::Unitary::FFI::Detail->new;
        my $phase     = [0];
        $value = ( 'Math::RiceMath::Unitary::FFI::Mat4' . $bits )->new if $out eq 'Special';
        my @outputs = $out eq 'Special' ? ( $value, $phase ) : ($value);
        my $status  = $call->call( input_values( $name, \@args, @values ), @outputs, $detail );
        croak( Math::RiceMath::Unitary::Error->from_detail( $status, $detail ) ) if $status;
        return { x => { m => $value->m }, g => $phase->[0] }      if $out eq 'Special';
        return { map { $_ => $value->$_() } result_fields($out) } if $is_struct;
        return $value if $out =~ m{\AR[34]\z}x;
        return $value->[0];
    };
}
for my $row (@table) {
    splice @{$row}, 1, 0, 'rm_unitary_' . $row->[0] if @{$row} == 3;
    for my $precision ( [ '', 'double', 64 ], [ '_f32', 'float', 32 ] ) {
        my $name = $row->[0] . $precision->[0];

        # Symbolic references install only the names in the fixed binding table.
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- fixed public symbol table
        no strict 'refs';
        *{$name} = bind_call( $row, @{$precision} );
        push @EXPORT_OK, $name;
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::Unitary - Build, compare and take apart one-qubit and two-qubit quantum gates

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Unitary qw(rx zyz_angles);

    my $gate   = rx(0.5);
    my $angles = zyz_angles($gate);
    printf "%.6f %.6f %.6f %.6f\n", @{$angles}{qw(theta phi lambda phase)};
    printf "%.6f %.6f\n", @{ $gate->{m} }[ 0, 3 ];

This prints:

    0.500000 -1.570796 1.570796 0.000000
    0.968912 -0.247404

=head1 DESCRIPTION

This module builds, compares and takes apart quantum gates on one qubit and on two qubits.
A gate is a table of complex numbers.
The module calls the verified Rust core of C<ricemath-unitary>.
It does this through the C<ricemath-unitary-capi> C shared library and C<FFI::Platypus>.
Prebuilt binaries are at L<https://github.com/ricemath/ricemath-unitary/releases>.
You can also set the environment variable C<RICEMATH_UNITARY_LIB> to the path of the library.

Every function has a twin with the suffix C<_f32> that works in single precision.
Angles are in radians.
A matrix is a hash reference C<{ m =E<gt> [...] }>.
The array C<m> holds row-major real and imaginary parts: 8 numbers for a 2 by 2 matrix and 32 numbers for a 4 by 4 matrix.
An array of numbers is an array reference.
Complex results have the keys C<re> and C<im>.
Eigen results have C<phases> and C<o> (16 real numbers).
KAK results have C<phase>, C<a0>, C<a1>, C<c>, C<b0> and C<b1>.
Special results have C<x> (a matrix hash reference) and C<g> (a phase in radians).
Slice inputs are arrays of interleaved real and imaginary numbers.
The input C<phases> takes 1 to 16 real numbers.
Euler, chamber and local results are hash references with the C field names.
In a local result, C<a> and C<b> are arrays of interleaved numbers.
A chamber result has 30 integer slots in C<moves>, three for each move, and C<count> gives the used moves.
Scalar and boolean results are numbers.
Each call makes its own result record and its own error detail record.

=head1 INSTALLATION

First install the prebuilt C<ricemath-unitary-capi> shared library from L<https://github.com/ricemath/ricemath-unitary/releases>.
Or set C<RICEMATH_UNITARY_LIB> to the path of the library file.
Then install the module:

    cpanm Math::RiceMath::Unitary

The module needs Perl 5.20 or newer and C<FFI::Platypus> 2.00 or newer.

=head1 EXPORTS

The module exports nothing by default.
Every function is in C<@EXPORT_OK>.
Name the functions that you need:

    use Math::RiceMath::Unitary qw(rx zyz_angles);

=head1 FUNCTIONS

Each function has a single precision twin with the suffix C<_f32>.
The twin has the same call form and the same errors.
Each function throws an error object of the class C<Math::RiceMath::Unitary::Error> (see L</ERRORS>).
A matrix is a hash reference C<{ m =E<gt> [...] }> (see L</NUMBER TYPES AND ACCURACY>).
Inputs of type "slice" are arrays of interleaved real and imaginary numbers.
The input C<d> is the matrix dimension.
The input C<tol> is a tolerance, a finite number.

=head2 weyl_chamber / weyl_chamber_f32

Moves a set of 1 to 16 phases into the Weyl chamber and reports the moves.

Call: C<weyl_chamber(phases)>. The single precision call is C<weyl_chamber_f32>.

Inputs: C<phases> is an array reference of 4 numbers.

Returns: a hash reference with the keys C<theta>, C<raw>, C<c>, C<moves> and C<count>.

Example: C<my $result = weyl_chamber($phases);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 zxz_angles / zxz_angles_f32

Finds the ZXZ Euler angles of a one-qubit gate.

Call: C<zxz_angles(u)>. The single precision call is C<zxz_angles_f32>.

Inputs: C<u> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved).

Returns: a hash reference with the keys C<theta>, C<phi>, C<lambda> and C<phase>.

Example: C<my $result = zxz_angles($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 xyx_angles / xyx_angles_f32

Finds the XYX Euler angles of a one-qubit gate.

Call: C<xyx_angles(u)>. The single precision call is C<xyx_angles_f32>.

Inputs: C<u> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved).

Returns: a hash reference with the keys C<theta>, C<phi>, C<lambda> and C<phase>.

Example: C<my $result = xyx_angles($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 xzx_angles / xzx_angles_f32

Finds the XZX Euler angles of a one-qubit gate.

Call: C<xzx_angles(u)>. The single precision call is C<xzx_angles_f32>.

Inputs: C<u> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved).

Returns: a hash reference with the keys C<theta>, C<phi>, C<lambda> and C<phase>.

Example: C<my $result = xzx_angles($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 yzy_angles / yzy_angles_f32

Finds the YZY Euler angles of a one-qubit gate.

Call: C<yzy_angles(u)>. The single precision call is C<yzy_angles_f32>.

Inputs: C<u> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved).

Returns: a hash reference with the keys C<theta>, C<phi>, C<lambda> and C<phase>.

Example: C<my $result = yzy_angles($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 zyz_angles / zyz_angles_f32

Finds the ZYZ Euler angles of a one-qubit gate.

Call: C<zyz_angles(u)>. The single precision call is C<zyz_angles_f32>.

Inputs: C<u> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved).

Returns: a hash reference with the keys C<theta>, C<phi>, C<lambda> and C<phase>.

Example: C<my $result = zyz_angles($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 u3_angles / u3_angles_f32

Finds the U3 angles of a one-qubit gate.

Call: C<u3_angles(u)>. The single precision call is C<u3_angles_f32>.

Inputs: C<u> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved).

Returns: a hash reference with the keys C<theta>, C<phi>, C<lambda> and C<phase>.

Example: C<my $result = u3_angles($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 zsx_angles / zsx_angles_f32

Finds the angles of a one-qubit gate in the ZSX form.

Call: C<zsx_angles(u)>. The single precision call is C<zsx_angles_f32>.

Inputs: C<u> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved).

Returns: an array reference of 4 numbers.

Example: C<my $result = zsx_angles($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 psx_angles / psx_angles_f32

Finds the angles of a one-qubit gate in the PSX form.

Call: C<psx_angles(u)>. The single precision call is C<psx_angles_f32>.

Inputs: C<u> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved).

Returns: an array reference of 4 numbers.

Example: C<my $result = psx_angles($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 rx / rx_f32

Builds the gate that turns one qubit about the X axis.

Call: C<rx(theta)>. The single precision call is C<rx_f32>.

Inputs: C<theta> is a finite number.

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 8 numbers.

Example: C<my $result = rx($theta);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 ry / ry_f32

Builds the gate that turns one qubit about the Y axis.

Call: C<ry(theta)>. The single precision call is C<ry_f32>.

Inputs: C<theta> is a finite number.

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 8 numbers.

Example: C<my $result = ry($theta);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 rz / rz_f32

Builds the gate that turns one qubit about the Z axis.

Call: C<rz(theta)>. The single precision call is C<rz_f32>.

Inputs: C<theta> is a finite number.

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 8 numbers.

Example: C<my $result = rz($theta);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 u3 / u3_f32

Builds a one-qubit gate from the three U3 angles.

Call: C<u3(theta, phi, lambda)>. The single precision call is C<u3_f32>.

Inputs: C<theta> is a finite number; C<phi> is a finite number; C<lambda> is a finite number.

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 8 numbers.

Example: C<my $result = u3($theta, $phi, $lambda);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 canonical_gate / canonical_gate_f32

Builds the canonical two-qubit gate from three Weyl coordinates.

Call: C<canonical_gate(a, b, c)>. The single precision call is C<canonical_gate_f32>.

Inputs: C<a> is a finite number; C<b> is a finite number; C<c> is a finite number.

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = canonical_gate($a, $b, $c);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 kron / kron_f32

Builds the two-qubit gate that is the Kronecker product of two one-qubit gates.

Call: C<kron(a, b)>. The single precision call is C<kron_f32>.

Inputs: C<a> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved); C<b> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved).

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = kron($a, $b);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 rxx / rxx_f32

Builds the two-qubit XX turn gate.

Call: C<rxx(theta)>. The single precision call is C<rxx_f32>.

Inputs: C<theta> is a finite number.

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = rxx($theta);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 ryy / ryy_f32

Builds the two-qubit YY turn gate.

Call: C<ryy(theta)>. The single precision call is C<ryy_f32>.

Inputs: C<theta> is a finite number.

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = ryy($theta);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 rzz / rzz_f32

Builds the two-qubit ZZ turn gate.

Call: C<rzz(theta)>. The single precision call is C<rzz_f32>.

Inputs: C<theta> is a finite number.

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = rzz($theta);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 cphase / cphase_f32

Builds the two-qubit controlled-phase gate.

Call: C<cphase(phi)>. The single precision call is C<cphase_f32>.

Inputs: C<phi> is a finite number.

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = cphase($phi);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 fsim / fsim_f32

Builds the two-qubit fSim gate.

Call: C<fsim(theta, phi)>. The single precision call is C<fsim_f32>.

Inputs: C<theta> is a finite number; C<phi> is a finite number.

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = fsim($theta, $phi);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 controlled / controlled_f32

Builds the two-qubit controlled version of a one-qubit gate.

Call: C<controlled(u)>. The single precision call is C<controlled_f32>.

Inputs: C<u> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved).

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = controlled($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 makhlin_invariants / makhlin_invariants_f32

Computes the three Makhlin invariants of a two-qubit gate.

Call: C<makhlin_invariants(u)>. The single precision call is C<makhlin_invariants_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: an array reference of 3 numbers.

Example: C<my $result = makhlin_invariants($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 makhlin_from_weyl / makhlin_from_weyl_f32

Computes the three Makhlin invariants from Weyl coordinates.

Call: C<makhlin_from_weyl(c)>. The single precision call is C<makhlin_from_weyl_f32>.

Inputs: C<c> is an array reference of 3 numbers.

Returns: an array reference of 3 numbers.

Example: C<my $result = makhlin_from_weyl($c);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 entangling_power_from_weyl / entangling_power_from_weyl_f32

Computes the entangling power from Weyl coordinates.

Call: C<entangling_power_from_weyl(c)>. The single precision call is C<entangling_power_from_weyl_f32>.

Inputs: C<c> is an array reference of 3 numbers.

Returns: a number.

Example: C<my $result = entangling_power_from_weyl($c);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 entangling_power / entangling_power_f32

Computes the entangling power of a two-qubit gate.

Call: C<entangling_power(u)>. The single precision call is C<entangling_power_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: a number.

Example: C<my $result = entangling_power($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 locally_equivalent / locally_equivalent_f32

Tells if two two-qubit gates are equal up to one-qubit gates, within a tolerance.

Call: C<locally_equivalent(u, v, tol)>. The single precision call is C<locally_equivalent_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved); C<v> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved); C<tol> is a finite number.

Returns: a number (the boolean result).

Example: C<my $result = locally_equivalent($u, $v, $tol);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 kron_factor / kron_factor_f32

Splits a two-qubit gate into two one-qubit gates and a phase, when the gate does not entangle.

Call: C<kron_factor(u)>. The single precision call is C<kron_factor_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: a hash reference with the keys C<phase>, C<a> and C<b>.

Example: C<my $result = kron_factor($u);>

Throws C<Math::RiceMath::Unitary::Error::NoValue> when the gate entangles. A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 operator_schmidt_from_weyl / operator_schmidt_from_weyl_f32

Computes the four operator Schmidt values from Weyl coordinates.

Call: C<operator_schmidt_from_weyl(c)>. The single precision call is C<operator_schmidt_from_weyl_f32>.

Inputs: C<c> is an array reference of 3 numbers.

Returns: an array reference of 4 numbers.

Example: C<my $result = operator_schmidt_from_weyl($c);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 operator_entanglement_from_weyl / operator_entanglement_from_weyl_f32

Computes the operator entanglement from Weyl coordinates.

Call: C<operator_entanglement_from_weyl(c)>. The single precision call is C<operator_entanglement_from_weyl_f32>.

Inputs: C<c> is an array reference of 3 numbers.

Returns: a number.

Example: C<my $result = operator_entanglement_from_weyl($c);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 operator_entanglement / operator_entanglement_f32

Computes the operator entanglement of a two-qubit gate.

Call: C<operator_entanglement(u)>. The single precision call is C<operator_entanglement_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: a number.

Example: C<my $result = operator_entanglement($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 unitarity_defect / unitarity_defect_f32

Measures how far a matrix is from unitary. 0 means exactly unitary.

Call: C<unitarity_defect(d, u)>. The single precision call is C<unitarity_defect_f32>.

Inputs: C<d> is the matrix dimension, a count; C<u> is an array reference of interleaved real and imaginary numbers (an even count).

Returns: a number.

Example: C<my $result = unitarity_defect($d, $u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 trace_overlap / trace_overlap_f32

Computes the complex trace overlap of two matrices.

Call: C<trace_overlap(d, u, v)>. The single precision call is C<trace_overlap_f32>.

Inputs: C<d> is the matrix dimension, a count; C<u> is an array reference of interleaved real and imaginary numbers (an even count); C<v> is an array reference of interleaved real and imaginary numbers (an even count).

Returns: a hash reference with the keys C<re> and C<im>.

Example: C<my $result = trace_overlap($d, $u, $v);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 frobenius_distance / frobenius_distance_f32

Computes the Frobenius distance of two matrices.

Call: C<frobenius_distance(d, u, v)>. The single precision call is C<frobenius_distance_f32>.

Inputs: C<d> is the matrix dimension, a count; C<u> is an array reference of interleaved real and imaginary numbers (an even count); C<v> is an array reference of interleaved real and imaginary numbers (an even count).

Returns: a number.

Example: C<my $result = frobenius_distance($d, $u, $v);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 phase_invariant_distance / phase_invariant_distance_f32

Computes the distance of two matrices when a global phase is ignored.

Call: C<phase_invariant_distance(d, u, v)>. The single precision call is C<phase_invariant_distance_f32>.

Inputs: C<d> is the matrix dimension, a count; C<u> is an array reference of interleaved real and imaginary numbers (an even count); C<v> is an array reference of interleaved real and imaginary numbers (an even count).

Returns: a number.

Example: C<my $result = phase_invariant_distance($d, $u, $v);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 diamond_distance_from_phases / diamond_distance_from_phases_f32

Computes the diamond distance from a set of phases.

Call: C<diamond_distance_from_phases(phases)>. The single precision call is C<diamond_distance_from_phases_f32>.

Inputs: C<phases> is an array reference of 1 to 16 real numbers.

Returns: a number.

Example: C<my $result = diamond_distance_from_phases($phases);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 diamond_distance_one_qubit / diamond_distance_one_qubit_f32

Computes the diamond distance of two one-qubit gates.

Call: C<diamond_distance_one_qubit(u, v)>. The single precision call is C<diamond_distance_one_qubit_f32>.

Inputs: C<u> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved); C<v> is a matrix hash reference with 8 numbers (2 by 2, real and imaginary parts interleaved).

Returns: a number.

Example: C<my $result = diamond_distance_one_qubit($u, $v);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 canonical_overlap / canonical_overlap_f32

Computes the complex overlap of two canonical gates from their Weyl coordinates.

Call: C<canonical_overlap(c, e)>. The single precision call is C<canonical_overlap_f32>.

Inputs: C<c> is an array reference of 3 numbers; C<e> is an array reference of 3 numbers.

Returns: a hash reference with the keys C<re> and C<im>.

Example: C<my $result = canonical_overlap($c, $e);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 canonical_process_fidelity / canonical_process_fidelity_f32

Computes the process fidelity of two canonical gates from their Weyl coordinates.

Call: C<canonical_process_fidelity(c, e)>. The single precision call is C<canonical_process_fidelity_f32>.

Inputs: C<c> is an array reference of 3 numbers; C<e> is an array reference of 3 numbers.

Returns: a number.

Example: C<my $result = canonical_process_fidelity($c, $e);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 canonical_average_gate_infidelity / canonical_average_gate_infidelity_f32

Computes the average gate infidelity of two canonical gates from their Weyl coordinates.

Call: C<canonical_average_gate_infidelity(c, e)>. The single precision call is C<canonical_average_gate_infidelity_f32>.

Inputs: C<c> is an array reference of 3 numbers; C<e> is an array reference of 3 numbers.

Returns: a number.

Example: C<my $result = canonical_average_gate_infidelity($c, $e);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 process_fidelity / process_fidelity_f32

Computes the process fidelity of two matrices.

Call: C<process_fidelity(d, u, v)>. The single precision call is C<process_fidelity_f32>.

Inputs: C<d> is the matrix dimension, a count; C<u> is an array reference of interleaved real and imaginary numbers (an even count); C<v> is an array reference of interleaved real and imaginary numbers (an even count).

Returns: a number.

Example: C<my $result = process_fidelity($d, $u, $v);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 average_gate_fidelity / average_gate_fidelity_f32

Computes the average gate fidelity of two matrices.

Call: C<average_gate_fidelity(d, u, v)>. The single precision call is C<average_gate_fidelity_f32>.

Inputs: C<d> is the matrix dimension, a count; C<u> is an array reference of interleaved real and imaginary numbers (an even count); C<v> is an array reference of interleaved real and imaginary numbers (an even count).

Returns: a number.

Example: C<my $result = average_gate_fidelity($d, $u, $v);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 average_gate_infidelity / average_gate_infidelity_f32

Computes the average gate infidelity of two matrices.

Call: C<average_gate_infidelity(d, u, v)>. The single precision call is C<average_gate_infidelity_f32>.

Inputs: C<d> is the matrix dimension, a count; C<u> is an array reference of interleaved real and imaginary numbers (an even count); C<v> is an array reference of interleaved real and imaginary numbers (an even count).

Returns: a number.

Example: C<my $result = average_gate_infidelity($d, $u, $v);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 special_unitary / special_unitary_f32

Splits a two-qubit gate into a special unitary matrix and a phase.

Call: C<special_unitary(u)>. The single precision call is C<special_unitary_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: a hash reference with the keys C<x> (a matrix hash reference) and C<g> (a phase in radians).

Example: C<my $result = special_unitary($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 magic_basis / magic_basis_f32

Moves a two-qubit gate into the magic basis.

Call: C<magic_basis(u)>. The single precision call is C<magic_basis_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = magic_basis($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 from_magic_basis / from_magic_basis_f32

Moves a two-qubit gate back from the magic basis.

Call: C<from_magic_basis(y)>. The single precision call is C<from_magic_basis_f32>.

Inputs: C<y> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = from_magic_basis($y);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 symmetric_unitary_eigen / symmetric_unitary_eigen_f32

Finds the eigen phases and the real orthogonal matrix of a symmetric unitary matrix.

Call: C<symmetric_unitary_eigen(m)>. The single precision call is C<symmetric_unitary_eigen_f32>.

Inputs: C<m> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: a hash reference with the keys C<phases> and C<o>.

Example: C<my $result = symmetric_unitary_eigen($m);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 kak_decompose / kak_decompose_f32

Computes the KAK decomposition of a two-qubit gate.

Call: C<kak_decompose(u)>. The single precision call is C<kak_decompose_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: a hash reference with the keys C<phase>, C<a0>, C<a1>, C<c>, C<b0> and C<b1>.

Example: C<my $result = kak_decompose($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 three_cnot_angles / three_cnot_angles_f32

Computes the three angles of a three-CNOT circuit from Weyl coordinates.

Call: C<three_cnot_angles(c)>. The single precision call is C<three_cnot_angles_f32>.

Inputs: C<c> is an array reference of 3 numbers.

Returns: an array reference of 3 numbers.

Example: C<my $result = three_cnot_angles($c);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 three_cnot_circuit / three_cnot_circuit_f32

Builds the gate of a three-CNOT circuit from three angles.

Call: C<three_cnot_circuit(angles)>. The single precision call is C<three_cnot_circuit_f32>.

Inputs: C<angles> is an array reference of 3 numbers.

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = three_cnot_circuit($angles);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 synthesize / synthesize_f32

Builds a two-qubit gate again from its KAK decomposition.

Call: C<synthesize(u)>. The single precision call is C<synthesize_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: a matrix hash reference C<{ m =E<gt> [...] }> with 32 numbers.

Example: C<my $result = synthesize($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 weyl_coordinates / weyl_coordinates_f32

Computes the three Weyl coordinates of a two-qubit gate.

Call: C<weyl_coordinates(u)>. The single precision call is C<weyl_coordinates_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: an array reference of 3 numbers.

Example: C<my $result = weyl_coordinates($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 mirror_weyl_coordinates / mirror_weyl_coordinates_f32

Computes the mirror Weyl coordinates of a two-qubit gate.

Call: C<mirror_weyl_coordinates(u)>. The single precision call is C<mirror_weyl_coordinates_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved).

Returns: an array reference of 3 numbers.

Example: C<my $result = mirror_weyl_coordinates($u);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 mirror_from_weyl / mirror_from_weyl_f32

Computes the mirror coordinates from Weyl coordinates.

Call: C<mirror_from_weyl(c)>. The single precision call is C<mirror_from_weyl_f32>.

Inputs: C<c> is an array reference of 3 numbers.

Returns: an array reference of 3 numbers.

Example: C<my $result = mirror_from_weyl($c);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 cnot_count_from_weyl / cnot_count_from_weyl_f32

Counts the CNOT gates that a gate needs, from Weyl coordinates and a tolerance.

Call: C<cnot_count_from_weyl(c, tol)>. The single precision call is C<cnot_count_from_weyl_f32>.

Inputs: C<c> is an array reference of 3 numbers; C<tol> is a finite number.

Returns: a number (a count).

Example: C<my $result = cnot_count_from_weyl($c, $tol);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 cnot_count / cnot_count_f32

Counts the CNOT gates that a two-qubit gate needs, within a tolerance.

Call: C<cnot_count(u, tol)>. The single precision call is C<cnot_count_f32>.

Inputs: C<u> is a matrix hash reference with 32 numbers (4 by 4, real and imaginary parts interleaved); C<tol> is a finite number.

Returns: a number (a count).

Example: C<my $result = cnot_count($u, $tol);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head2 is_perfect_entangler / is_perfect_entangler_f32

Tells if the gate with these Weyl coordinates is a perfect entangler.

Call: C<is_perfect_entangler(c)>. The single precision call is C<is_perfect_entangler_f32>.

Inputs: C<c> is an array reference of 3 numbers.

Returns: a number (the boolean result).

Example: C<my $result = is_perfect_entangler($c);>

Throws C<Math::RiceMath::Unitary::Error::InvalidInput> when an input is not valid (for example NaN or not unitary). A wrong Perl shape or a wrong count of arguments throws before the library runs.

=head1 ERRORS

A function throws an object of the class C<Math::RiceMath::Unitary::Error>.
The object turns into its message when you print it.
The class of the object tells the kind of the error:

=over 4

=item C<Math::RiceMath::Unitary::Error::InvalidInput>

An input is not valid (for example NaN, or a matrix that is not unitary).

=item C<Math::RiceMath::Unitary::Error::NoValue>

The input is valid, but the function has no answer for it (for example C<kron_factor> of a gate that entangles).

=item C<Math::RiceMath::Unitary::Error::NullPointer>

A fault inside the library.

=item C<Math::RiceMath::Unitary::Error::Panic>

A fault inside the library.

=item C<Math::RiceMath::Unitary::Error::UnknownError>

A fault inside the library.
Report it on the issues page.

=item C<Math::RiceMath::Unitary::Error::LibraryNotFound>

Perl could not find the C library.
Build it, or set C<RICEMATH_UNITARY_LIB>.

=back

Each object has these methods:
C<status>, C<kind> (a number), C<kind_name> (a word such as C<invalid_input>),
C<field> (the name of the input that is wrong), C<reason> (the cause), and
C<position> (a number from 0, or C<undef>).
The methods C<expected>, C<found>, C<index>, C<expected_value> and C<found_value>
give a number when the library sets it, and C<undef> when it does not.
A wrong Perl shape (for example a matrix with the wrong count of numbers) throws before the library runs.
A call with the wrong count of arguments does the same.
Catch an error with C<eval>, and test the class with C<isa>:

    use Math::RiceMath::Unitary qw(zyz_angles);
    my $result = eval { zyz_angles( { m => [ (0) x 8 ] } ) };
    if ( !defined $result && ref $@ && $@->isa('Math::RiceMath::Unitary::Error') ) {
        print 'caught ', ref $@, ': ', $@->kind_name, q{ }, $@->field, "\n";
    }

This prints:

    caught Math::RiceMath::Unitary::Error::InvalidInput: invalid_input u

=head1 NUMBER TYPES AND ACCURACY

Perl numbers are double precision floats.
A function without suffix works in double precision.
A function with the suffix C<_f32> works in single precision (32 bits).
It gives results with fewer correct digits.
A matrix is a hash reference C<{ m =E<gt> [...] }>: 8 numbers for a 2 by 2 matrix and 32 numbers for a 4 by 4 matrix.
Each complex number takes two places (real part, then imaginary part).
A complex result is a hash reference with C<re> and C<im>.
A list of numbers is an array reference.
Angles are in radians.

The tests compare each function with values from mpmath at 60 digits, in single and in double precision.
The largest allowed error for each function is 32 C<eps * scale>.
Here C<eps> is the smallest step of the number type.
Two functions have a larger limit:
C<special_unitary> in double precision (64), and C<average_gate_infidelity> (512 in single precision and 268435456 in double precision).
The Perl module gives the same bits as the C library for every test row.

=head1 SEE ALSO

L<Math::RiceMath::Unitary::Error>,
L<Math::RiceMath::Unitary::FFI>,
L<Math::RiceMath>,
L<https://github.com/ricemath/ricemath-unitary/blob/HEAD/docs/perl.md>,
L<https://ricemath.com/>.

=head1 SUPPORT

Report bugs and ask questions at L<https://github.com/ricemath/ricemath-unitary/issues>.
The documentation is at L<https://metacpan.org/pod/Math::RiceMath::Unitary>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) Kevin J. Rice.
This library is free software.
You can use it under the terms of MIT OR Apache-2.0.
See L<https://justanyone.com>.

=cut
