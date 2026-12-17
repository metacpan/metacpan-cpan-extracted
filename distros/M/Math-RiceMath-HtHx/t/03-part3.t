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
    [ "log_mean_temperature_difference", [ 60.0, 60.0 ], ["404e000000000000"], ["42700000"] ],
    [ "log_mean_temperature_difference", [ 80.0, 40.0 ], ["404cda993e7663be"], ["4266d4ca"] ],
    [ "counterflow_lmtd",   [ 100.0, 80.0, 20.0, 40.0 ], ["404e000000000000"], ["42700000"] ],
    [ "counterflow_lmtd",   [ 120.0, 85.0, 15.0, 45.0 ], ["40521e290bc84e89"], ["4290f148"] ],
    [ "parallel_flow_lmtd", [ 100.0, 80.0, 20.0, 40.0 ], ["404cda993e7663be"], ["4266d4ca"] ],
    [ "parallel_flow_lmtd", [ 120.0, 85.0, 15.0, 45.0 ], ["4050d684fc7e69e5"], ["4286b428"] ],
    [   "p_and_r",
        [ 20.0,               40.0, 100.0, 80.0 ],
        [ "3fd0000000000000", "3ff0000000000000" ],
        [ "3e800000",         "3f800000" ]
    ],
    [   "p_and_r",
        [ 15.0,               45.0, 120.0, 85.0 ],
        [ "3fd2492492492492", "3ff2aaaaaaaaaaab" ],
        [ "3e924925",         "3f955555" ]
    ],
    [   "mean_temperature_difference", [ 0, 100.0, 80.0, 20.0, 40.0 ],
        ["404e000000000000"],          ["42700000"]
    ],
    [   "mean_temperature_difference", [ [ 2, 2 ], 120.0, 85.0, 15.0, 45.0 ],
        ["4051f742d69c2dc6"],          ["428fba16"]
    ],
    [   "ua_from_temperatures", [ 0, 100.0, 80.0, 20.0, 40.0, 120.0 ],
        ["4000000000000000"],   ["40000000"]
    ],
    [   "ua_from_temperatures", [ [ 2, 2 ], 120.0, 85.0, 15.0, 45.0, 200.0 ],
        ["400643b2bb3d91c3"],   ["40321d97"]
    ],
    [ "shell_tube_effectiveness",         [ 1.0, 0.5,  1 ], ["3fe1472f51e95a36"], ["3f0a397a"] ],
    [ "shell_tube_effectiveness",         [ 2.0, 0.75, 2 ], ["3fe623a0ac3626cb"], ["3f311d06"] ],
    [ "shell_tube_ntu",                   [ 0.2, 0.5,  1 ], ["3fce4b0ca1bb16af"], ["3e725866"] ],
    [ "shell_tube_ntu",                   [ 0.4, 0.75, 2 ], ["3fe3f88f52b1a205"], ["3f1fc47a"] ],
    [ "series_counterflow_effectiveness", [ 0.2, 0.5,  2 ], ["3fd6343eb1a1f58d"], ["3eb1a1f6"] ],
    [ "series_counterflow_effectiveness", [ 0.4, 1.0,  3 ], ["3fe5555555555555"], ["3f2aaaaa"] ],
    [   "series_counterflow_unit_effectiveness", [ 0.2, 0.5, 2 ], ["3fbbb29d4129d3aa"], ["3ddd94e9"]
    ],
    [   "series_counterflow_unit_effectiveness", [ 0.4, 1.0, 3 ], ["3fc745d1745d1746"], ["3e3a2e8c"]
    ],
    [ "series_parallel_effectiveness",      [ 0.2, 0.5, 2 ], ["3fd5c28f5c28f5c4"], ["3eae147c"] ],
    [ "series_parallel_effectiveness",      [ 0.4, 1.0, 3 ], ["3fdfbe76c8b43958"], ["3efdf3b6"] ],
    [ "series_parallel_unit_effectiveness", [ 0.2, 0.5, 2 ], ["3fbbe06ead719ad8"], ["3ddf0377"] ],
    [ "series_parallel_unit_effectiveness", [ 0.4, 1.0, 3 ], ["3fca92942412956d"], ["3e5494a1"] ],
    [ "counterflow_effectiveness",          [ 0.0, 1.0 ],    ["0000000000000000"], ["00000000"] ],
    [ "counterflow_effectiveness",          [ 2.0, 0.75 ],   ["3fe71934eb09afba"], ["3f38c9a7"] ],
    [ "parallel_flow_effectiveness",        [ 0.0, 1.0 ],    ["0000000000000000"], ["00000000"] ],
    [ "parallel_flow_effectiveness",        [ 2.0, 0.75 ],   ["3fe1bbc8dafbe927"], ["3f0dde47"] ],
    [ "phase_change_effectiveness",         [0.0],           ["0000000000000000"], ["00000000"] ],
    [ "phase_change_effectiveness",         [2.0],           ["3febab5557101f8d"], ["3f5d5aab"] ],
    [   "counterflow_temperatures_at",
        [ 100.0,              20.0, 2.0, 4.0, 3.0, 0.0 ],
        [ "4059000000000000", "4047d0d240139384" ],
        [ "42c80000",         "423e8692" ]
    ],
    [   "counterflow_temperatures_at",
        [ 120.0,              15.0, 4.0, 2.0, 5.0, 1.0 ],
        [ "405311cef7da3e32", "402e000000000000" ],
        [ "42988e78",         "41700000" ]
    ],
    [   "parallel_flow_temperatures_at",
        [ 100.0,              20.0, 2.0, 4.0, 3.0, 0.0 ],
        [ "4059000000000000", "4034000000000000" ],
        [ "42c80000",         "41a00000" ]
    ],
    [   "parallel_flow_temperatures_at",
        [ 120.0,              15.0, 4.0, 2.0, 5.0, 1.0 ],
        [ "405574ae04249ced", "4054d6a3f7b6c626" ],
        [ "42aba570",         "42a6b51f" ]
    ],
    [ "effectiveness", [ 0,        1.0, 0.5 ],  ["3fe2124bc85b77f1"], ["3f10925e"] ],
    [ "effectiveness", [ [ 2, 2 ], 2.0, 0.75 ], ["3fe623a0ac3626cb"], ["3f311d06"] ],
    [   "rate",
        [ 0,                  100.0,              20.0, 2.0, 4.0, 3.0 ],
        [ "405ba1a480272707", "40465e5b7fd8d8f9", "4047d0d240139384" ],
        [ "42dd0d24",         "4232f2dc",         "423e8692" ]
    ],
    [   "rate",
        [ [ 2, 2 ],           120.0,              15.0, 4.0, 2.0, 5.0 ],
        [ "40650db5abb551fd", "405379252a255702", "4058cdb5abb551fd" ],
        [ "43286dad",         "429bc92a",         "42c66dad" ]
    ],
    [ "ntu",     [ 0, 0.2, 0.5 ],                           ["3fce27076e2af2e6"], ["3e71383b"] ],
    [ "ntu",     [ [ 2, 2 ], 0.4, 0.75 ],                   ["3fe3f88f52b1a205"], ["3f1fc47a"] ],
    [ "size_ua", [ 0, 100.0, 20.0, 2.0, 4.0, 50.0 ],        ["3fea36b40c5bec86"], ["3f51b5a1"] ],
    [ "size_ua", [ [ 2, 2 ], 120.0, 15.0, 4.0, 2.0, 80.0 ], ["3ff145e8976012b7"], ["3f8a2f45"] ],
);
for my $case (@cases) {
    my ( $name, $args, @expected ) = @{$case};
    for my $narrow ( 0, 1 ) {
        my $public = $name . ( $narrow ? '_f32' : q{} );
        my $result = Math::RiceMath::HtHx->can($public)->( @{$args} );
        my @values
            = ref $result eq 'ARRAY' ? @{$result}
            : ref $result eq 'HASH'  ? @{$result}{qw(duty t_hot_out t_cold_out)}
            :                          ($result);
        is( [ map { unpack 'H*', pack( $narrow ? 'f>' : 'd>', $_ ) } @values ],
            $expected[$narrow], "$public Rust bits" );
    }
}

# Given invalid inputs, when each module runs, then typed C details survive.
for my $case (
    [ 'log_mean_temperature_difference',  [ -1, 2 ], 'dt_a', 'must be finite and greater than 0' ],
    [ 'series_counterflow_effectiveness', [ 0.2, 0.5, 0 ],         'units', 'must be at least 1' ],
    [ 'counterflow_temperatures_at',      [ 100, 20, 2, 4, 3, 2 ], 'z',     'must be in [0, 1]' ],
    [ 'ntu',                              [ 9, 0.2, 0.5 ], 'arrangement', 'must be a code 0 to 6' ],
    )
{
    my ( $name, $args, $field, $reason ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $error = dies { Math::RiceMath::HtHx->can( $name . $suffix )->( @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::HtHx::Error::InvalidInput'] );
        my $position = $field eq 'z' ? 5 : $field eq 'units' ? 2 : 0;
        is( [   $error->status,         $error->kind,  $error->kind_name,
                $error->position,       $error->field, $error->reason,
                $error->expected,       $error->found, $error->index,
                $error->expected_value, $error->found_value
            ],
            [   1 + 256 * ( $position + 1 ),
                1, 'invalid_input', $position, $field, $reason, undef, undef, undef, undef, undef
            ],
            "$name detail"
        );
        like( "$error", qr/\Q$reason\E/x, 'stringified reason' );
    }
}

# Given optional exports, when their documentation is read, then every name occurs.
open my $module_file, '<', $INC{'Math/RiceMath/HtHx.pm'};
my $pod = do { local $INPUT_RECORD_SEPARATOR = undef; <$module_file> };
close $module_file;
is( scalar @Math::RiceMath::HtHx::EXPORT_OK, 74, 'all precision variants exported' );
for my $name (@Math::RiceMath::HtHx::EXPORT_OK) {
    like( $pod, qr/^=item .*\b\Q$name\E\b/mx, "$name has POD" );
}
done_testing;
1;
