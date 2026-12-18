package main;

use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use FindBin qw($Bin);
require Test2::V0;
Test2::V0->import;
require Math::RiceMath::Teos10;

# Given no C library, when the file is absent, then the tests skip with the reason.
use lib "$Bin/lib";
use Skip qw(library_reason);
my $skip_reason = library_reason();
plan( skip_all => $skip_reason ) if defined $skip_reason;

# Given two valid inputs (including zero salinity), when each precision runs,
# then every output has the Rust core bits. Cases below come from one Rust run.
my @cases = (
    [ 'pt_from_t',                [ 35, 10, 1000, 0 ], ['4023c23e1adab3ca'] ],
    [ 'pt_from_t',                [ 0, 5, 0, 1000 ],   ['401415228ec2ea42'] ],
    [ 'pt_from_t_f32',            [ 35, 10, 1000, 0 ], ['411e11f3'] ],
    [ 'pt_from_t_f32',            [ 0, 5, 0, 1000 ],   ['40a0a914'] ],
    [ 'pt0_from_t',               [ 35, 10, 1000 ],    ['4023c23e1adab3ca'] ],
    [ 'pt0_from_t',               [ 0, 5, 0 ],         ['4014000000000000'] ],
    [ 'pt0_from_t_f32',           [ 35, 10, 1000 ],    ['411e11f3'] ],
    [ 'pt0_from_t_f32',           [ 0, 5, 0 ],         ['40a00000'] ],
    [ 'sr_from_sp',               [35],                ['4041952007dd4413'] ],
    [ 'sr_from_sp',               [0],                 ['0000000000000000'] ],
    [ 'sr_from_sp_f32',           [35],                ['420ca900'] ],
    [ 'sr_from_sp_f32',           [0],                 ['00000000'] ],
    [ 'sp_from_sr',               [35],                ['40416af959cc9521'] ],
    [ 'sp_from_sr',               [0],                 ['0000000000000000'] ],
    [ 'sp_from_sr_f32',           [35],                ['420b57cb'] ],
    [ 'sp_from_sr_f32',           [0],                 ['00000000'] ],
    [ 'sa_from_sp',               [ 35, 0.1 ], ['4041a1ecd4aa10e0'] ],
    [ 'sa_from_sp',               [ 0,  0 ],   ['0000000000000000'] ],
    [ 'sa_from_sp_f32',           [ 35, 0.1 ], ['420d0f66'] ],
    [ 'sa_from_sp_f32',           [ 0,  0 ],   ['00000000'] ],
    [ 'sp_from_sa',               [ 35, 0.1 ], ['40415e3bee05c7e7'] ],
    [ 'sp_from_sa',               [ 0,  0 ],   ['0000000000000000'] ],
    [ 'sp_from_sa_f32',           [ 35, 0.1 ], ['420af1e0'] ],
    [ 'sp_from_sa_f32',           [ 0,  0 ],   ['00000000'] ],
    [ 'entropy_from_pt',          [ 35, 10 ],  ['4061eeeb2b75b8a3'] ],
    [ 'entropy_from_pt',          [ 0,  5 ],   ['4053102769799253'] ],
    [ 'entropy_from_pt_f32',      [ 35, 10 ],  ['430f775b'] ],
    [ 'entropy_from_pt_f32',      [ 0,  5 ],   ['4298813c'] ],
    [ 'pt_from_entropy',          [ 35, 100 ], ['401bba9fb351e615'] ],
    [ 'pt_from_entropy',          [ 0,  50 ],  ['400a2883c37ae195'] ],
    [ 'pt_from_entropy_f32',      [ 35, 100 ], ['40ddd4fb'] ],
    [ 'pt_from_entropy_f32',      [ 0,  50 ],  ['4051441d'] ],
    [ 'entropy_from_ct',          [ 35, 10 ],  ['4061f2245f9f6291'] ],
    [ 'entropy_from_ct',          [ 0,  5 ],   ['405204f67601f857'] ],
    [ 'entropy_from_ct_f32',      [ 35, 10 ],  ['430f9123'] ],
    [ 'entropy_from_ct_f32',      [ 0,  5 ],   ['429027b5'] ],
    [ 'ct_from_entropy',          [ 35, 100 ], ['401bb4b0449dc752'] ],
    [ 'ct_from_entropy',          [ 0,  50 ],  ['400bbcd7306fed7d'] ],
    [ 'ct_from_entropy_f32',      [ 35, 100 ], ['40dda581'] ],
    [ 'ct_from_entropy_f32',      [ 0,  50 ],  ['405de6b8'] ],
    [ 'pot_enthalpy_from_pt',     [ 35, 10 ],  ['40e37a4503a75078'] ],
    [ 'pot_enthalpy_from_pt',     [ 0,  5 ],   ['40d4a0001aa013b0'] ],
    [ 'pot_enthalpy_from_pt_f32', [ 35, 10 ],  ['471bd229'] ],
    [ 'pot_enthalpy_from_pt_f32', [ 0,  5 ],   ['46a50001'] ],
    [ 'ct_from_pt',               [ 35, 10 ],  ['4023fc57755b6c80'] ],
    [ 'ct_from_pt',               [ 0,  5 ],   ['401529bc172fd290'] ],
    [ 'ct_from_pt_f32',           [ 35, 10 ],  ['411fe2bd'] ],
    [ 'ct_from_pt_f32',           [ 0,  5 ],   ['40a94de1'] ],
    [ 'pt_from_ct',               [ 35, 10 ],  ['402403a8c2649eb3'] ],
    [ 'pt_from_ct',               [ 0,  5 ],   ['4012e561af70087f'] ],
    [ 'pt_from_ct_f32',           [ 35, 10 ],  ['41201d44'] ],
    [ 'pt_from_ct_f32',           [ 0,  5 ],   ['40972b0e'] ],
    [ 'ct_from_t',                [ 35, 10, 1000 ], ['4023be99619836cd'] ],
    [ 'ct_from_t',                [ 0,  5,  0 ],    ['401529bc172fd290'] ],
    [ 'ct_from_t_f32',            [ 35, 10, 1000 ], ['411df4cf'] ],
    [ 'ct_from_t_f32',            [ 0,  5,  0 ],    ['40a94de1'] ],
    [ 't_from_ct',                [ 35, 10, 1000 ], ['402441e168c2d81e'] ],
    [ 't_from_ct',                [ 0,  5,  0 ],    ['4012e561af70087f'] ],
    [ 't_from_ct_f32',            [ 35, 10, 1000 ], ['41220f0d'] ],
    [ 't_from_ct_f32',            [ 0,  5,  0 ],    ['40972b0e'] ],
    [ 'ct_first_derivatives',     [ 35, 10 ], [ 'bf92de33f14c4f4b', '3feffe1767529c25' ] ],
    [ 'ct_first_derivatives',     [ 0, 5 ],   [ 'bf7e1c683bd680d3', '3ff0dabdf8a5fcfe' ] ],
    [ 'ct_first_derivatives_f32', [ 35, 10 ], [ 'bc96f1a4', '3f7ff0bd' ] ],
    [ 'ct_first_derivatives_f32', [ 0, 5 ],   [ 'bbf0e342', '3f86d5f0' ] ],
    [   'ct_first_derivatives_wrt_t',
        [ 35,                 10,                 1000 ],
        [ 'bf942281af61bf67', '3fefc43cadedcb9f', 'be4b21c616d46b32' ]
    ],
    [   'ct_first_derivatives_wrt_t',
        [ 0,                  5,                  0 ],
        [ 'bf7e1c683bd680d3', '3ff0dabdf8a5fcfe', 'be133188cd4b5f5c' ]
    ],
    [ 'ct_first_derivatives_wrt_t_f32', [ 35, 10, 1000 ], [ 'bca11413', '3f7e21ea', 'b2590e2f' ] ],
    [ 'ct_first_derivatives_wrt_t_f32', [ 0, 5, 0 ],      [ 'bbf0e342', '3f86d5f0', 'b0998c49' ] ],
    [ 'pt_first_derivatives',     [ 35, 10 ],          [ '3f92e1d48d22354b', '3ff000f34bb8c6bd' ] ],
    [ 'pt_first_derivatives',     [ 0, 5 ],            [ '3f7ab51bf0a7371b', '3fee5f77c7299b04' ] ],
    [ 'pt_first_derivatives_f32', [ 35, 10 ],          [ '3c970ea7', '3f80079a' ] ],
    [ 'pt_first_derivatives_f32', [ 0, 5 ],            [ '3bd5a8e1', '3f72fbbe' ] ],
    [ 'ct_from_enthalpy',         [ 35, 50000, 1000 ], ['40242ea134b5e07a'] ],
    [ 'ct_from_enthalpy',         [ 0, 20000, 0 ],     ['40140a6e22dfbf4e'] ],
    [ 'ct_from_enthalpy_f32',     [ 35, 50000, 1000 ], ['41217506'] ],
    [ 'ct_from_enthalpy_f32',     [ 0, 20000, 0 ],     ['40a05372'] ],
);
is( scalar @cases, 76, "19 functions, two precisions, two inputs" );
for my $case (@cases) {
    my ( $name, $args, $bits ) = @{$case};
    my $sub = Math::RiceMath::Teos10->can($name);
    ok( $sub, "$name exists" ) or next;
    my $value  = $sub->( @{$args} );
    my @out    = ref $value           ? @{$value} : ($value);
    my $format = $name =~ /_f32\z/xms ? 'f>'      : 'd>';
    is( [ map { unpack 'H*', pack $format, $_ } @out ], $bits, "$name Rust bits" );
    my $error = dies( sub { $sub->() } );
    like( $error, qr/needs\s\d+\sarguments/xms, "$name checks arity" );
}

# Given an invalid argument in each module, when called, then the exception
# preserves every field of the C detail, including its encoded argument position.
for my $case (
    [ 'pt_from_t',            [ 35, 10, 0, -1 ], 1025, 'p_ref' ],
    [ 'sr_from_sp',           [-1],              257,  'sp' ],
    [ 'ct_from_pt',           [ -1, 10 ],        257,  'sa' ],
    [ 'ct_first_derivatives', [ -1, 10 ],        257,  'sa' ],
    )
{
    my ( $name, $args, $status, $field ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $sub = Math::RiceMath::Teos10->can("$name$suffix");
        ok( $sub, "$name$suffix error function exists" ) or next;
        my $error = dies( sub { $sub->( @{$args} ) } );
        isa_ok( $error, ['Math::RiceMath::Teos10::Error::InvalidInput'] );
        is( $error->status,    $status,                         'encoded status' );
        is( $error->kind,      1,                               'kind' );
        is( $error->kind_name, 'invalid_input',                 'kind name' );
        is( $error->position,  int( $status / 256 ) - 1,        'position' );
        is( $error->field,     $field,                          'field' );
        is( $error->reason,    'must be finite and at least 0', 'reason' );

        for my $key (qw(set expected found index expected_value found_value)) {
            is( $error->$key, 0, "$key cleared" );
        }
    }
}

# Given the export table, when its POD is read, then every exported name is covered.
my $source = do {
    local $/ = undef;
    open my $fh, '<', "$Bin/../lib/Math/RiceMath/Teos10.pm" or croak "Cannot open module: $!";
    my $text = <$fh>;
    close $fh or croak "Cannot close module: $!";
    $text;
};
my ( undef, $pod ) = split /__END__/xms, $source, 2;
for my $name (@Math::RiceMath::Teos10::EXPORT_OK) {
    my $base = $name =~ s/_f32\z//xmsr;
    like( $pod, qr/\bC<\Q$base\E\(/xms, "POD of $name" );
}

done_testing();

1;
