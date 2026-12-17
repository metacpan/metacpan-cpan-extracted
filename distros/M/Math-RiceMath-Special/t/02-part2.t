package main;
## no critic (Subroutines::ProtectPrivateSubs) -- Test the internal discovery without loading a native library.
use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;
use POSIX                   qw(HUGE_VAL);
use FindBin                 qw($Bin);
use Math::RiceMath::Special ();

# Given no installed library outside a checkout, skip the native comparisons.
skip_all('native library not installed')
    if !$ENV{RICEMATH_SPECIAL_LIB}
    && !-e "$Bin/../../.git"
    && dies { Math::RiceMath::Special::_library_path(); };

# Given direct Rust core results, when bound through Perl, then both precisions keep the bits.
# Expected bits below were written by one run of the Rust functions, without the C ABI.
while ( my $line = <DATA> ) {
    my ( $name, @cases ) = split /\s+/xms, $line;
    while (@cases) {
        my ( $inputs, $f64, $f32 ) = splice @cases, 0, 3;
        my @args = split /,/xms, $inputs;
        for my $case ( [ q{}, 'd>', $f64 ], [ '_f32', 'f>', $f32 ] ) {
            my ( $suffix, $format, $bits ) = @{$case};
            my $call = Math::RiceMath::Special->can( $name . $suffix );
            is( unpack( 'H*', pack $format, $call->(@args) ), $bits, "$name$suffix($inputs) bits" );
        }
    }
}

# Given an invalid input per module, when called, then the exception keeps C detail fields.
for my $name (qw(erf erfcx erf_inv gamma beta gamma_ratio)) {
    for my $suffix ( q{}, '_f32' ) {
        my @args  = $name eq 'beta' || $name eq 'gamma_ratio' ? ( 1, HUGE_VAL() ) : ( HUGE_VAL() );
        my $call  = Math::RiceMath::Special->can( $name . $suffix );
        my $error = dies { $call->(@args); };
        isa_ok( $error, ['Math::RiceMath::Special::Error::InvalidInput'] );
        is( [ map { $error->$_ } qw(status kind kind_name field reason position) ],
            [   @args == 2 ? 513 : 257,
                1,
                'invalid_input',
                @args == 2           ? 'b' : $name eq 'erf_inv' ? 'p' : 'x',
                @args == 2           ? 'must be finite and greater than 0'
                : $name eq 'erf_inv' ? 'must be finite and inside the domain of the function'
                : 'must be finite',
                @args - 1
            ],
            "$name$suffix detail"
        );
        is( [ map { $error->$_ } qw(expected found index expected_value found_value) ],
            [ (undef) x 5 ],
            'unset numeric fields'
        );
        like( "$error", qr/must \s be \s finite/xms, 'stringifies to message' );
        ok( lives { Math::RiceMath::Special::erf(0.5); }, 'next call succeeds' );
    }
}
my $pole = dies { Math::RiceMath::Special::gamma(0); };
isa_ok( $pole, ['Math::RiceMath::Special::Error::NoValue'] );
is( $pole->position, undef, 'unnamed error has no position' );

# Given every error kind and set bits, when expanded, then class and optional numbers match.
my @classes = qw(InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
for my $kind ( 1 .. 6 ) {
    my $detail = Math::RiceMath::Special::FFI::Detail->new(
        code           => $kind,
        set            => 31,
        expected       => 11,
        found          => 12,
        index          => 13,
        expected_value => 1.25,
        found_value    => 2.5,
        field          => 'x',
        reason         => 'reason'
    );
    my $error = Math::RiceMath::Special::Error->from_detail($detail);
    isa_ok( $error, [ 'Math::RiceMath::Special::Error::' . $classes[ $kind - 1 ] ] );
    is( [ map { $error->$_ } qw(expected found index expected_value found_value) ],
        [ 11, 12, 13, 1.25, 2.5 ],
        'set numeric fields'
    );
}

# Given optional exports, when imported and checked against POD, then every name exists.
Math::RiceMath::Special->import(@Math::RiceMath::Special::EXPORT_OK);
open my $pod_file, '<', "$Bin/../lib/Math/RiceMath/Special.pm";
my $pod = do { local $/ = undef; <$pod_file> };
close $pod_file;
is( scalar @Math::RiceMath::Special::EXPORT_OK, 88, '88 exports' );
for my $name (@Math::RiceMath::Special::EXPORT_OK) {
    ok( __PACKAGE__->can($name), "$name imported" );
    like( $pod, qr/\b\Q$name\E\(/xms, "$name POD" );
}

sub check_fresh_loader {

    # Given a fresh process, when loading a missing override or fallback, then lookup is observable.
    for my $missing ( -e "$Bin/../../.git" ? ( 0, 1 ) : (1) ) {
        local $ENV{RICEMATH_SPECIAL_LIB} = $missing ? "$Bin/missing-library" : undef;
        delete $ENV{RICEMATH_SPECIAL_LIB} if !$missing;
        open my $child, '-|', $^X, "-I$Bin/../lib", '-e',
            'eval { require Math::RiceMath::Special; Math::RiceMath::Special::erf(0) }; print $@ ? ref($@) . ":" . $@ : 0;';
        my $message = do { local $/ = undef; <$child> };
        close $child;
        if ($missing) {
            like( $message, qr/LibraryNotFound:.*missing-library/xms, 'missing library exception' );
        }
        else { is( $message, '0', 'repository fallback loads' ); }
    }
    return;
}
check_fresh_loader();
done_testing;
1;
__DATA__
erf 0.25 3fd1af54e232d608 3e8d7aa8 0.75 3fe6c1c9759d0e5e 3f360e4c
erfc 0.25 3fe728558ee694fc 3f3942ac 0.75 3fd27c6d14c5e344 3e93e368
erfcx 0.25 3fe8a6adcda2ea93 3f45356e 0.75 3fe038d54ea3d836 3f01c6aa
dawson 0.25 3fceb30cb9e6bd00 3e759868 0.75 3fe0bc85459b4d00 3f05e42b
erfi 0.25 3fd26ff6476217d0 3e937fb3 0.75 3ff092763af24a5a 3f8493b3
ln_erfc 0.25 bfd4b2d400e78b1a bea596a1 0.75 bff3deb034696c3c bf9ef582
normal_cdf 0.25 3fe3289a2b16ed6c 3f1944d1 0.75 3fe8bf77fea5316c 3f45fbc0
ln_normal_cdf 0.25 bfe06a5d946812da bf0352ec 0.75 bfd0729814d5233f be8394bf
erf_inv 0.25 3fccd70681d5ff6e 3e66b833 0.75 3fea07890f6b2b9e 3f503c47
erfc_inv 0.25 3fea07890f6b2b9e 3f503c47 0.75 3fccd70681d5ff6e 3e66b833
normal_quantile 0.25 bfe5956b87528a4a bf2cab5b 0.75 3fe5956b87528a4a 3f2cab5b
normal_quantile_upper 0.25 3fe5956b87528a4a 3f2cab5b 0.75 bfe5956b87528a4a bf2cab5b
ln_normal_quantile -0.25 3fe894ae0a68b600 3f44a56f -2.5 bff64248e92491a3 bfb21245
gamma 0.25 400d013fc47eeeeb 406809fe 0.75 3ff39b4e8b50f62b 3f9cda74
ln_gamma 0.25 3ff49bbd81c16efc 3fa4ddec 0.75 3fca051c372609ee 3e5028e2
gamma_sign 0.25 3ff0000000000000 3f800000 0.75 3ff0000000000000 3f800000
beta 2.5,1.5 3fc921fb54442d19 3e490fda 5.0,2.0 3fa1111111111111 3d088889
ln_beta 2.5,1.5 bffa0bb5b50cd221 bfd05dae 5.0,2.0 c00b35a6f90bd69b c059ad38
gamma_ratio 2.5,1.5 3ff8000000000000 3fc00000 5.0,2.0 4038000000000000 41c00000
pochhammer 2.5,1.5 40120dd750429b6e 40906ebb 5.0,2.0 403dfffffffffffd 41f00002
binomial 2.5,1.5 4004000000000000 40200000 5.0,2.0 4024000000000000 41200000
ln_binomial 2.5,1.5 3fed5240f0e0e078 3f6a9208 5.0,2.0 40026bb1bbb55515 40135d8e
ln_pochhammer 2.5,1.5 3ff81cfc5a03860a 3fc0e7e4 5.0,2.0 400b35a6f90bd69a 4059ad39
