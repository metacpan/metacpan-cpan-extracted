package main;
use strict;
use warnings;
use Carp        qw(croak);
use Digest::SHA qw(sha256_hex);
use POSIX       qw(nan);
use FindBin     qw($Bin);
use Test2::V0;
use lib "$Bin/../lib";

BEGIN {
    my $native = eval {
        require Math::RiceMath::Unitary::FFI;
        Math::RiceMath::Unitary::FFI::find_library();
        1;
    };
    if ( !$native ) {
        my ($why) = split /\n/x, "$@";
        plan( skip_all => "needs FFI::Platypus and the native library: $why" );
    }
}
use Math::RiceMath::Unitary ();

# Given two inputs and both precisions, calls must reproduce one direct Rust-core run.
# Digests below cover every result scalar; f32 values are packed as f, not d.
my %expected = qw(
    unitarity_defect 7c3e269cdbc51e682120e048af536adaa7e84b52cd6b7d6c8b8d270e24a55b62
    trace_overlap 8d3074db027d340200e38f23d012f335322dd96edea61d890e3b534a3586a55f
    frobenius_distance 10b98a29b85fde2929158fa312af50c369f602125a58d81384b5fe2677e7f68f
    phase_invariant_distance 10b98a29b85fde2929158fa312af50c369f602125a58d81384b5fe2677e7f68f
    diamond_distance_from_phases 47eef534eea01aa6596fc3ef888f8da2438e7ea433cb226b369a3718f3d5b55f
    diamond_distance_one_qubit d6430279df13e41e65f9a91392c83cedc1cb4cc6da191a33aba9e62b6c6bd00d
    canonical_overlap 6bcdddec504c9d308c7d3dc994db22f2aa10a55c72d639e0ad337cbea77b51d7
    canonical_process_fidelity 68b2719e74d30c6f8b9d533f676ecd5747d4b0c114db3a0bc8ef0d22e20d12f3
    canonical_average_gate_infidelity bd35ad3c2e838a6f6545436d79f91ac212945eee945b7e2bddac3eac097bc352
    process_fidelity 9dfab77bcede890091525b014653be6b2328605ad95a49c585c2dda6ccfc2753
    average_gate_fidelity 38b1a159afcd9fb62a029302717ea2e5de4ce7df5323025a18d8aa689fad16e6
    average_gate_infidelity 66a02b12c2bfe1a20bb9d9a0500d0c53d7d0097be51560cc9dfca25a78b78188
    special_unitary 5b08eaee43baaf8ca4f7196ad055ee204e2ea4f3947733381125b8913af5c8d0
    magic_basis 8f4cec19adfa98bae4d17b36ef7e50b3041f450060bea48fe11a821956ab6b14
    from_magic_basis e10a3e8cdca085ff0ed818e86cdb4b2d58e2d7129d6e0effdefd24d5d4d149d3
    symmetric_unitary_eigen f2157eb30bc619f2a1c2c0e23c1747836724627587a7a144187850353a8326c8
    kak_decompose b4d36eb90c2e8530f46fb5538a82b68b478542539cb5aa8fa645fe83e98dce2d
    three_cnot_angles 9ba6375f3f641296a1b3f8ba1fc8024d18533a01e0b7f9369043648739f4a802
    three_cnot_circuit 6abc36cf9a82f8bc63ab1bb94d18e891960c2c15fc77a04ace3896c95af65e40
    synthesize aa552ec7382bbc6a4c64daad7bcbd9c9ea886dd7a336f78ff878841ef40c615f
    weyl_coordinates 3ad097c83ac5de3f245dcdc55480822f6d4a9f93602edd7274e5bacf27c059b9
    mirror_weyl_coordinates 5b1957708ff1c0bb039ee840565bd689310e11222279a73bfd50accd514dc11d
    mirror_from_weyl 5b1957708ff1c0bb039ee840565bd689310e11222279a73bfd50accd514dc11d
    cnot_count_from_weyl 9d908ecfb6b256def8b49a7c504e6c889c4b0e41fe6ce3e01863dd7b61a20aa0
    cnot_count 9d908ecfb6b256def8b49a7c504e6c889c4b0e41fe6ce3e01863dd7b61a20aa0
    is_perfect_entangler 9d908ecfb6b256def8b49a7c504e6c889c4b0e41fe6ce3e01863dd7b61a20aa0
);

sub invoke {
    my ( $name, @args ) = @_;
    return Math::RiceMath::Unitary->can($name)->(@args);
}

sub arguments {
    my ( $name, $suffix, $t ) = @_;
    my $u = invoke( 'rx' . $suffix, $t );
    my $v = invoke( 'ry' . $suffix, $t );
    my $c = [ $t, $t / 2, $t / 4 ];
    return ( [ $t, -$t ] )         if $name eq 'diamond_distance_from_phases';
    return ( $u, $v )              if $name eq 'diamond_distance_one_qubit';
    return ( $c, [ 0, 0, 0 ] )     if $name =~ m{\Acanonical_}x;
    return ( $c, $t )              if $name eq 'cnot_count_from_weyl';
    return ($c)                    if $name =~ m{\A(?:three_cnot_|mirror_from|is_perfect)}x;
    return ( 2, $u->{m} )          if $name eq 'unitarity_defect';
    return ( 2, $u->{m}, $v->{m} ) if $name =~ m{(?:overlap|distance|fidelity)\z}x;
    my $w = invoke( 'canonical_gate' . $suffix, @{$c} );
    return ( $w, $t )                           if $name eq 'cnot_count';
    return ( invoke( 'cphase' . $suffix, $t ) ) if $name eq 'special_unitary';
    return ($w);
}

sub flatten {
    my ($value) = @_;
    return map { flatten($_) } @{$value} if ref($value) eq 'ARRAY';
    if ( ref($value) eq 'HASH' ) {
        my @keys
            = exists $value->{x}      ? qw(x g)
            : exists $value->{a0}     ? qw(phase a0 a1 c b0 b1)
            : exists $value->{phases} ? qw(phases o)
            : exists $value->{re}     ? qw(re im)
            :                           ('m');
        return map { flatten( $value->{$_} ) } @keys;
    }
    return $value;
}
for my $name ( sort keys %expected ) {
    my $bytes = q{};
    for my $suffix ( q{}, '_f32' ) {
        for my $t ( 0.125, 0.5 ) {
            $bytes .= pack(
                $suffix ? 'f<*' : 'd<*',
                flatten( invoke( $name . $suffix, arguments( $name, $suffix, $t ) ) )
            );
        }
    }
    is( sha256_hex($bytes), $expected{$name}, "$name Rust bits" );
}

# Given invalid inputs in each module, calls preserve the C class and detail fields.
for my $suffix ( q{}, '_f32' ) {
    for my $case (
        [ 'unitarity_defect',             [ 0, [] ],                         'd',      0 ],
        [ 'diamond_distance_from_phases', [ [ nan(0) ] ],                    'phases', 0 ],
        [ 'canonical_overlap',            [ [ nan(0), 0, 0 ], [ 0, 0, 0 ] ], 'c',      0 ],
        [ 'special_unitary',              [ { m => [ (0) x 32 ] } ],         'u',      0 ],
        [ 'symmetric_unitary_eigen',      [ { m => [ (0) x 32 ] } ],         'm',      0 ],
        [ 'kak_decompose',                [ { m => [ (0) x 32 ] } ],         'u',      0 ],
        [ 'cnot_count_from_weyl',         [ [ 0, 0, 0 ], -1 ],               'tol',    1 ],
        )
    {
        my ( $name, $args, $field, $position ) = @{$case};
        my $error = dies { invoke( $name . $suffix, @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::Unitary::Error::InvalidInput'] );
        is( [ $error->status, $error->kind,   $error->kind_name, $error->position, $error->field ],
            [ 1 + 256 * ( $position + 1 ), 1, 'invalid_input',   $position,        $field ],
            "$name detail"
        );
        ok( length( $error->reason ), 'C reason preserved' );
        is( [ map { $error->$_() } qw(expected found index expected_value found_value) ],
            [ (undef) x 5 ],
            'unset numeric fields'
        );
    }
    for my $phases ( [], [ (0) x 17 ] ) {
        isa_ok( dies { invoke( 'diamond_distance_from_phases' . $suffix, $phases ) },
            ['Math::RiceMath::Unitary::Error::InvalidInput'] );
    }
    ok( dies { invoke( 'trace_overlap' . $suffix, 2, [1], [] ) }, 'odd complex slice rejected' );
    my $error = dies { invoke( 'process_fidelity' . $suffix, 2, [ 1, 0 ], [ 1, 0 ] ) };
    is( $error->field, 'u', 'short slice reaches C dimension validation' );
}
open my $pod, '<', "$Bin/../lib/Math/RiceMath/Unitary.pm" or croak "POD: $!";
my $text = do { local $/ = undef; <$pod> };
$text = ( split /__END__/x, $text, 2 )[1];
close $pod or croak "POD close: $!";
for my $name (@Math::RiceMath::Unitary::EXPORT_OK) {
    like( $text, qr/\b\Q$name\E\b/x, "$name has POD" );
}
done_testing;
1;
