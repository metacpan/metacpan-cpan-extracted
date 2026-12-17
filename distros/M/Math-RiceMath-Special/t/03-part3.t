package main;
## no critic (Subroutines::ProtectPrivateSubs) -- Test the internal discovery without loading a native library.
use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;
use FindBin                 qw($Bin);
use Math::RiceMath::Special ();

# Given no installed library outside a checkout, skip the native comparisons.
skip_all('native library not installed')
    if !$ENV{RICEMATH_SPECIAL_LIB}
    && !-e "$Bin/../../.git"
    && dies { Math::RiceMath::Special::_library_path(); };

# Given two direct Rust results per function, when Perl calls C, then both precisions keep the bits.
# DATA was emitted by one run of the Rust core functions, without the C ABI.
while ( my $line = <DATA> ) {
    my ( $name, @cases ) = split /\s+/xms, $line;
    while (@cases) {
        my ( $inputs, $f64, $f32 ) = splice @cases, 0, 3;
        my @args = split /,/xms, $inputs;
        for my $case ( [ q{}, 'd>', $f64 ], [ '_f32', 'f>', $f32 ] ) {
            my ( $suffix, $format, $bits ) = @{$case};
            my $call = Math::RiceMath::Special->can( $name . $suffix );
            ok( $call, "$name$suffix exists" );
            next if !$call;
            is( unpack( 'H*', pack $format, $call->(@args) ), $bits, "$name$suffix($inputs) bits" );
        }
    }
}

# Given invalid input in each module, when called, then the exception preserves C detail.
my @errors = (
    [ 'beta_inc', [ 2, 3, -1 ], 'x', 'must be finite and inside the domain of the function', 2 ],
    [   'beta_inc_inv', [ 2, 3, -1 ], 'p', 'must be finite and inside the domain of the function',
        2
    ],
    [ 'gamma_p',     [ 2,    -1 ], 'x', 'must be finite and at least 0',                        1 ],
    [ 'gamma_q_inv', [ 2,    -1 ], 'q', 'must be finite and inside the domain of the function', 1 ],
    [ 'polygamma',   [ 65,    1 ], 'n', 'must be at most 64',                                   0 ],
    [ 'expint_en',   [ 1001,  1 ], 'n', 'must be at most 1000',                                 0 ],
);
for my $case (@errors) {
    my ( $name, $args, $field, $reason, $position ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $call = Math::RiceMath::Special->can( $name . $suffix );
        next if !$call;
        my $error = dies { $call->( @{$args} ); };
        isa_ok( $error, ['Math::RiceMath::Special::Error::InvalidInput'] );
        is( [ map { $error->$_ } qw(status kind kind_name field reason position) ],
            [ 1 + 256 * ( $position + 1 ), 1, 'invalid_input', $field, $reason, $position ],
            "$name$suffix detail"
        );
        is( [ map { $error->$_ } qw(expected found index expected_value found_value) ],
            [ (undef) x 5 ],
            'numeric fields unset'
        );
    }
}

# Given every optional export, when imported, then its signature appears in POD.
Math::RiceMath::Special->import(@Math::RiceMath::Special::EXPORT_OK);
open my $pod_file, '<', "$Bin/../lib/Math/RiceMath/Special.pm";
my $source = do { local $/ = undef; <$pod_file> };
close $pod_file;
my ( undef, $pod ) = split /^__END__$/xms, $source, 2;
is( scalar @Math::RiceMath::Special::EXPORT_OK, 88, '88 exports' );
for my $name (@Math::RiceMath::Special::EXPORT_OK) {
    ok( __PACKAGE__->can($name), "$name imported" );
    like( $pod, qr/\b\Q$name\E\(/xms, "$name POD" );
}
done_testing;
1;
__DATA__
beta_inc 2.5,3.5,0.25 3fcac9d438759617 3e564ea5 1.5,2.5,0.75 3fee279394c827df 3f713c9d
beta_inc_c 2.5,3.5,0.25 3fe94d8af1e29a7a 3f4a6c57 1.5,2.5,0.75 3fad86c6b37d820e 3d6c3636
student_t_cdf 3.5,-0.75 3fd00414741b6b94 3e8020a2 7.5,1.25 3fec0489ef2e5800 3f60244e
f_cdf 3.5,5.5,0.75 3fdacf8537f09434 3ed67c25 5.5,3.5,1.25 3fe1d183fc0ef946 3f0e8c20
f_sf 3.5,5.5,0.75 3fe2983d6407b5e6 3f14c1ee 5.5,3.5,1.25 3fdc5cf807e20d74 3ee2e7c1
binomial_cdf 2.0,5.0,0.25 3fecb00000000000 3f658000 3.0,7.0,0.75 3fb2100000000001 3d908003
beta_inc_inv 2.5,3.5,0.25 3fd187a382fdacc6 3e8c3d1f 1.5,2.5,0.75 3fe0fb00b6b08132 3f07d807
expint_en 2,0.25 3fe0913ec416c67e 3f0489f6 3,1.25 3fb41d513fa5ff47 3da0ea86
expint_e1 0.25 3ff0b561b52b771b 3f85ab0e 1.25 3fc2bdac635911a1 3e15ed5f
gamma_p 2.5,0.25 3f8021a9afba7203 3c010d4d 3.5,1.25 3fb2a9c4498caeef 3d954e20
gamma_q 2.5,0.25 3fefbf7959411638 3f7dfbcb 3.5,1.25 3fedaac776ce6a22 3f6d563c
gamma_p_inv 2.5,0.25 3ff565962862682b 3fab2cb1 3.5,0.75 4012130500dec8bd 40909828
gamma_q_inv 2.5,0.25 400a80b2322da99e 40540592 3.5,0.75 400104f7f88695fe 400827c0
digamma 0.25 c010e8e9943cd7c3 c087474e 1.25 bfcd1d32879af860 be68e9a0
trigamma 0.25 4031328429d927c7 41899422 1.25 3ff328429d927c68 3f994216
polygamma 2,0.25 c0602a7cd8772a0e c30153e7 3,1.25 400641d4b7e1cfda 40320ea7
hurwitz_zeta 2.5,0.25 40406c794e3f2dcd 420363ca 3.5,1.25 3fe180b015fb5e99 3f0c0580
zeta 0.25 bfea06606f249252 bf5032ff 2.5 3ff576bb579e4b7d 3fabb5db
zetac 0.25 bffd033037924929 bfe81980 2.5 3fd5daed5e792dec 3eaed76a
dilog -0.25 bfce31fb1fd6eeea be718fd8 0.75 3fef4f9f0b58b974 3f7a7cf8
dirichlet_eta 0.25 3fe1be5c5491748b 3f0df2e0 2.5 3febc019fb4cde82 3f5e00d0
