package main;
use 5.020;
use strict;
use warnings;
use autodie;
use Cwd     qw(getcwd);
use English qw(-no_match_vars);
use Test2::V0;
use Math::RiceMath::HtHx ();
use File::Spec;
use FindBin qw($RealBin);

if ( !-e File::Spec->catfile( $RealBin, '..', '..', '.git' ) ) {
    my $path = eval { Math::RiceMath::HtHx::find_library() };
    plan skip_all => 'native library required' if !defined $path;
}

# Given two valid inputs per function, when either precision runs, then its
# bits match a single run of the corresponding Rust core (2026-12-03).
# These binding expectations were printed by Rust to_bits, not oracle fixtures.
my @cases = (
    [ "crossflow_cmax_mixed_effectiveness", [ 1.0, 0.5 ],  ["3fe157cf5ac78303"], ["3f0abe7b"], ],
    [ "crossflow_cmax_mixed_effectiveness", [ 2.0, 0.75 ], ["3fe45bf7794f037b"], ["3f22dfbc"], ],
    [ "crossflow_cmin_mixed_effectiveness", [ 1.0, 0.5 ],  ["3fe16eb44ee4d214"], ["3f0b75a2"], ],
    [ "crossflow_cmin_mixed_effectiveness", [ 2.0, 0.75 ], ["3fe4a463b5426636"], ["3f25231e"], ],
    [ "crossflow_both_mixed_effectiveness", [ 1.0, 0.5 ],  ["3fe1459923fe67eb"], ["3f0a2cc9"], ],
    [ "crossflow_both_mixed_effectiveness", [ 2.0, 0.75 ], ["3fe3bac595bbb548"], ["3f1dd62c"], ],
    [ "crossflow_cmax_mixed_ntu",           [ 0.2, 0.5 ],  ["3fce4a12037129c3"], ["3e725090"], ],
    [ "crossflow_cmax_mixed_ntu",           [ 0.4, 0.75 ], ["3fe4a76b1f326921"], ["3f253b5a"], ],
    [ "crossflow_cmin_mixed_ntu",           [ 0.2, 0.5 ],  ["3fce49006fb1a69b"], ["3e724804"], ],
    [ "crossflow_cmin_mixed_ntu",           [ 0.4, 0.75 ], ["3fe49c842c6d2a65"], ["3f24e421"], ],
    [   "crossflow_both_mixed_peak",                [0.5],
        [ "4010693b303e9a71", "3fe7c27100737138" ], [ "408349da", "3f3e1388" ],
    ],
    [   "crossflow_both_mixed_peak",                [0.75],
        [ "400b6bfe94d5c7b6", "3fe497d7022617ea" ], [ "405b5ff4", "3f24beb8" ],
    ],
    [ "crossflow_both_mixed_ntu",        [ 0.2, 0.5 ],        ["3fce4b10f8ac78cc"], ["3e725888"], ],
    [ "crossflow_both_mixed_ntu",        [ 0.4, 0.75 ],       ["3fe4c4080fe33dae"], ["3f262040"], ],
    [ "crossflow_unmixed_effectiveness", [ 1.0, 0.5 ],        ["3fe18509666d2eda"], ["3f0c284b"], ],
    [ "crossflow_unmixed_effectiveness", [ 2.0, 0.75 ],       ["3fe5797d602bd932"], ["3f2bcbeb"], ],
    [ "crossflow_unmixed_effectiveness_approx", [ 1.0, 0.5 ], ["3fe16eb44ee4d214"], ["3f0b75a2"], ],
    [   "crossflow_unmixed_effectiveness_approx", [ 2.0, 0.75 ], ["3fe59b4c0ea1b89c"], ["3f2cda60"],
    ],
    [ "crossflow_unmixed_ntu",        [ 0.2, 0.5 ],  ["3fce47efcc8a3b22"], ["3e723f7f"], ],
    [ "crossflow_unmixed_ntu",        [ 0.4, 0.75 ], ["3fe47d24c2d0b4b6"], ["3f23e926"], ],
    [ "counterflow_ntu",              [ 0.2, 0.5 ],  ["3fce27076e2af2e6"], ["3e71383b"], ],
    [ "counterflow_ntu",              [ 0.4, 0.75 ], ["3fe3bb35a041d2aa"], ["3f1dd9ac"], ],
    [ "parallel_flow_ntu",            [ 0.2, 0.5 ],  ["3fce6faedbd6ff15"], ["3e737d78"], ],
    [ "parallel_flow_ntu",            [ 0.4, 0.75 ], ["3fe603f7fc4675de"], ["3f301fc0"], ],
    [ "phase_change_ntu",             [0.2],            ["3fcc8ff7c79a9a22"], ["3e647fbf"], ],
    [ "phase_change_ntu",             [0.4],            ["3fe058aefa811452"], ["3f02c578"], ],
    [ "shell_tube_correction_factor", [ 0.2, 0.5, 1 ],  ["3fefd9f33d30934b"], ["3f7ecf9b"], ],
    [ "shell_tube_correction_factor", [ 0.4, 0.75, 2 ], ["3fef9db250af4772"], ["3f7ced92"], ],
    [ "shell_tube_max_p",             [ 0.5, 1 ],       ["3fe8722191a02d61"], ["3f43910d"], ],
    [ "shell_tube_max_p",             [ 0.75, 2 ],      ["3feaaaaaaaaaaaab"], ["3f555556"], ],
    [ "correction_factor",            [ 1, 0.2, 0.5 ],  ["3fefb39cfae31414"], ["3f7d9ce6"], ],
    [ "correction_factor", [ [ 2, 2 ], 0.4, 0.75 ],     ["3fef9db250af4772"], ["3f7ced92"], ],
);
for my $case (@cases) {
    my ( $name, $args, @expected ) = @{$case};
    for my $narrow ( 0, 1 ) {
        my $public = $name . ( $narrow ? '_f32' : q{} );
        my $result = Math::RiceMath::HtHx->can($public)->( @{$args} );
        my @values = ref $result ? @{$result}{qw(ntu effectiveness)} : ($result);
        is( [ map { unpack 'H*', pack( $narrow ? 'f>' : 'd>', $_ ) } @values ],
            $expected[$narrow], "$public Rust bits" );
    }
}

# Given invalid arguments in each module, when called, then the exact C detail survives.
for my $case (
    [ 'crossflow_cmax_mixed_effectiveness', [ -1, 0.5 ], 'ntu', 'must be finite and at least 0' ],
    [   'crossflow_unmixed_effectiveness', [ 1, 2 ],
        'cr',                              'must be finite, at least 0 and at most 1'
    ],
    [   'crossflow_unmixed_ntu', [ -1, 0.5 ],
        'effectiveness',         'must be finite, at least 0 and at most 1'
    ],
    [ 'counterflow_ntu', [ -1, 0.5 ], 'effectiveness', 'must be finite, at least 0 and at most 1' ],
    [ 'shell_tube_correction_factor', [ 0.2, 0.5, 0 ], 'shell_passes', 'must be at least 1' ],
    )
{
    my ( $name, $args, $field, $reason ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $error = dies { Math::RiceMath::HtHx->can( $name . $suffix )->( @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::HtHx::Error::InvalidInput'] );
        my $position = $field eq 'cr' ? 1 : $field eq 'shell_passes' ? 2 : 0;
        is( [   $error->status, $error->kind,   $error->kind_name, $error->position,
                $error->field,  $error->reason, $error->expected
            ],
            [ 1 + 256 * ( $position + 1 ), 1, 'invalid_input', $position, $field, $reason, undef ],
            "$name detail"
        );
        like( "$error", qr/\Q$reason\E/x, 'stringified reason' );
    }
}
my $error = dies { Math::RiceMath::HtHx::phase_change_ntu(1) };
isa_ok( $error, ['Math::RiceMath::HtHx::Error::NoValue'] );
is( $error->position,                          undef, 'unnamed error' );
is( Math::RiceMath::HtHx::phase_change_ntu(0), 0,     'success after error' );
{
    local $ENV{RICEMATH_HT_HX_LIB} = '/nonexistent/ricemath-library';
    my $missing = dies { Math::RiceMath::HtHx::FFI::load() };
    isa_ok( $missing, ['Math::RiceMath::HtHx::Error::LibraryNotFound'] );
    like( "$missing", qr/RICEMATH_HT_HX_LIB=.*platform[ ]library=/x, 'lookup diagnostics' );
}
SKIP: {
    skip 'repository fallback requires checkout', 2
        if !-e File::Spec->catfile( $RealBin, '..', '..', '.git' );
    local $ENV{RICEMATH_HT_HX_LIB} = undef;
    delete $ENV{RICEMATH_HT_HX_LIB};
    my $directory = getcwd();
    chdir '/tmp';
    ok( Math::RiceMath::HtHx::FFI::load(), 'default library loads' );
    my $relative_lib = File::Spec->abs2rel( File::Spec->catdir( $RealBin, '..', 'lib' ) );
    is( system(
            $EXECUTABLE_NAME, '-I', $relative_lib, '-MMath::RiceMath::HtHx', '-e',
            'chdir q{/} or die q{chdir failed}; Math::RiceMath::HtHx::FFI::load();'
        ),
        0,
        'relative module path survives a later chdir'
    );
    chdir $directory;
}
for my $kind ( 1 .. 6 ) {
    my @numbers = qw(expected found index expected_value found_value);
    my $detail  = Math::RiceMath::HtHx::FFI::Detail->new(
        code => $kind,
        set  => 21,
        map { $_ => 7 } @numbers
    );
    my $typed   = Math::RiceMath::HtHx::Error->from_detail($detail);
    my @classes = qw(InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
    isa_ok( $typed, [ 'Math::RiceMath::HtHx::Error::' . $classes[ $kind - 1 ] ] );
    is( [   $typed->expected,       $typed->found, $typed->index,
            $typed->expected_value, $typed->found_value
        ],
        [ 7, undef, 7, undef, 7 ],
        'only set numeric fields are exposed'
    );
}

# Given optional exports, when their documentation is read, then every name occurs.
open my $module_file, '<', $INC{'Math/RiceMath/HtHx.pm'};
my $pod = do { local $INPUT_RECORD_SEPARATOR = undef; <$module_file> };
close $module_file;
is( scalar @Math::RiceMath::HtHx::EXPORT_OK, 74, 'all precision variants exported' );
for my $name (@Math::RiceMath::HtHx::EXPORT_OK) {
    like( $pod, qr/^=item .*\b\Q$name\E\b/mx, "$name has POD" );
}
is( Math::RiceMath::HtHx::FFI::load()->sizeof('record(Math::RiceMath::HtHx::FFI::Detail)'),
    208, 'C detail size' );
done_testing;
1;
