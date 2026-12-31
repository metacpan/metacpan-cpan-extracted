package Math::RiceMath::Qinfo;

use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';
use Math::RiceMath::Qinfo::Error;
use Math::RiceMath::Qinfo::FFI;

our $VERSION   = 'v0.2.0';
our @EXPORT_OK = ();

# One line for each function: name, one letter for each argument, the result letter, the arguments.
# Arguments: n size, r real, e code, c complex array in, o complex array out, x real array in,
# y real array out, z size array, f code array, v three reals in.
# Results: u none, s real, t three reals, k count. The C name is rm_qinfo_ and the name, and
# rm_qinfo_ and the name and _f32 for the single precision twin.
my @TABLE = (
    'bloch_vector c t rho',
    'density_from_bloch vo u r out',
    'pauli_expectation fc s paulis rho',
    'gell_mann_vector ncy u d rho out',
    'density_from_gell_mann nxo u d r out',
    'pauli_channel_kraus rrro k px py pz out',
    'generalized_amplitude_damping_kraus rro k gamma p out',
    'qubit_channel_kraus ero k channel p out',
    'apply_kraus nccoo u d kraus rho out work',
    'depolarize nrco u d p rho out',
    'process_fidelity ncc s d kraus target',
    'average_gate_fidelity ncc s d kraus target',
    'kron ncnco u da a db b out',
    'partial_trace nneco u da db keep rho out',
    'partial_trace_multi zfco k dims keep rho out',
    'permute_subsystems zzco u dims perm rho out',
    'hermitian_eigenvalues ncyo u d a values work',
    'hermitian_eigen ncyoo u d a values vectors work',
    'psd_sqrt ncoo u d a out work',
    'concurrence_pure c s psi',
    'i_concurrence nnc s da db psi',
    'concurrence co s rho work',
    'entanglement_of_formation co s rho work',
    'shannon_entropy x s p',
    'von_neumann_entropy nco s d rho work',
    'renyi_entropy nrco s d alpha rho work',
    'relative_entropy ncco s d rho sigma work',
    'conditional_entropy nnco s da db rho work',
    'mutual_information nnco s da db rho work',
    'fidelity ncco s d rho sigma work',
    'trace_distance ncco s d rho sigma work',
    'bures_distance ncco s d rho sigma work',
    'hilbert_schmidt_distance ncc s d rho sigma',
    'jensen_shannon_divergence ncco s d rho sigma work',
    'haar_state nxo u d normals out',
    'haar_unitary nxo u d normals out',
    'partial_transpose nneco u da db which rho out',
    'negativity nnco s da db rho work',
    'log_negativity nnco s da db rho work',
    'realign nnco u da db rho out',
    'ccnr_norm nnco s da db rho work',
    'superoperator_from_choi nco u d choi out',
    'choi_from_superoperator nco u d superop out',
    'trace_preserving_defect nc s d choi',
    'unital_defect nc s d choi',
    'choi_from_kraus nco u d kraus out',
    'superoperator_from_kraus nco u d kraus out',
    'ptm_from_kraus ncyo u n_qubits kraus out work',
    'kraus_from_choi ncoo k d choi out work',
    'stinespring_from_kraus nco k d kraus out',
    'kraus_from_stinespring nnco u d n v out',
    'complementary_channel nccoo k d kraus rho out work',
    'density_from_ket nco u d ket out',
    'purity nc s d rho',
);

# Platypus types of an argument letter; REAL is double or float.
my %TYPES = (
    n => ['size_t'],
    r => ['REAL'],
    e => ['sint32'],
    c => [ 'opaque', 'size_t' ],
    o => [ 'opaque', 'size_t' ],
    x => [ 'opaque', 'size_t' ],
    y => [ 'opaque', 'size_t' ],
    z => [ 'opaque', 'size_t' ],
    f => [ 'opaque', 'size_t' ],
    v => ['opaque'],
    s => ['opaque'],
    t => ['opaque'],
    k => ['opaque'],
    u => [],
);

# Array letters: pack letter (R is the real type), entries for each length, 1 for an output.
my %ARRAY = (
    c => [ 'R', 2, 0 ],
    o => [ 'R', 2, 1 ],
    x => [ 'R', 1, 0 ],
    y => [ 'R', 1, 1 ],
    z => [ 'J', 1, 0 ],
    f => [ 'l', 1, 0 ],
    v => [ 'R', 0, 0 ],
);

my %SIZE;
for my $letter (qw(d f J l)) {
    my $zero = pack $letter, 0;
    $SIZE{$letter} = length $zero;
}

sub _types {
    my ( $letters, $real ) = @_;
    my @types;
    for my $letter ( split m{}msx, $letters ) {
        push @types, map { $_ eq 'REAL' ? $real : $_ } @{ $TYPES{$letter} };
    }
    return \@types;
}

# Packs an input array, or makes a zero buffer for an output array; fills the call arguments.
sub _array {
    my ( $ctx,  $letter,  $value )  = @_;
    my ( $pack, $divisor, $is_out ) = @{ $ARRAY{$letter} };
    $pack = $ctx->{pack} if $pack eq 'R';
    my $count = scalar @{$value};
    my $buf   = $is_out ? "\0" x ( $count * $SIZE{$pack} ) : pack $pack . q{*}, @{$value};
    my ($ptr) = FFI::Platypus::Buffer::scalar_to_buffer($buf);
    push @{ $ctx->{keep} }, \$buf;
    push @{ $ctx->{args} }, $ptr;
    push @{ $ctx->{args} }, $count / $divisor if $divisor;

    if ($is_out) {
        push @{ $ctx->{post} }, sub { @{$value} = unpack $pack . q{*}, $buf; return 1 };
    }
    return;
}

# The result buffer of a call; gives the code that reads it after the call.
sub _result {
    my ( $ctx, $letter ) = @_;
    return sub { return 1 }
        if $letter eq 'u';
    my $pack  = $letter eq 'k' ? 'J' : $ctx->{pack};
    my $count = $letter eq 't' ? 3   : 1;
    my $buf   = "\0" x ( $count * $SIZE{$pack} );
    my ($ptr) = FFI::Platypus::Buffer::scalar_to_buffer($buf);
    push @{ $ctx->{keep} }, \$buf;
    push @{ $ctx->{args} }, $ptr;
    return sub { return [ unpack $pack . q{*}, $buf ] }

        if $letter eq 't';
    return sub { return unpack $pack, $buf };
}

sub _call {
    my ( $spec, @values ) = @_;
    my @letters = @{ $spec->{letters} };
    croak "usage: $spec->{usage}" if @values != @letters;
    my $function = $spec->{function}
        //= Math::RiceMath::Qinfo::FFI->function( $spec->{cname}, $spec->{types} );
    my $ctx = { args => [], keep => [], post => [], pack => $spec->{pack} };
    for my $i ( 0 .. $#letters ) {
        if ( $ARRAY{ $letters[$i] } ) { _array( $ctx, $letters[$i], $values[$i] ); next; }
        push @{ $ctx->{args} }, $values[$i];
    }
    my $result = _result( $ctx, $spec->{result} );
    my $detail = Math::RiceMath::Qinfo::FFI->new_detail;
    my $status = $function->call( @{ $ctx->{args} }, $detail );
    Math::RiceMath::Qinfo::Error->from_detail( $status, $detail ) if $status != 0;
    $_->() for @{ $ctx->{post} };
    return $result->();
}

for my $row (@TABLE) {
    my ( $name, $letters, $result, $names ) = split /\s+/msx, $row, 4;
    for my $single ( 0, 1 ) {
        my $public = $single ? "${name}_f32" : $name;
        my @shown  = split /\s+/msx, $names // q{};
        my $usage  = join q{, }, @shown;
        my %spec   = (
            cname   => "rm_qinfo_$public",
            letters => [ split m{}msx, $letters ],
            result  => $result,
            pack    => $single ? 'f' : 'd',
            usage   => "$public($usage)",
            types   => _types( $letters . $result, $single ? 'float' : 'double' ),
        );
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- the subs are made from one table
        no strict 'refs';
        *{ __PACKAGE__ . "::$public" } = sub { return _call( \%spec, @_ ) };
        push @EXPORT_OK, $public;
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::Qinfo - quantum states, entropies, entanglement and channels

=head1 VERSION

Version v0.1.1.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Qinfo qw(purity shannon_entropy);
    print "pure: ", purity( 2, [ 1, 0, (0) x 6 ] ), "\n";
    print "entropy: ", shannon_entropy( [ 0.5, 0.5 ] ), "\n";

=head1 DESCRIPTION

This library calculates quantum states, entropies, distances and entanglement. It also applies noise channels and converts channel representations. It calls the verified Rust core through the C<ricemath-qinfo-capi> C shared library. L<FFI::Platypus> connects Perl to that library. Loading occurs on the first call. The 54 functions each have a single precision twin with the suffix C<_f32>. Entropies and entanglement of formation are in bits. Complex arrays contain interleaved real and imaginary parts: C<[re, im, re, im, ...]>. Matrices use row-major order. A dimension C<d> matrix needs C<2*d*d> Perl numbers. A ket needs C<2*d> numbers. Real arrays have one number per entry. Size and code arrays contain integers. Dimensions are at most 64 unless stated otherwise. Size each output and work array before the call. For example, use C<[(0) x (2*$d*$d)]>. Do not share mutable buffers with other arguments. Work contents are scratch. Outputs are copied back only after success. Output packing starts at zero. Oversized output tails do not preserve previous Perl values. A scalar result is a Perl number. Counts are integers. Three-real results are array references. Other successful calls return integer C<1> and fill the supplied buffers.

=head1 INSTALLATION

Use Perl 5.20 or newer and L<FFI::Platypus> 2.00 or newer. Install the prebuilt C<ricemath-qinfo-capi> shared library from L<https://github.com/ricemath/ricemath-qinfo/releases>. Set C<RICEMATH_QINFO_LIB> to its full file path, or use a system search path. The shared library is built separately. The Perl tarball does not include it. Then install the Perl module:

    cpanm Math::RiceMath::Qinfo

Use C<libricemath_qinfo_capi.so> on Linux, C<libricemath_qinfo_capi.dylib> on macOS, or C<ricemath_qinfo_capi.dll> on Windows. The loader checks C<RICEMATH_QINFO_LIB>, C<Alien::RiceMath>, the distribution share folder, system locations, then the repository C<target/release> folder. A set override that names a missing file fails immediately. Tests need L<Test2::V0>. C<cpanm> installs the C library through the prerequisite L<Alien::RiceMath>; the loader takes only a file named for this module from it. Builds and tests do not download the native library.

=head1 EXPORTS

Nothing is exported by default. Select names from C<@EXPORT_OK> with C<use Math::RiceMath::Qinfo qw(purity purity_f32);>. Or use C<use Math::RiceMath::Qinfo ();> and fully qualified function names. Each name below, including every C<_f32> twin, is in C<@EXPORT_OK>. Import the names used in each example with C<use Math::RiceMath::Qinfo qw(...);>. The single precision twins have the same arguments, domains, errors and return types. They pack inputs as f32 and widen results to Perl numbers. Every function can raise the loading and call errors in L</ERRORS>. Input lengths in complex entries require twice as many Perl numbers. The buffer capacities below are in Perl numbers.

=head1 FUNCTIONS

=head2 bloch_vector($rho), bloch_vector_f32($rho)

Tells you where the state of one qubit sits in the Bloch ball. Call: C<< bloch_vector($rho) >>. Inputs: C<< $rho >>: the density matrix of one qubit, 4 complex numbers, row-major, without units. All numbers must be finite. The table must be Hermitian. Result: Returns an array reference C<< [x, y, z] >> of Perl numbers. Three real numbers (x, y, z), without units. For a normal state each one is between -1 and 1. Errors: C<InvalidInput>: C<< rho >> does not have 4 entries, an entry is not a finite number, or the table is not Hermitian. Example: C<< my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $result = bloch_vector($rho); >>.

=head2 density_from_bloch($r, $out), density_from_bloch_f32($r, $out)

Builds the density matrix of one qubit from its three Bloch numbers. Call: C<< density_from_bloch($r, $out) >>. Inputs: C<< $r >> (array reference (3 real numbers)): three finite real numbers (x, y, z), without units. A normal state has a length of at most 1, but the function does not check this. C<< $out >>: At least C<< 8 >> Perl numbers. Result: Returns C<1>. The 4 entries of the 2 by 2 density matrix, written into C<< out >>, row-major. Errors: C<InvalidInput>: A number of C<< r >> is not finite, or C<< out >> has fewer than 4 entries. Example: C<< my $r = [0, 0, 1]; my $out = [(0) x 8]; density_from_bloch($r, $out); >>.

=head2 pauli_expectation($paulis, $rho), pauli_expectation_f32($paulis, $rho)

Tells you the average result of a Pauli measurement on a state. Call: C<< pauli_expectation($paulis, $rho) >>. Inputs: C<< $paulis >> (array reference (integer code)): 1 to 6 codes: 0 I, 1 X, 2 Y, 3 Z. First qubit is most significant. C<< $rho >>: the density matrix, with 2 to the power of the list length on each side, row-major, finite and Hermitian, without units. Result: Returns a Perl number:, without units. For a normal state it is between -1 and 1. Errors: C<InvalidInput>: A Pauli code is outside 0 to 3. The list of Pauli letters is empty or longer than 6, or C<< rho >> has the wrong size, has an entry that is not finite, or is not Hermitian. Example: C<< my $paulis = [3]; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $result = pauli_expectation($paulis, $rho); >>.

=head2 gell_mann_vector($d, $rho, $out), gell_mann_vector_f32($d, $rho, $out)

Tells you the coordinates of a state that has more than two levels. It does for a bigger system what the Bloch vector does for a qubit. Call: C<< gell_mann_vector($d, $rho, $out) >>. Inputs: C<< $d >>: the dimension, from 2 to 64. C<< $rho >>: the density matrix, C<< d >> times C<< d >> complex numbers, row-major, finite and Hermitian, without units. C<< $out >> (array reference (real, mutable)): At least C<< d*d-1 >> Perl numbers. Result: Returns C<1>. C<< d*d-1 >> real numbers, written into C<< out >>. For C<< d >> = 2 they are the three Bloch numbers. Errors: C<InvalidInput>: C<< d >> is outside 2 to 64, C<< rho >> has the wrong size, has an entry that is not finite, or is not Hermitian, or C<< out >> is too short. Example: C<< my $d = 2; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $out = [(0) x 3]; gell_mann_vector($d, $rho, $out); >>.

=head2 density_from_gell_mann($d, $r, $out), density_from_gell_mann_f32($d, $r, $out)

Builds a density matrix back from the coordinates of C<< gell_mann_vector >>. Call: C<< density_from_gell_mann($d, $r, $out) >>. Inputs: C<< $d >>: the dimension, from 2 to 64. C<< $r >>: C<< d*d-1 >> finite real numbers, without units. C<< $out >>: At least C<< 2*d*d >> Perl numbers. Result: Returns C<1>. The density matrix with trace 1, written into C<< out >>, row-major. Errors: C<InvalidInput>: C<< d >> is outside 2 to 64, C<< r >> has the wrong length or an entry that is not finite, or C<< out >> is too short. Example: C<< my $d = 2; my $r = [0, 0, 1]; my $out = [(0) x 8]; density_from_gell_mann($d, $r, $out); >>.

=head2 pauli_channel_kraus($px, $py, $pz, $out), pauli_channel_kraus_f32($px, $py, $pz, $out)

Gives you the Kraus operators of noise that flips a qubit by X, Y or Z with chances that you choose. Call: C<< pauli_channel_kraus($px, $py, $pz, $out) >>. Inputs: C<< $px >>: the chances of X, Y and Z errors, without units, each from 0 to 1. Their sum must not be more than 1. C<< $py >>: the chances of X, Y and Z errors, without units, each from 0 to 1. Their sum must not be more than 1. C<< $pz >>: the chances of X, Y and Z errors, without units, each from 0 to 1. Their sum must not be more than 1. C<< $out >>: At least C<< 32 >> Perl numbers. Result: Returns an integer count or dimension. The number of operators (4). They are written into C<< out >>, each as 4 numbers. Errors: C<InvalidInput>: A chance is not finite or is outside 0 to 1, the sum is more than 1, or C<< out >> has fewer than 16 entries. Example: C<< my $px = 0.1; my $py = 0.2; my $pz = 0.3; my $out = [(0) x 32]; my $result = pauli_channel_kraus($px, $py, $pz, $out); >>.

=head2 generalized_amplitude_damping_kraus($gamma, $p, $out), generalized_amplitude_damping_kraus_f32($gamma, $p, $out)

Gives you the Kraus operators of a qubit that loses energy to a warm surrounding. Call: C<< generalized_amplitude_damping_kraus($gamma, $p, $out) >>. Inputs: C<< $gamma >>: the damping, without units, from 0 to 1. C<< $p >>: the share of the first level in the final state, without units, from 0 to 1. C<< $out >>: At least C<< 32 >> Perl numbers. Result: Returns an integer count or dimension. The number of operators (4). They are written into C<< out >>, each as 4 numbers. Errors: C<InvalidInput>: C<< gamma >> or C<< p >> is not finite or is outside 0 to 1, or C<< out >> has fewer than 16 entries. Example: C<< my $gamma = 0.4; my $p = 0.25; my $out = [(0) x 32]; my $result = generalized_amplitude_damping_kraus($gamma, $p, $out); >>.

=head2 qubit_channel_kraus($channel, $p, $out), qubit_channel_kraus_f32($channel, $p, $out)

Gives you the Kraus operators of a common kind of noise on one qubit. Call: C<< qubit_channel_kraus($channel, $p, $out) >>. Inputs: C<< $channel >> (integer code): 0 bit flip; 1 phase flip; 2 bit-phase flip; 3 depolarizing; 4 amplitude damping; 5 phase damping. C<< $p >>: the strength of the noise, without units, from 0 to 1. C<< $out >>: At least C<< 32 >> Perl numbers. Result: Returns an integer count or dimension. The number of operators (2 to 4). The operators are written into C<< out >>, each as 4 numbers, row-major. Errors: C<InvalidInput>: The channel code is outside 0 to 5. C<< p >> is not finite or is outside 0 to 1, or C<< out >> has fewer than 16 entries. Example: C<< my $channel = 4; my $p = 0.25; my $out = [(0) x 32]; my $result = qubit_channel_kraus($channel, $p, $out); >>.

=head2 apply_kraus($d, $kraus, $rho, $out, $work), apply_kraus_f32($d, $kraus, $rho, $out, $work)

Applies a channel to a state and gives you the new state. Call: C<< apply_kraus($d, $kraus, $rho, $out, $work) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $kraus >>: the operators, one after the other, each C<< d >> times C<< d >> complex numbers, row-major, finite. C<< $rho >>: the state, C<< d*d >> finite complex numbers. C<< $out >>: At least C<< 2*d*d >> Perl numbers. C<< $work >>: At least C<< 2*d*d >> Perl numbers. Result: Returns C<1>. The new table, written into C<< out >>, row-major. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< kraus >> is empty, is not a whole number of blocks, or has an entry that is not finite, C<< rho >> has the wrong size or an entry that is not finite, or C<< out >> or C<< work >> is too short. Example: C<< my $d = 2; my $kraus = [1, 0, 0, 0, 0, 0, 1, 0]; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $out = [(0) x 8]; my $work = [(0) x 8]; apply_kraus($d, $kraus, $rho, $out, $work); >>.

=head2 depolarize($d, $p, $rho, $out), depolarize_f32($d, $p, $rho, $out)

Mixes a state with pure noise. Call: C<< depolarize($d, $p, $rho, $out) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $p >>: the share of noise, without units, from 0 to 1. 0 keeps the state and 1 gives the fully mixed state. C<< $rho >>: the state, C<< d*d >> finite complex numbers. C<< $out >>: At least C<< 2*d*d >> Perl numbers. Result: Returns C<1>. The new table, written into C<< out >>, row-major. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< p >> is not finite or is outside 0 to 1, C<< rho >> has the wrong size or an entry that is not finite, or C<< out >> is too short. Example: C<< my $d = 2; my $p = 0.25; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $out = [(0) x 8]; depolarize($d, $p, $rho, $out); >>.

=head2 process_fidelity($d, $kraus, $target), process_fidelity_f32($d, $kraus, $target)

Tells you how close a noisy channel is to the gate that you wanted. Call: C<< process_fidelity($d, $kraus, $target) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $kraus >>: the operators of the channel, C<< d >> times C<< d >> blocks, finite. C<< $target >>: the table of the wanted gate, C<< d*d >> finite complex numbers. Result: Returns a Perl number:, without units. 1 means the channel is the gate. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< kraus >> is empty, incomplete or not finite, or C<< target >> has the wrong size or an entry that is not finite. Example: C<< my $d = 2; my $kraus = [1, 0, 0, 0, 0, 0, 1, 0]; my $target = [1, 0, 0, 0, 0, 0, 1, 0]; my $result = process_fidelity($d, $kraus, $target); >>.

=head2 average_gate_fidelity($d, $kraus, $target), average_gate_fidelity_f32($d, $kraus, $target)

Tells you how well a channel acts on an average input, compared with the gate that you wanted. Call: C<< average_gate_fidelity($d, $kraus, $target) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $kraus >>: the operators of the channel, C<< d >> times C<< d >> blocks, finite. C<< $target >>: the table of the wanted gate, C<< d*d >> finite complex numbers. Result: Returns a Perl number:, without units. 1 means a perfect gate. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< kraus >> is empty, incomplete or not finite, or C<< target >> has the wrong size or an entry that is not finite. Example: C<< my $d = 2; my $kraus = [1, 0, 0, 0, 0, 0, 1, 0]; my $target = [1, 0, 0, 0, 0, 0, 1, 0]; my $result = average_gate_fidelity($d, $kraus, $target); >>.

=head2 kron($da, $a, $db, $b, $out), kron_f32($da, $a, $db, $b, $out)

Joins two systems into one bigger system. Call: C<< kron($da, $a, $db, $b, $out) >>. Inputs: C<< $da >>: the sizes of the two tables, at least 1, with C<< da*db >> at most 64. A qubit has size 2. C<< $a >>: the two tables, row-major, finite. C<< $db >>: the sizes of the two tables, at least 1, with C<< da*db >> at most 64. A qubit has size 2. C<< $b >>: the two tables, row-major, finite. C<< $out >>: At least C<< 2*(da*db)**2 >> Perl numbers. Result: Returns C<1>. The joint table, written into C<< out >>, row-major. The first system is the most significant. Errors: C<InvalidInput>: C<< da >> or C<< db >> is outside its range, C<< a >> or C<< b >> has the wrong size or an entry that is not finite, or C<< out >> is too short. Example: C<< my $da = 2; my $a = [0.75, 0, 0, 0, 0, 0, 0.25, 0]; my $db = 2; my $b = [1, 0, 0, 0, 0, 0, 0, 0]; my $out = [(0) x 32]; kron($da, $a, $db, $b, $out); >>.

=head2 partial_trace($da, $db, $keep, $rho, $out), partial_trace_f32($da, $db, $keep, $rho, $out)

Cuts one part away from a two-part system and keeps the other. Call: C<< partial_trace($da, $db, $keep, $rho, $out) >>. Inputs: C<< $da >>: the sizes of part A and part B, at least 1, with C<< da*db >> at most 64. C<< $db >>: the sizes of part A and part B, at least 1, with C<< da*db >> at most 64. C<< $keep >> (integer code): 0 selects A; 1 selects B. C<< $rho >>: the joint table, C<< (da*db) >> squared finite complex numbers. C<< $out >>: At least C<< 2*kept_dimension**2 >> Perl numbers. The kept dimension is C<< da >> for C<< $keep = 0 >>, or C<< db >> for C<< $keep = 1 >>. Result: Returns C<1>. The table of the kept part, written into C<< out >>, row-major. Errors: C<InvalidInput>: The C<< keep >> code is outside 0 to 1. C<< da >> or C<< db >> is outside its range, C<< rho >> has the wrong size or an entry that is not finite, or C<< out >> is too short. Example: C<< my $da = 2; my $db = 2; my $keep = 0; my $rho = [1, 0, (0) x 30]; my $out = [(0) x 8]; partial_trace($da, $db, $keep, $rho, $out); >>.

=head2 partial_trace_multi($dims, $keep, $rho, $out), partial_trace_multi_f32($dims, $keep, $rho, $out)

Cuts away any set of parts from a system that has many parts. Call: C<< partial_trace_multi($dims, $keep, $rho, $out) >>. Inputs: C<< $dims >> (array reference): the size of each part, each at least 1, with a product of at most 64. C<< $keep >> (array reference (integer code)): One 0 or 1 per subsystem; 1 keeps it. C<< $rho >>: the joint table, finite. C<< $out >>: At least C<< 2*kept_dimension**2 >> Perl numbers. The kept dimension is the product of dimensions whose C<< keep >> entry is 1; it is 1 when none are kept. Result: Returns an integer count or dimension. The size of the kept table, and the table itself in C<< out >>, row-major. Errors: C<InvalidInput>: A C<< keep >> code is outside 0 to 1. C<< dims >> is empty, has a zero, or has a product above 64, C<< keep >> has a different length, C<< rho >> has the wrong size or an entry that is not finite, or C<< out >> is too short. Example: C<< my $dims = [2, 2]; my $keep = [1, 0]; my $rho = [1, 0, (0) x 30]; my $out = [(0) x 8]; my $result = partial_trace_multi($dims, $keep, $rho, $out); >>.

=head2 permute_subsystems($dims, $perm, $rho, $out), permute_subsystems_f32($dims, $perm, $rho, $out)

Changes the order of the parts of a system. Call: C<< permute_subsystems($dims, $perm, $rho, $out) >>. Inputs: C<< $dims >> (array reference): the size of each part, each at least 1, with a product of at most 64. C<< $perm >> (array reference): the new order. Output part C<< s >> is input part C<< perm[s] >>. C<< $rho >>: the table, finite. C<< $out >>: At least C<< 2*product(dims)**2 >> Perl numbers. Result: Returns C<1>. The reordered table, written into C<< out >>, row-major. Errors: C<InvalidInput>: C<< dims >> is empty, has a zero, or has a product above 64, C<< perm >> is not a re-ordering of the indices 0 to C<< scalar(@$dims)-1 >>, C<< rho >> has the wrong size or an entry that is not finite, or C<< out >> is too short. Example: C<< my $dims = [2, 2]; my $perm = [1, 0]; my $rho = [1, 0, (0) x 30]; my $out = [(0) x 32]; permute_subsystems($dims, $perm, $rho, $out); >>.

=head2 hermitian_eigenvalues($d, $a, $values, $work), hermitian_eigenvalues_f32($d, $a, $values, $work)

Gives you the eigenvalues of a Hermitian table, from small to large. Call: C<< hermitian_eigenvalues($d, $a, $values, $work) >>. Inputs: C<< $d >>: the size, from 1 to 64. C<< $a >>: the Hermitian table, C<< d*d >> finite complex numbers, row-major. C<< $values >> (array reference (real, mutable)): At least C<< d >> Perl numbers. C<< $work >>: At least C<< 2*d*d >> Perl numbers. Result: Returns C<1>. The C<< d >> eigenvalues, in C<< values >>, from small to large. They have the same unit as the entries of C<< a >>. Eigenvalues have the unit of C<< a >>; eigenvectors have no unit. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< a >> has the wrong size, has an entry that is not finite, or is not Hermitian, C<< values >> or C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $d = 2; my $a = [0.75, 0, 0, 0, 0, 0, 0.25, 0]; my $values = [(0) x 2]; my $work = [(0) x 8]; hermitian_eigenvalues($d, $a, $values, $work); >>.

=head2 hermitian_eigen($d, $a, $values, $vectors, $work), hermitian_eigen_f32($d, $a, $values, $vectors, $work)

Gives you the eigenvalues and the eigenvectors of a Hermitian table. Call: C<< hermitian_eigen($d, $a, $values, $vectors, $work) >>. Inputs: C<< $d >>: the size, from 1 to 64. C<< $a >>: the Hermitian table, C<< d*d >> finite complex numbers. C<< $values >> (array reference (real, mutable)): At least C<< d >> Perl numbers. C<< $vectors >>: At least C<< 2*d*d >> Perl numbers. C<< $work >>: At least C<< 2*d*d >> Perl numbers. Result: Returns C<1>. The eigenvalues in C<< values >>, from small to large. The eigenvectors are the columns of C<< vectors >>. Eigenvalues have the unit of C<< a >>; eigenvectors have no unit. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< a >> has the wrong size, has an entry that is not finite, or is not Hermitian, one of the output lists is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $d = 2; my $a = [0.75, 0, 0, 0, 0, 0, 0.25, 0]; my $values = [(0) x 2]; my $vectors = [(0) x 8]; my $work = [(0) x 8]; hermitian_eigen($d, $a, $values, $vectors, $work); >>.

=head2 psd_sqrt($d, $a, $out, $work), psd_sqrt_f32($d, $a, $out, $work)

Gives you the square root of a table that has no negative eigenvalue. Call: C<< psd_sqrt($d, $a, $out, $work) >>. Inputs: C<< $d >>: the size, from 1 to 64. C<< $a >>: the Hermitian table, C<< d*d >> finite complex numbers, positive semidefinite. C<< $out >>: At least C<< 2*d*d >> Perl numbers. C<< $work >>: At least C<< 4*d*d >> Perl numbers. Result: Returns C<1>. The square root table, written into C<< out >>, row-major. Multiplied by itself, it gives C<< a >>. The output unit is the square root of the unit of C<< a >>. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< a >> has the wrong size, has an entry that is not finite, is not Hermitian, or has a clearly negative eigenvalue, C<< out >> or C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $d = 2; my $a = [0.75, 0, 0, 0, 0, 0, 0.25, 0]; my $out = [(0) x 8]; my $work = [(0) x 16]; psd_sqrt($d, $a, $out, $work); >>.

=head2 concurrence_pure($psi), concurrence_pure_f32($psi)

Tells you how strongly two qubits are linked when you know their pure state exactly. Call: C<< concurrence_pure($psi) >>. Inputs: C<< $psi >>: the ket of two qubits, 4 finite complex numbers. They need not be normal. Result: Returns a Perl number: from 0 to 1. Errors: C<InvalidInput>: C<< psi >> has the wrong length, a value is not finite, or the ket has zero norm. Correct the dimensions and supply a finite nonzero ket of the required length. Example: C<< my $psi = [1, 0, 0, 0, 0, 0, 1, 0]; my $result = concurrence_pure($psi); >>.

=head2 i_concurrence($da, $db, $psi), i_concurrence_f32($da, $db, $psi)

Tells you how strongly the two parts of a pure state are linked, when the parts can be larger than a qubit. Call: C<< i_concurrence($da, $db, $psi) >>. Inputs: C<< $da >>: 1 to 64; C<< da*db <= 64 >>. C<< $db >>: 1 to 64; C<< da*db <= 64 >>. C<< $psi >>: the ket, C<< da*db >> finite complex numbers. Result: Returns a Perl number:, without units. Errors: C<InvalidInput>: A dimension is outside 1 to 64, the product C<< da*db >> exceeds 64, or C<< psi >> has the wrong length, a value is not finite, or the ket has zero norm. Correct the dimensions and supply a finite nonzero ket of the required length. Example: C<< my $da = 2; my $db = 2; my $psi = [1, 0, 0, 0, 0, 0, 1, 0]; my $result = i_concurrence($da, $db, $psi); >>.

=head2 concurrence($rho, $work), concurrence_f32($rho, $work)

Tells you how strongly two qubits are linked. Call: C<< concurrence($rho, $work) >>. Inputs: C<< $rho >>: the density matrix of two qubits, 16 complex numbers, row-major, finite and Hermitian, without units. C<< $work >>: At least C<< 128 >> Perl numbers. Result: Returns a Perl number: from 0 to 1. 0 means no entanglement and 1 means the strongest link. Errors: C<InvalidInput>: C<< rho >> has the wrong size, has an entry that is not finite, is not Hermitian, or has an eigenvalue that is clearly negative, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $rho = [1, 0, (0) x 30]; my $work = [(0) x 128]; my $result = concurrence($rho, $work); >>.

=head2 entanglement_of_formation($rho, $work), entanglement_of_formation_f32($rho, $work)

Tells you how many bits of entanglement two qubits hold. Call: C<< entanglement_of_formation($rho, $work) >>. Inputs: C<< $rho >>: the density matrix of two qubits, 16 complex numbers, row-major, finite and Hermitian, without units. C<< $work >>: At least C<< 128 >> Perl numbers. Result: Returns a Perl number: from 0 to 1, in bits. Errors: C<InvalidInput>: C<< rho >> has the wrong size, has an entry that is not finite, is not Hermitian, or has an eigenvalue that is clearly negative, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $rho = [1, 0, (0) x 30]; my $work = [(0) x 128]; my $result = entanglement_of_formation($rho, $work); >>.

=head2 shannon_entropy($p), shannon_entropy_f32($p)

Tells you how uncertain a set of chances is. Call: C<< shannon_entropy($p) >>. Inputs: C<< $p >>: a list of chances, finite, not negative, without units. The list must not be empty. They should add up to 1, but the function does not check this. Result: Returns a Perl number:, 0 or more, in bits. Errors: C<InvalidInput>: C<< p >> is empty, has an entry that is not finite, or has a negative entry. Example: C<< my $p = [0.25, 0.75]; my $result = shannon_entropy($p); >>.

=head2 von_neumann_entropy($d, $rho, $work), von_neumann_entropy_f32($d, $rho, $work)

Tells you how mixed a quantum state is. 0 means that you know the state exactly. Call: C<< von_neumann_entropy($d, $rho, $work) >>. Inputs: C<< $d >>: the size, from 1 to 64. C<< $rho >>: the density matrix, C<< d*d >> finite complex numbers, Hermitian, without units. C<< $work >>: At least C<< 2*d*d >> Perl numbers. Result: Returns a Perl number:, 0 or more, in bits. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< rho >> has the wrong size, has an entry that is not finite, is not Hermitian, or has a clearly negative eigenvalue, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $d = 2; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $work = [(0) x 8]; my $result = von_neumann_entropy($d, $rho, $work); >>.

=head2 renyi_entropy($d, $alpha, $rho, $work), renyi_entropy_f32($d, $alpha, $rho, $work)

Tells you how mixed a state is, with a setting that you choose. A high setting looks at the biggest eigenvalues. A low setting looks at all of them. Call: C<< renyi_entropy($d, $alpha, $rho, $work) >>. Inputs: C<< $d >>: the size, from 1 to 64. C<< $alpha >>: the setting, finite and more than 0, without units. C<< $rho >>: the density matrix, C<< d*d >> finite complex numbers, Hermitian. C<< $work >>: At least C<< 2*d*d >> Perl numbers. Result: Returns a Perl number:, 0 or more, in bits. For C<< alpha >> = 1 it is the von Neumann entropy. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< alpha >> is not finite or is 0 or less, C<< rho >> has the wrong size, has an entry that is not finite, is not Hermitian, or has a clearly negative eigenvalue, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $d = 2; my $alpha = 2; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $work = [(0) x 8]; my $result = renyi_entropy($d, $alpha, $rho, $work); >>.

=head2 relative_entropy($d, $rho, $sigma, $work), relative_entropy_f32($d, $rho, $sigma, $work)

Tells you how bad it is to take one state for another. Call: C<< relative_entropy($d, $rho, $sigma, $work) >>. Inputs: C<< $d >>: the size, from 1 to 64. C<< $rho >>: two density matrices, C<< d*d >> finite complex numbers each, Hermitian, without units. C<< $sigma >>: two density matrices, C<< d*d >> finite complex numbers each, Hermitian, without units. C<< $work >>: At least C<< 6*d*d >> Perl numbers. Result: Returns a Perl number in bits. It measures the difference from C<< rho >> to C<< sigma >>. A support mismatch throws C<< NoValue >> instead of returning infinity. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, a table has the wrong size, has an entry that is not finite, is not Hermitian, or has a clearly negative eigenvalue, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. C<NoValue> also means that C<< rho >> has weight outside the support of C<< sigma >>. Use a model state that covers that weight. Example: C<< my $d = 2; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $sigma = [0.5, 0, 0, 0, 0, 0, 0.5, 0]; my $work = [(0) x 24]; my $result = relative_entropy($d, $rho, $sigma, $work); >>.

=head2 conditional_entropy($da, $db, $rho, $work), conditional_entropy_f32($da, $db, $rho, $work)

Tells you how much uncertainty is left in part A when you know part B. The result can be negative for entangled states. Call: C<< conditional_entropy($da, $db, $rho, $work) >>. Inputs: C<< $da >>: the sizes of the two parts, at least 1, with a product of at most 64. C<< $db >>: the sizes of the two parts, at least 1, with a product of at most 64. C<< $rho >>: the joint density matrix, finite, Hermitian and positive semidefinite. C<< $work >>: At least C<< 6*(da*db)**2 >> Perl numbers. Result: Returns a Perl number:, in bits. Errors: C<InvalidInput>: A size is not valid, C<< rho >> has the wrong size, has an entry that is not finite, is not Hermitian, or has a clearly negative eigenvalue, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $da = 2; my $db = 2; my $rho = [1, 0, (0) x 30]; my $work = [(0) x 96]; my $result = conditional_entropy($da, $db, $rho, $work); >>.

=head2 mutual_information($da, $db, $rho, $work), mutual_information_f32($da, $db, $rho, $work)

Tells you how much part A and part B know about each other. Call: C<< mutual_information($da, $db, $rho, $work) >>. Inputs: C<< $da >>: the sizes of the two parts, at least 1, with a product of at most 64. C<< $db >>: the sizes of the two parts, at least 1, with a product of at most 64. C<< $rho >>: the joint density matrix, finite, Hermitian and positive semidefinite. C<< $work >>: At least C<< 6*(da*db)**2 >> Perl numbers. Result: Returns a Perl number:, 0 or more, in bits. Errors: C<InvalidInput>: A size is not valid, C<< rho >> has the wrong size, has an entry that is not finite, is not Hermitian, or has a clearly negative eigenvalue, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $da = 2; my $db = 2; my $rho = [1, 0, (0) x 30]; my $work = [(0) x 96]; my $result = mutual_information($da, $db, $rho, $work); >>.

=head2 fidelity($d, $rho, $sigma, $work), fidelity_f32($d, $rho, $sigma, $work)

Tells you how much two states look alike. Call: C<< fidelity($d, $rho, $sigma, $work) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $rho >>: two density matrices, C<< d*d >> complex numbers each, finite, Hermitian and positive semidefinite, without units. Exactly C<< d*d >> complex entries. C<< $sigma >>: two density matrices, C<< d*d >> complex numbers each, finite, Hermitian and positive semidefinite, without units. Exactly C<< d*d >> complex entries. C<< $work >>: At least C<< 8*d*d >> Perl numbers. Result: Returns a Perl number: from 0 to 1. 1 means that the states are equal. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, a table has the wrong size, has an entry that is not finite, is not Hermitian, or has a clearly negative eigenvalue, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $d = 2; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $sigma = [0.5, 0, 0, 0, 0, 0, 0.5, 0]; my $work = [(0) x 32]; my $result = fidelity($d, $rho, $sigma, $work); >>.

=head2 trace_distance($d, $rho, $sigma, $work), trace_distance_f32($d, $rho, $sigma, $work)

Tells you how well an observer can tell two states apart. Call: C<< trace_distance($d, $rho, $sigma, $work) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $rho >>: two Hermitian tables, C<< d*d >> finite complex numbers each, without units. Exactly C<< d*d >> complex entries. C<< $sigma >>: two Hermitian tables, C<< d*d >> finite complex numbers each, without units. Exactly C<< d*d >> complex entries. C<< $work >>: At least C<< 4*d*d >> Perl numbers. Result: Returns a Perl number: from 0 to 1 for states. 0 means that the states are equal. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, a table has the wrong size, has an entry that is not finite, or is not Hermitian, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $d = 2; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $sigma = [0.5, 0, 0, 0, 0, 0, 0.5, 0]; my $work = [(0) x 16]; my $result = trace_distance($d, $rho, $sigma, $work); >>.

=head2 bures_distance($d, $rho, $sigma, $work), bures_distance_f32($d, $rho, $sigma, $work)

Tells you how far apart two states are, as a true distance that comes from the fidelity. Call: C<< bures_distance($d, $rho, $sigma, $work) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $rho >>: two density matrices, finite, Hermitian and positive semidefinite, without units. Exactly C<< d*d >> complex entries. C<< $sigma >>: two density matrices, finite, Hermitian and positive semidefinite, without units. Exactly C<< d*d >> complex entries. C<< $work >>: At least C<< 8*d*d >> Perl numbers. Result: Returns a Perl number: from 0 to the square root of 2. 0 means that the states are equal. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, a table has the wrong size, has an entry that is not finite, is not Hermitian, or has a clearly negative eigenvalue, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $d = 2; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $sigma = [0.5, 0, 0, 0, 0, 0, 0.5, 0]; my $work = [(0) x 32]; my $result = bures_distance($d, $rho, $sigma, $work); >>.

=head2 hilbert_schmidt_distance($d, $rho, $sigma), hilbert_schmidt_distance_f32($d, $rho, $sigma)

Tells you how far apart two tables are, entry by entry. Call: C<< hilbert_schmidt_distance($d, $rho, $sigma) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $rho >>: two Hermitian tables, C<< d*d >> finite complex numbers each, without units. Exactly C<< d*d >> complex entries. C<< $sigma >>: two Hermitian tables, C<< d*d >> finite complex numbers each, without units. Exactly C<< d*d >> complex entries. Result: Returns a Perl number:, 0 or more. 0 means that the tables are equal. Errors: C<InvalidInput>: C<< d >> is not valid, or a table has the wrong size, has an entry that is not finite, or is not Hermitian. Example: C<< my $d = 2; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $sigma = [0.5, 0, 0, 0, 0, 0, 0.5, 0]; my $result = hilbert_schmidt_distance($d, $rho, $sigma); >>.

=head2 jensen_shannon_divergence($d, $rho, $sigma, $work), jensen_shannon_divergence_f32($d, $rho, $sigma, $work)

Tells you how different two states are, on a scale from 0 to 1 bit. Call: C<< jensen_shannon_divergence($d, $rho, $sigma, $work) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $rho >>: two density matrices, finite, Hermitian and positive semidefinite, without units. Exactly C<< d*d >> complex entries. C<< $sigma >>: two density matrices, finite, Hermitian and positive semidefinite, without units. Exactly C<< d*d >> complex entries. C<< $work >>: At least C<< 4*d*d >> Perl numbers. Result: Returns a Perl number: from 0 to 1, in bits. Errors: C<InvalidInput>: C<< d >> is not valid, a table has the wrong size, has an entry that is not finite, is not Hermitian, or has a clearly negative eigenvalue, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $d = 2; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $sigma = [0.5, 0, 0, 0, 0, 0, 0.5, 0]; my $work = [(0) x 16]; my $result = jensen_shannon_divergence($d, $rho, $sigma, $work); >>.

=head2 haar_state($d, $normals, $out), haar_state_f32($d, $normals, $out)

Turns random numbers into a random pure state of a system. Call: C<< haar_state($d, $normals, $out) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $normals >>: exactly C<< 2*d >> finite random numbers from the standard normal distribution (mean 0, spread 1), without units. C<< $out >>: At least C<< 2*d >> Perl numbers. Result: Returns C<1>. A ket of length 1, written into C<< out >>. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< normals >> does not have exactly C<< 2*d >> finite numbers, C<< out >> is too short. C<NoValue>: All normal samples are zero. Supply a new set of samples. Example: C<< my $d = 2; my $normals = [1, 0, 0, 1]; my $out = [(0) x 4]; haar_state($d, $normals, $out); >>.

=head2 haar_unitary($d, $normals, $out), haar_unitary_f32($d, $normals, $out)

Turns random numbers into a random rotation of a system. A rotation is a table that keeps all lengths. Call: C<< haar_unitary($d, $normals, $out) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $normals >>: exactly C<< 2*d*d >> finite random numbers from the standard normal distribution (mean 0, spread 1), without units. C<< $out >>: At least C<< 2*d*d >> Perl numbers. Result: Returns C<1>. A unitary table, written into C<< out >>, row-major. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< normals >> does not have exactly C<< 2*d*d >> finite numbers, C<< out >> is too short. C<NoValue>: A column has zero length after projection. Supply independent normal samples. Example: C<< my $d = 2; my $normals = [1, 0, 0, 0, 0, 0, 1, 0]; my $out = [(0) x 8]; haar_unitary($d, $normals, $out); >>.

=head2 partial_transpose($da, $db, $which, $rho, $out), partial_transpose_f32($da, $db, $which, $rho, $out)

Flips one part of a two-part state and keeps the other. Call: C<< partial_transpose($da, $db, $which, $rho, $out) >>. Inputs: C<< $da >>: the sizes of part A and part B, at least 1, with C<< da*db >> at most 64. C<< $db >>: the sizes of part A and part B, at least 1, with C<< da*db >> at most 64. C<< $which >> (integer code): 0 selects A; 1 selects B. C<< $rho >>: the joint table, C<< (da*db) >> squared finite complex numbers. C<< $out >>: At least C<< 2*(da*db)**2 >> Perl numbers. Result: Returns C<1>. The flipped table, written into C<< out >>, row-major. Errors: C<InvalidInput>: The C<< which >> code is outside 0 to 1. C<< da >> or C<< db >> is outside its range, C<< rho >> has the wrong size or an entry that is not finite, or C<< out >> is too short. Example: C<< my $da = 2; my $db = 2; my $which = 1; my $rho = [1, 0, (0) x 30]; my $out = [(0) x 32]; partial_transpose($da, $db, $which, $rho, $out); >>.

=head2 negativity($da, $db, $rho, $work), negativity_f32($da, $db, $rho, $work)

Tells you how entangled two parts are, for parts of any size. Call: C<< negativity($da, $db, $rho, $work) >>. Inputs: C<< $da >>: the sizes of the two parts, at least 1, with C<< da*db >> at most 64. C<< $db >>: the sizes of the two parts, at least 1, with C<< da*db >> at most 64. C<< $rho >>: the joint density matrix, finite and Hermitian, without units. C<< $work >>: At least C<< 4*(da*db)**2 >> Perl numbers. Result: Returns a Perl number:, 0 or more, without units. 0 means that the test finds no entanglement. Errors: C<InvalidInput>: A size is outside its range, C<< rho >> has the wrong size, has an entry that is not finite, or is not Hermitian, C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $da = 2; my $db = 2; my $rho = [1, 0, (0) x 30]; my $work = [(0) x 64]; my $result = negativity($da, $db, $rho, $work); >>.

=head2 log_negativity($da, $db, $rho, $work), log_negativity_f32($da, $db, $rho, $work)

Tells you the entanglement of two parts as a number of bits. Call: C<< log_negativity($da, $db, $rho, $work) >>. Inputs: C<< $da >>: the sizes of the two parts, at least 1, with C<< da*db >> at most 64. C<< $db >>: the sizes of the two parts, at least 1, with C<< da*db >> at most 64. C<< $rho >>: the joint density matrix, finite and Hermitian, without units. C<< $work >>: At least C<< 4*(da*db)**2 >> Perl numbers. Result: Returns a Perl number:, 0 or more, in bits. Errors: C<InvalidInput>: A dimension is outside its range, C<< rho >> has the wrong size, a value is not finite, the matrix is not Hermitian, or C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge, or the sum of the absolute eigenvalues is zero. Use a nonzero state or try better scaled input. Example: C<< my $da = 2; my $db = 2; my $rho = [1, 0, (0) x 30]; my $work = [(0) x 64]; my $result = log_negativity($da, $db, $rho, $work); >>.

=head2 realign($da, $db, $rho, $out), realign_f32($da, $db, $rho, $out)

Rearranges the entries of a two-part state into a new table. Call: C<< realign($da, $db, $rho, $out) >>. Inputs: C<< $da >>: the sizes of the two parts, at least 1, with C<< da*db >> at most 64 and C<< da*da >> at most 64. C<< $db >>: the sizes of the two parts, at least 1, with C<< da*db >> at most 64 and C<< da*da >> at most 64. C<< $rho >>: the joint table, finite and Hermitian. C<< $out >>: At least C<< 2*(da*db)**2 >> Perl numbers. Result: Returns C<1>. The new table, written into C<< out >>, row-major. Errors: C<InvalidInput>: A size is not valid, C<< rho >> has the wrong size, has an entry that is not finite, or is not Hermitian, or C<< out >> is too short. Example: C<< my $da = 2; my $db = 2; my $rho = [1, 0, (0) x 30]; my $out = [(0) x 32]; realign($da, $db, $rho, $out); >>.

=head2 ccnr_norm($da, $db, $rho, $work), ccnr_norm_f32($da, $db, $rho, $work)

Gives you a number that can show that a state is entangled. If the number is more than 1 for a state with trace 1, the state is entangled. Call: C<< ccnr_norm($da, $db, $rho, $work) >>. Inputs: C<< $da >>: the sizes of the two parts, at least 1, with C<< da*db >> at most 64 and C<< da*da >> at most 64. C<< $db >>: the sizes of the two parts, at least 1, with C<< da*db >> at most 64 and C<< da*da >> at most 64. C<< $rho >>: the joint table, finite and Hermitian. C<< $work >>: At least C<< 2*(da*db)**2+4*da**4 >> Perl numbers. Result: Returns a Perl number:, 0 or more, without units. Errors: C<InvalidInput>: A dimension is outside its limits, C<< rho >> has the wrong size, a value is not finite, the matrix is not Hermitian, C<< work >> is too short, or a computed Gram eigenvalue is below the negative cutoff. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $da = 2; my $db = 2; my $rho = [1, 0, (0) x 30]; my $work = [(0) x 96]; my $result = ccnr_norm($da, $db, $rho, $work); >>.

=head2 superoperator_from_choi($d, $choi, $out), superoperator_from_choi_f32($d, $choi, $out)

Changes the Choi matrix of a channel into its superoperator. Call: C<< superoperator_from_choi($d, $choi, $out) >>. Inputs: C<< $d >>: the dimension, from 1 to 8. C<< $choi >>: C<< d >> to the fourth power finite complex numbers. C<< $out >>: At least C<< 2*d**4 >> Perl numbers. Result: Returns C<1>. The superoperator, written into C<< out >>. Errors: C<InvalidInput>: C<< d >> is not valid, C<< choi >> has the wrong size or an entry that is not finite, or C<< out >> is too short. Example: C<< my $d = 2; my $choi = [1, 0, 0, 0, 0, 0, 1, 0, (0) x 16, 1, 0, 0, 0, 0, 0, 1, 0]; my $out = [(0) x 32]; superoperator_from_choi($d, $choi, $out); >>.

=head2 choi_from_superoperator($d, $superop, $out), choi_from_superoperator_f32($d, $superop, $out)

Changes the superoperator of a channel into its Choi matrix. It is the inverse of C<< superoperator_from_choi >>. Call: C<< choi_from_superoperator($d, $superop, $out) >>. Inputs: C<< $d >>: the dimension, from 1 to 8. C<< $superop >>: C<< d >> to the fourth power finite complex numbers. C<< $out >>: At least C<< 2*d**4 >> Perl numbers. Result: Returns C<1>. The Choi matrix, written into C<< out >>. Errors: C<InvalidInput>: C<< d >> is not valid, C<< superop >> has the wrong size or an entry that is not finite, or C<< out >> is too short. Example: C<< my $d = 2; my $superop = [1, 0, (0) x 8, 1, 0, (0) x 8, 1, 0, (0) x 8, 1, 0]; my $out = [(0) x 32]; choi_from_superoperator($d, $superop, $out); >>.

=head2 trace_preserving_defect($d, $choi), trace_preserving_defect_f32($d, $choi)

Tells you how far a channel is from keeping the total chance equal to 1. 0 means that the channel is exact. Call: C<< trace_preserving_defect($d, $choi) >>. Inputs: C<< $d >>: the dimension, from 1 to 8. C<< $choi >>: the Choi matrix, C<< d >> to the fourth power finite complex numbers. Result: Returns a Perl number:, 0 or more, without units. Errors: C<InvalidInput>: C<< d >> is not valid, or C<< choi >> has the wrong size or an entry that is not finite. Example: C<< my $d = 2; my $choi = [1, 0, 0, 0, 0, 0, 1, 0, (0) x 16, 1, 0, 0, 0, 0, 0, 1, 0]; my $result = trace_preserving_defect($d, $choi); >>.

=head2 unital_defect($d, $choi), unital_defect_f32($d, $choi)

Tells you how far a channel is from keeping the fully mixed state unchanged. 0 means that it does. Call: C<< unital_defect($d, $choi) >>. Inputs: C<< $d >>: the dimension, from 1 to 8. C<< $choi >>: the Choi matrix, C<< d >> to the fourth power finite complex numbers. Result: Returns a Perl number:, 0 or more, without units. Errors: C<InvalidInput>: C<< d >> is not valid, or C<< choi >> has the wrong size or an entry that is not finite. Example: C<< my $d = 2; my $choi = [1, 0, 0, 0, 0, 0, 1, 0, (0) x 16, 1, 0, 0, 0, 0, 0, 1, 0]; my $result = unital_defect($d, $choi); >>.

=head2 choi_from_kraus($d, $kraus, $out), choi_from_kraus_f32($d, $kraus, $out)

Turns the Kraus operators of a channel into one big table, the Choi matrix. Call: C<< choi_from_kraus($d, $kraus, $out) >>. Inputs: C<< $d >>: the dimension, from 1 to 8 (C<< d*d >> at most 64). C<< $kraus >>: the operators, each C<< d*d >> finite complex numbers, row-major. C<< $out >>: At least C<< 2*d**4 >> Perl numbers. Result: Returns C<1>. The Choi matrix, written into C<< out >>, row-major. It is not divided by C<< d >>. Errors: C<InvalidInput>: C<< d >> is less than 1 or C<< d*d >> is more than 64, C<< kraus >> is empty, incomplete or not finite, or C<< out >> is too short. Example: C<< my $d = 2; my $kraus = [1, 0, 0, 0, 0, 0, 1, 0]; my $out = [(0) x 32]; choi_from_kraus($d, $kraus, $out); >>.

=head2 superoperator_from_kraus($d, $kraus, $out), superoperator_from_kraus_f32($d, $kraus, $out)

Turns the Kraus operators of a channel into a table that you can multiply by a state. Call: C<< superoperator_from_kraus($d, $kraus, $out) >>. Inputs: C<< $d >>: the dimension, from 1 to 8 (C<< d*d >> at most 64). C<< $kraus >>: the operators, each C<< d*d >> finite complex numbers, row-major. C<< $out >>: At least C<< 2*d**4 >> Perl numbers. Result: Returns C<1>. The table, written into C<< out >>, row-major. It works on a state that is stored column by column. Errors: C<InvalidInput>: C<< d >> is less than 1 or C<< d*d >> is more than 64, C<< kraus >> is empty, incomplete or not finite, or C<< out >> is too short. Example: C<< my $d = 2; my $kraus = [1, 0, 0, 0, 0, 0, 1, 0]; my $out = [(0) x 32]; superoperator_from_kraus($d, $kraus, $out); >>.

=head2 ptm_from_kraus($n_qubits, $kraus, $out, $work), ptm_from_kraus_f32($n_qubits, $kraus, $out, $work)

Turns the Kraus operators of a channel on qubits into a table of real numbers, the Pauli transfer matrix. Call: C<< ptm_from_kraus($n_qubits, $kraus, $out, $work) >>. Inputs: C<< $n_qubits >>: the number of qubits, from 1 to 3. C<< $kraus >>: the operators, each C<< 2^n >> by C<< 2^n >> finite complex numbers. C<< $out >> (array reference (real, mutable)): At least C<< d**4 >> Perl numbers. C<< $work >>: At least C<< 6*d*d >> Perl numbers. Result: Returns C<1>. The real table, written into C<< out >>, row-major. Errors: C<InvalidInput>: C<< n_qubits >> is outside 1 to 3, C<< kraus >> is empty, incomplete or not finite, or C<< out >> or C<< work >> is too short. Example: C<< my $n_qubits = 1; my $kraus = [1, 0, 0, 0, 0, 0, 1, 0]; my $out = [(0) x 16]; my $work = [(0) x 24]; ptm_from_kraus($n_qubits, $kraus, $out, $work); >>.

=head2 kraus_from_choi($d, $choi, $out, $work), kraus_from_choi_f32($d, $choi, $out, $work)

Turns the Choi matrix of a channel back into Kraus operators. Call: C<< kraus_from_choi($d, $choi, $out, $work) >>. Inputs: C<< $d >>: the dimension, from 1 to 8 (C<< d*d >> at most 64). C<< $choi >>: the Choi matrix, C<< d >> to the fourth power finite complex numbers, Hermitian. C<< $out >>: At least C<< 2*d**4 >> Perl numbers. C<< $work >>: At least C<< 4*d**4 >> Perl numbers. Result: Returns an integer count or dimension. The number of operators, and the operators in C<< out >>. The operators are not unique. Errors: C<InvalidInput>: C<< d >> is less than 1 or C<< d*d >> is more than 64, C<< choi >> has the wrong size, has an entry that is not finite, is not Hermitian, or has a clearly negative eigenvalue, C<< out >> or C<< work >> is too short. C<NoValue>: The eigenvalue steps do not converge. Try better scaled input or a different state. Example: C<< my $d = 2; my $choi = [1, 0, 0, 0, 0, 0, 1, 0, (0) x 16, 1, 0, 0, 0, 0, 0, 1, 0]; my $out = [(0) x 32]; my $work = [(0) x 64]; my $result = kraus_from_choi($d, $choi, $out, $work); >>.

=head2 stinespring_from_kraus($d, $kraus, $out), stinespring_from_kraus_f32($d, $kraus, $out)

Packs the Kraus operators of a channel into one tall table. The tall table shows the channel as a rotation of a larger system. Call: C<< stinespring_from_kraus($d, $kraus, $out) >>. Inputs: C<< $d >>: 1 to 64; C<< d*n <= 64 >>. C<< $kraus >>: the operators, each C<< d*d >> finite complex numbers. Nonempty; exactly C<< n*d*d >> finite complex entries; C<< d*n <= 64 >>. C<< $out >>: At least C<< 2*n*d*d >> Perl numbers. Result: Returns an integer count or dimension. The number of operators, and the tall table in C<< out >>. Errors: C<InvalidInput>: C<< d >> is not valid, C<< kraus >> is empty, incomplete or not finite, or C<< out >> is too short. Example: C<< my $d = 2; my $kraus = [1, 0, 0, 0, 0, 0, 1, 0]; my $out = [(0) x 8]; my $result = stinespring_from_kraus($d, $kraus, $out); >>.

=head2 kraus_from_stinespring($d, $n, $v, $out), kraus_from_stinespring_f32($d, $n, $v, $out)

Takes the Kraus operators back out of the tall table of C<< stinespring_from_kraus >>. Call: C<< kraus_from_stinespring($d, $n, $v, $out) >>. Inputs: C<< $d >>: 1 to 64; C<< d*n <= 64 >>. C<< $n >>: At least 1; C<< d*n <= 64 >>. C<< $v >>: the tall table, C<< n*d >> by C<< d >>, finite. C<< $out >>: At least C<< 2*n*d*d >> Perl numbers. Result: Returns C<1>. The C<< n >> operators, written into C<< out >>. Errors: C<InvalidInput>: C<< d >> or C<< n >> is not valid, C<< v >> has the wrong size or an entry that is not finite, or C<< out >> is too short. Example: C<< my $d = 2; my $n = 1; my $v = [1, 0, 0, 0, 0, 0, 1, 0]; my $out = [(0) x 8]; kraus_from_stinespring($d, $n, $v, $out); >>.

=head2 complementary_channel($d, $kraus, $rho, $out, $work), complementary_channel_f32($d, $kraus, $rho, $out, $work)

Tells you what the surroundings of a system learn when a channel acts on it. Call: C<< complementary_channel($d, $kraus, $rho, $out, $work) >>. Inputs: C<< $d >>: 1 to 64; C<< d*n <= 64 >>. C<< $kraus >>: the operators, finite. Nonempty; exactly C<< n*d*d >> finite complex entries; C<< d*n <= 64 >>. C<< $rho >>: the state, C<< d*d >> finite complex numbers. C<< $out >>: At least C<< 2*n*n >> Perl numbers. C<< $work >>: At least C<< 2*n*d*d >> Perl numbers. Result: Returns an integer count or dimension. The number of operators C<< n >>, and the C<< n >> by C<< n >> table in C<< out >>. Errors: C<InvalidInput>: C<< d >> or C<< d*n >> is outside 1 to 64, C<< kraus >> is empty or incomplete, C<< rho >> has the wrong size, an input value is not finite, or C<< out >> or C<< work >> is too short. Example: C<< my $d = 2; my $kraus = [1, 0, 0, 0, 0, 0, 1, 0]; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $out = [(0) x 2]; my $work = [(0) x 8]; my $result = complementary_channel($d, $kraus, $rho, $out, $work); >>.

=head2 density_from_ket($d, $ket, $out), density_from_ket_f32($d, $ket, $out)

Turns the list of numbers of a pure state into its density matrix. Call: C<< density_from_ket($d, $ket, $out) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $ket >>: exactly C<< d >> finite complex numbers, without units. Make the length 1 first if you want trace 1. C<< $out >>: At least C<< 2*d*d >> Perl numbers. Result: Returns C<1>. The density matrix, written into C<< out >>, row-major. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, C<< ket >> does not have C<< d >> entries or has an entry that is not finite, or C<< out >> is too short. Example: C<< my $d = 2; my $ket = [1, 0, 0, 0]; my $out = [(0) x 8]; density_from_ket($d, $ket, $out); >>.

=head2 purity($d, $rho), purity_f32($d, $rho)

Tells you how pure a state is. 1 means that you know the state exactly. Call: C<< purity($d, $rho) >>. Inputs: C<< $d >>: the dimension, from 1 to 64. C<< $rho >>: the density matrix, C<< d*d >> finite complex numbers, Hermitian, without units. Result: Returns a Perl number:. For a normal state it is from 1 divided by C<< d >> up to 1. Errors: C<InvalidInput>: C<< d >> is outside 1 to 64, or C<< rho >> has the wrong size, has an entry that is not finite, or is not Hermitian. Example: C<< my $d = 2; my $rho = [1, 0, 0, 0, 0, 0, 0, 0]; my $result = purity($d, $rho); >>.

=head1 ERRORS

Failed native calls throw subclasses of L<Math::RiceMath::Qinfo::Error>. All class names below start with C<Math::RiceMath::Qinfo::Error::>. C<InvalidInput> means an argument fails a documented rule. Correct C<field> as C<reason> states. C<NoValue> means the method cannot produce a result. Follow the function's advice. C<NullPointer> means the native call received a null pointer. Check the library version. C<Panic> means the native library caught an internal panic. Report the inputs and error fields. C<UnknownError> means the status has no known kind. Check that the library versions match. C<LibraryNotFound> means no library file was found, or the override file does not exist. Install the native library and set C<RICEMATH_QINFO_LIB> to its full path. Native objects provide C<status>, C<kind>, C<kind_name>, C<field>, C<reason>, C<position> and C<set>. C<kind> is 1 through 5 for the native classes in the order above. C<kind_name> is C<invalid_input>, C<no_value>, C<null_pointer>, C<panic> or C<unknown_error>. C<position> is the zero-based C argument position, counting pointers and lengths, or undef. For a named argument, C<status = kind + 256*(position+1)>. C<expected>, C<found>, C<index>, C<expected_value> and C<found_value> are numeric accessors. Only fields marked by C<set> have values. The core currently leaves C<set> zero. Thus those numeric values are undef. Loading errors supply C<kind_name> and C<reason>. C<message> and stringification give the kind, field and reason. The base class also provides C<new>, C<throw> and C<from_detail> for constructing errors. A wrong argument count croaks with the expected usage. A non-array input where an array reference is needed can raise a plain Perl exception. Save C<$@> after C<eval>. Check that it is an object before calling methods.

=head1 NUMBER TYPES AND ACCURACY

Default calls use double precision. C<_f32> calls use single precision internally. Results widen to Perl numbers. More printed digits do not add precision. Use finite numeric inputs. Do not pass infinity or a not-a-number value. Integer arguments must be nonnegative whole numbers in the stated range. String inputs have no separate exact-number API. The binding packs values as Perl numbers. All transcendental math uses the Rust core's libm operations. Hermitian inputs must have conjugate opposite entries within C<64*epsilon*m>. Here C<m> is the largest real or imaginary entry part. The functions use the lower triangle and the real diagonal. For positive semidefinite inputs, eigenvalues within C<8*d*epsilon*max_abs_eigenvalue> count as zero. A more negative eigenvalue is an input error. C<epsilon> is C<2^-52> for double precision and C<2^-23> for single precision. Core results were checked against independent calculations at 60 decimal digits, NumPy and SciPy in double precision, and mathematical properties. Perl tests compare both precisions with Rust result bits, error codes and fields. These checks cover recorded inputs. They do not give an error bound for all inputs. The largest recorded scaled error is for Bures distance: 498203.962 units of C<epsilon*scale> for double precision and 7.771 for single precision. The respective test limits are 4194304 and 64 units. C<scale> is the largest of 1, the reference result size and the input Euclidean norm. Bures distance can lose about half the digits for almost equal states. See the L<accuracy report|https://github.com/ricemath/ricemath-qinfo/blob/main/docs/validation-report.json>.

=head1 SEE ALSO

L<Math::RiceMath::Qinfo::Error>, L<Math::RiceMath::Qinfo::FFI>, L<Math::RiceMath>, L<FFI::Platypus>, L<https://github.com/ricemath/ricemath-qinfo/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report problems at L<https://github.com/ricemath/ricemath-qinfo/issues>. See the module page at L<https://metacpan.org/pod/Math::RiceMath::Qinfo>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0. See the LICENSE file in this distribution. L<https://justanyone.com>

=cut
