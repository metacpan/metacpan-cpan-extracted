package main;
use 5.020;
use strict;
use warnings;
use autodie;
use File::Spec;
use FindBin qw($Bin);
use Test2::V0;
use JSON::PP qw(decode_json);
use Math::RiceMath::Qmc;

if ( !eval { Math::RiceMath::Qmc::FFI::find_library(); 1 } ) {
    skip_all('native library required for FFI tests') if !$ENV{RICEMATH_QMC_LIB};
}

# Expected bits in DATA come from one run of the Rust core, not the C ABI.
my @cases = map { decode_json($_) } <DATA>;
my $table = Math::RiceMath::Qmc::sobol_table_init(3);
for my $case (@cases) {
    my ( $name, $args, $kind, $expected ) = @{$case};
    $args->[0] = $table if $name =~ /_with/xms;
    my $value  = Math::RiceMath::Qmc->can($name)->( @{$args} );
    my $format = $kind =~ /int/xms    ? 'Q>' : $name =~ /_f32 \z/xms ? 'f>' : 'd>';
    my @values = $kind =~ /\A vec/xms ? @{ $args->[-1] } : ($value);
    @values = map { $value->$_() } qw(num_lo num_hi den_lo den_hi) if $kind eq 'fraction';
    $format = 'Q>'                                                 if $kind eq 'fraction';
    my $actual = unpack 'H*', pack "$format*", @values;
    is( $actual, $expected, "Given valid inputs, when $name runs, then Rust bits match" );
}
for my $case (
    [ 'radical_inverse',     [ 1, 1 ],      1, 'base', 'must be at least 2' ],
    [ 'nth_prime',           [1000],        0, 'j',    'must be below MAX_DIMENSION' ],
    [ 'leaped_halton_point', [ 1, 0, [9] ], 1, 'leap', 'must be at least 1' ],
    [   'owen_sobol_point', [ 1, 7, [] ],
        2, 'out', 'the length (the dimension) must be 1 to the maximum dimension'
    ],
    [   'interlaced_sobol_point', [ 1, 0, [9] ], 1, 'alpha',
        'the interlacing factor must be 1 to 4'
    ],
    )
{
    my ( $name, $args, $position, $field, $reason ) = @{$case};
    my $error = dies { Math::RiceMath::Qmc->can($name)->( @{$args} ) };
    isa_ok( $error, ['Math::RiceMath::Qmc::Error::InvalidInput'] );
    is( [ map { $error->$_() } qw(status kind kind_name position field reason) ],
        [ 1 + 256 * ( $position + 1 ), 1, 'invalid_input', $position, $field, $reason ],
        "Given invalid input, when $name runs, then C details survive"
    );
    is( [ map { $error->$_() } qw(expected found index expected_value found_value) ],
        [ (undef) x 5 ],
        'Unset C detail fields stay undefined'
    );
}
my $out   = [9];
my $error = dies { Math::RiceMath::Qmc::sobol_points_with( $table, 1, 2, $out ) };
isa_ok( $error, ['Math::RiceMath::Qmc::Error::LengthMismatch'] );
is( [ map { $error->$_() } qw(position field reason expected found) ],
    [ 3, 'out', q{}, 6, 1 ],
    'Batch length detail'
);
is( $out, [9], 'Errors preserve the caller output' );
Math::RiceMath::Qmc::sobol_points_with( $table, 18446744073709551615, 0, [] );
pass('Given zero count at the last index, when a batch runs, then it succeeds');

for my $dim ( 0, 65 ) {
    my $failure = dies { Math::RiceMath::Qmc::sobol_table_init($dim) };
    isa_ok( $failure, ['Math::RiceMath::Qmc::Error::InvalidInput'] );
    is( [ map { $failure->$_() } qw(status position field reason) ],
        [ 257, 0, 'dim', 'must be 1 to the maximum dimension and fit the capacity' ],
        'Given an invalid table dimension, when constructed, then C details survive'
    );
}
for my $dim ( 1, 64 ) {
    my $owned = Math::RiceMath::Qmc::sobol_table_init($dim);
    for my $suffix ( q{}, '_f32' ) {
        my $cached = [ (0) x $dim ];
        my $direct = [ (0) x $dim ];
        Math::RiceMath::Qmc->can( 'sobol_point_with' . $suffix )->( $owned, 7, $cached );
        Math::RiceMath::Qmc->can( 'sobol_point' . $suffix )->( 7, $direct );
        is( $cached, $direct,
            'Given a table at either dimension boundary, when used, then direct points match' );
    }
}
my $prefix = [0];
Math::RiceMath::Qmc::sobol_point_u64_with( $table, 1, $prefix );
my $full = [ 0, 0, 0 ];
Math::RiceMath::Qmc::sobol_point_u64_with( $table, 1, $full );
is( $prefix,
    [ $full->[0] ],
    'Given a reused table, when a prefix is requested, then its first coordinate matches'
);
open my $pod, '<', File::Spec->catfile( $Bin, q{..}, 'lib', 'Math', 'RiceMath', 'Qmc.pm' );
my $text = do { local $/ = undef; <$pod> };
close $pod;

for my $name (@Math::RiceMath::Qmc::EXPORT_OK) {
    like( $text, qr/\b \Q$name\E \(/xms, "POD for $name" );
}
done_testing();
1;

__DATA__
["radical_inverse_exact", [0, 3], "fraction","0000000000000000000000000000000000000000000000010000000000000000"]
["radical_inverse_exact", [18446744073709551615, 3], "fraction","9fd42f30c8b3719f0000000000000000fa2a1cf67b5fb8630000000000000001"]
["radical_inverse", [0, 3], "float","0000000000000000"]
["radical_inverse", [18446744073709551615, 3], "float","3fd4357cd4b25591"]
["radical_inverse_f32", [0, 3], "float","00000000"]
["radical_inverse_f32", [18446744073709551615, 3], "float","3ea1abe6"]
["van_der_corput", [0], "float","0000000000000000"]
["van_der_corput", [18446744073709551615], "float","3fefffffffffffff"]
["van_der_corput_f32", [0], "float","00000000"]
["van_der_corput_f32", [18446744073709551615], "float","3f7fffff"]
["unit_from_u64", [0], "float","0000000000000000"]
["unit_from_u64", [18446744073709551615], "float","3fefffffffffffff"]
["unit_from_u64_f32", [0], "float","00000000"]
["unit_from_u64_f32", [18446744073709551615], "float","3f7fffff"]
["nth_prime", [0], "int","0000000000000002"]
["nth_prime", [999], "int","0000000000001eef"]
["halton_point", [1, [0, 0, 0]], "vecfloat","3fe00000000000003fd55555555555553fc9999999999999"]
["halton_point", [18446744073709551615, [0, 0, 0]], "vecfloat","3fefffffffffffff3fd4357cd4b255913fc3f548142c28b0"]
["halton_point_f32", [1, [0, 0, 0]], "vecfloat","3f0000003eaaaaaa3e4ccccc"]
["halton_point_f32", [18446744073709551615, [0, 0, 0]], "vecfloat","3f7fffff3ea1abe63e1faa40"]
["scrambled_radical_inverse", [0, 3, 7], "float","3fed1494ed1a1872"]
["scrambled_radical_inverse", [18446744073709551615, 3, 18446744073709551615], "float","3fd205e7c28d964f"]
["scrambled_radical_inverse_f32", [0, 3, 7], "float","3f68a4a7"]
["scrambled_radical_inverse_f32", [18446744073709551615, 3, 18446744073709551615], "float","3e902f3e"]
["scrambled_halton_point", [1, 7, [0, 0, 0]], "vecfloat","3febd637c5e2a1073feff3d9e301a1cb3fd24bc6569f7393"]
["scrambled_halton_point", [18446744073709551615, 18446744073709551615, [0, 0, 0]], "vecfloat","3fd8b2ed76e2272f3feede1f796c29e43fe699ef23d7b9bb"]
["scrambled_halton_point_f32", [1, 7, [0, 0, 0]], "vecfloat","3f5eb1be3f7f9ecf3e925e32"]
["scrambled_halton_point_f32", [18446744073709551615, 18446744073709551615, [0, 0, 0]], "vecfloat","3ec5976b3f76f0fb3f34cf79"]
["leaped_halton_point", [1, 7, [0, 0, 0]], "vecfloat","3fec0000000000003fe1c71c71c71c713fdc28f5c28f5c28"]
["leaped_halton_point", [4294967297, 7, [0, 0, 0]], "vecfloat","3fec0000001c00003fef261b5856599d3fea8e0150e42f45"]
["leaped_halton_point_f32", [1, 7, [0, 0, 0]], "vecfloat","3f6000003f0e38e33ee147ae"]
["leaped_halton_point_f32", [4294967297, 7, [0, 0, 0]], "vecfloat","3f6000003f7930da3f54700a"]
["permuted_radical_inverse", [0, 3, 7], "float","3fe7ed3f9b54b52b"]
["permuted_radical_inverse", [18446744073709551615, 3, 18446744073709551615], "float","3fe1903641fd7a26"]
["permuted_radical_inverse_f32", [0, 3, 7], "float","3f3f69fc"]
["permuted_radical_inverse_f32", [18446744073709551615, 3, 18446744073709551615], "float","3f0c81b2"]
["permuted_halton_point", [1, 7, [0, 0, 0]], "vecfloat","3fe94abb8acf5dbe3fadfb29b009cfa43feb4cbefbbcfb42"]
["permuted_halton_point", [18446744073709551615, 18446744073709551615, [0, 0, 0]], "vecfloat","3fe05518fc460f863fdbf906e06ff2233fd5323848634709"]
["permuted_halton_point_f32", [1, 7, [0, 0, 0]], "vecfloat","3f4a55dc3d6fd94d3f5a65f7"]
["permuted_halton_point_f32", [18446744073709551615, 18446744073709551615, [0, 0, 0]], "vecfloat","3f02a8c73edfc8373ea991c2"]
["owen_sobol_point", [1, 7, [0, 0, 0]], "vecfloat","3fe3473130e039053fd50c983510d7d83fc0fc9132582df1"]
["owen_sobol_point", [18446744073709551615, 18446744073709551615, [0, 0, 0]], "vecfloat","3fef97dc70979d093feead12d90a0fa03fed3aeb27a55327"]
["owen_sobol_point_f32", [1, 7, [0, 0, 0]], "vecfloat","3f1a39893ea864c13e07e489"]
["owen_sobol_point_f32", [18446744073709551615, 18446744073709551615, [0, 0, 0]], "vecfloat","3f7cbee33f7568963f69d759"]
["digital_shift_sobol_point", [1, 7, [0, 0, 0]], "vecfloat","3fddea5be9f903a03fc5155cc16021af3fd0203f12e7cd04"]
["digital_shift_sobol_point", [18446744073709551615, 18446744073709551615, [0, 0, 0]], "vecfloat","3fe5a61d4ea8607f3feb05a4ace3987a3fe92a054fd7b34e"]
["digital_shift_sobol_point_f32", [1, 7, [0, 0, 0]], "vecfloat","3eef52df3e28aae63e8101f8"]
["digital_shift_sobol_point_f32", [18446744073709551615, 18446744073709551615, [0, 0, 0]], "vecfloat","3f2d30ea3f582d253f49502a"]
["lms_sobol_point_u64", [1, 7, [0, 0, 0]], "vecint","7f79c6a6c62887e150f87195ccd6ba9906682a32a77c85a0"]
["lms_sobol_point_u64", [18446744073709551615, 18446744073709551615, [0, 0, 0]], "vecint","b64ece661b7c3be0d82d25671cc3d5f6be9dcba7d2afbcc2"]
["lms_sobol_point", [1, 7, [0, 0, 0]], "vecfloat","3fdfde71a9b18a213fd43e1c657335ae3f99a0a8ca9df216"]
["lms_sobol_point", [18446744073709551615, 18446744073709551615, [0, 0, 0]], "vecfloat","3fe6c9d9ccc36f873feb05a4ace3987a3fe7d3b974fa55f7"]
["lms_sobol_point_f32", [1, 7, [0, 0, 0]], "vecfloat","3efef38d3ea1f0e33ccd0546"]
["lms_sobol_point_f32", [18446744073709551615, 18446744073709551615, [0, 0, 0]], "vecfloat","3f364ece3f582d253f3e9dcb"]
["sobol_point_u64", [1, [0, 0, 0]], "vecint","800000000000000080000000000000008000000000000000"]
["sobol_point_u64", [18446744073709551615, [0, 0, 0]], "vecint","ffffffffffffffff00000000000000019055000055555555"]
["sobol_point", [1, [0, 0, 0]], "vecfloat","3fe00000000000003fe00000000000003fe0000000000000"]
["sobol_point", [18446744073709551615, [0, 0, 0]], "vecfloat","3fefffffffffffff3bf00000000000003fe20aa0000aaaaa"]
["sobol_point_f32", [1, [0, 0, 0]], "vecfloat","3f0000003f0000003f000000"]
["sobol_point_f32", [18446744073709551615, [0, 0, 0]], "vecfloat","3f7fffff1f8000003f105500"]
["interlaced_sobol_point_u64", [1, 2, [0, 0, 0]], "vecint","c000000000000000c000000000000000c000000000000000"]
["interlaced_sobol_point_u64", [18446744073709551615, 4, [0, 0, 0]], "vecint","b88b89898a8a8a8ae74e0008001010010f000000008aa5fc"]
["interlaced_sobol_point", [1, 2, [0, 0, 0]], "vecfloat","3fe80000000000003fe80000000000003fe8000000000000"]
["interlaced_sobol_point", [18446744073709551615, 4, [0, 0, 0]], "vecfloat","3fe71171313151513fece9c0010002023fae00000001154b"]
["interlaced_sobol_point_f32", [1, 2, [0, 0, 0]], "vecfloat","3f4000003f4000003f400000"]
["interlaced_sobol_point_f32", [18446744073709551615, 4, [0, 0, 0]], "vecfloat","3f388b893f674e003d700000"]
["sobol_point_u64_with", ["table", 1, [0, 0, 0]], "vecint","800000000000000080000000000000008000000000000000"]
["sobol_point_u64_with", ["table", 18446744073709551615, [0, 0, 0]], "vecint","ffffffffffffffff00000000000000019055000055555555"]
["sobol_point_with", ["table", 1, [0, 0, 0]], "vecfloat","3fe00000000000003fe00000000000003fe0000000000000"]
["sobol_point_with", ["table", 18446744073709551615, [0, 0, 0]], "vecfloat","3fefffffffffffff3bf00000000000003fe20aa0000aaaaa"]
["sobol_point_with_f32", ["table", 1, [0, 0, 0]], "vecfloat","3f0000003f0000003f000000"]
["sobol_point_with_f32", ["table", 18446744073709551615, [0, 0, 0]], "vecfloat","3f7fffff1f8000003f105500"]
["sobol_points_with", ["table", 1, 2, [0, 0, 0, 0, 0, 0]], "vecfloat","3fe00000000000003fe00000000000003fe00000000000003fd00000000000003fe80000000000003fd0000000000000"]
["sobol_points_with", ["table", 18446744073709551614, 2, [0, 0, 0, 0, 0, 0]], "vecfloat","3fdfffffffffffff3fe00000000000003fb05500005555553fefffffffffffff3bf00000000000003fe20aa0000aaaaa"]
["sobol_points_with_f32", ["table", 1, 2, [0, 0, 0, 0, 0, 0]], "vecfloat","3f0000003f0000003f0000003e8000003f4000003e800000"]
["sobol_points_with_f32", ["table", 18446744073709551614, 2, [0, 0, 0, 0, 0, 0]], "vecfloat","3effffff3f0000003d82a8003f7fffff1f8000003f105500"]
