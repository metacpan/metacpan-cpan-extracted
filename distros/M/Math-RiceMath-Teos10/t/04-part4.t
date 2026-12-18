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
require JSON::PP;
my @cases;
my $payload = do { local $/ = undef; <DATA> };
for my $group ( @{ JSON::PP::decode_json($payload) } ) {
    my ( $name, $args, $bits ) = @{$group};
    for my $i ( 0 .. 3 ) {
        push @cases, [ $name . ( $i < 2 ? q{} : '_f32' ), $args->[ $i % 2 ], $bits->[$i] ];
    }
}
is( scalar @cases, 148, '37 functions, two precisions, two inputs' );
for my $case (@cases) {
    my ( $name, $args, $bits ) = @{$case};
    $args = [ map { ref $_ ? [ @{$_} ] : $_ } @{$args} ];
    my $sub = Math::RiceMath::Teos10->can($name);
    ok( $sub, "$name exists" ) or next;
    my $value = $sub->( @{$args} );
    if ( $name =~ /_profile(?:_f32)?\z/xms ) {
        is( $value,                 undef,                         "$name returns undef" );
        is( [ @{$args}[ 0 .. 2 ] ], [ @{ $case->[1] }[ 0 .. 2 ] ], "$name preserves input arrays" );
        my $first  = $name =~ /n_squared/xms ? 4    : 3;
        my $format = $name =~ /_f32\z/xms    ? 'f>' : 'd>';
        is( [   map {
                    [ map { unpack 'H*', pack $format, $_ } @{$_} ]
                } @{$args}[ $first .. 5 ]
            ],
            $bits,
            "$name Rust bits"
        );
        next;
    }
    my @out    = ref $value           ? @{$value} : ($value);
    my $format = $name =~ /_f32\z/xms ? 'f>'      : 'd>';
    is( [ map { unpack 'H*', pack $format, $_ } @out ], $bits, "$name Rust bits" );
    my $error = dies( sub { $sub->() } );
    like( $error, qr/needs\s\d+\sarguments/xms, "$name checks arity" );
}

# Given an invalid argument in each module, when called, then the exception
# preserves every field of the C detail, including its encoded argument position.
for my $case (
    [ 'rho',        [ -1, 10, 0 ],                    257, 'sa' ],
    [ 't_freezing', [ -1, 0 ],                        257, 'sa' ],
    [ 'n_squared',  [ -1, 10, 0, 35, 5, 1000, 9.81 ], 257, 'sa1' ],
    )
{
    my ( $name, $args, $status, $field ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $sub = Math::RiceMath::Teos10->can("$name$suffix");
        ok( $sub, "$name$suffix error function exists" ) or next;
        my $error = dies( sub { $sub->( @{$args} ) } );
        isa_ok( $error, ['Math::RiceMath::Teos10::Error::InvalidInput'] );
        is( [   map { $error->$_ }
                    qw(status kind kind_name position field reason
                    set expected found index expected_value found_value)
            ],
            [   $status,
                1,
                'invalid_input',
                int( $status / 256 ) - 1,
                $field,
                $field eq 'sa1'
                ? 'must be finite and greater than 0'
                : 'must be finite and at least 0',
                (0) x 6
            ],
            'all C detail fields'
        );
    }
}

sub profile_edges {

    # Given malformed profile lengths, when called, then validation precedes C pointer access.
    for my $suffix ( q{}, '_f32' ) {
        for my $name (qw(n_squared_profile turner_profile)) {
            my $sub   = Math::RiceMath::Teos10->can("$name$suffix");
            my @tail  = $name eq 'n_squared_profile' ? ( 9.81, [0], [0] ) : ( [0], [0], [0] );
            my $error = dies( sub { $sub->( [ 35, 34 ], [10], [ 0, 10 ], @tail ) } );
            isa_ok( $error, ['Math::RiceMath::Teos10::Error::InvalidInput'] );
            is( $error->field, 'ct', 'mismatched input length' );
            my $arity = dies( sub { $sub->() } );
            like( $arity, qr/needs\s6\sarguments/xms, 'profile arity' );
            $error = dies( sub { $sub->( [], [], [], @tail ) } );
            is( $error->field, 'sa', 'too few bottles' );

            # Given short output arrays, when validated, then no output is written.
            my @outputs
                = $name eq 'n_squared_profile'
                ? ( 9.81, [], [123] )
                : ( [], [123], [123] );
            $error = dies( sub { $sub->( [ 35, 34 ], [ 10, 8 ], [ 0, 10 ], @outputs ) } );
            isa_ok( $error, ['Math::RiceMath::Teos10::Error::InvalidInput'] );
            my $position = $name eq 'n_squared_profile' ? 5 : 4;
            is( $error->position, $position, 'output C argument position includes n' );
            is( $error->status,   1 + 256 * ( $position + 1 ), 'encoded output status' );
            is( $error->field,    $name eq 'n_squared_profile' ? 'n2' : 'tu', 'short output' );
            is( $outputs[-1],     [123], 'other output remains unchanged' );
        }
        my ( $values, $mid ) = ( [ 123, 123 ], [ 123, 123 ] );
        my $sub = Math::RiceMath::Teos10->can("n_squared_profile$suffix");
        my $error
            = dies(
            sub { $sub->( [ 35, 35, 35 ], [ 10, 8, 6 ], [ 0, 10, 5 ], 9.81, $values, $mid ) } );
        is( $error->field,    'p2', 'later pair error' );
        is( $error->position, -1,   'pair has no C argument position' );
        isnt( $values->[0], 123, 'earlier pair written' );
        is( $values->[1], 123,        'failed pair preserved' );
        is( $mid,         [ 5, 123 ], 'midpoints stop at failed pair' );
    }
    return;
}
profile_edges();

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
__DATA__
[["rho",[[35,10,1000],[1,5,0]],[["40901d1fe76c3aba"],["408f4627315d9152"],["4480e900"],["447a3137"]]],["specvol",[[35,10,1000],[1,5,0]],[["3f4fc629794fdf32"],["3f505f149aa0306d"],["3a7e314b"],["3a82f8a6"]]],["alpha",[[35,10,1000],[1,5,0]],[["3f286b850b3873da"],["3eee4718d183524a"],["39435c26"],["377238bb"]]],["beta",[[35,10,1000],[1,5,0]],[["3f4858fc89362730"],["3f4a0ffeac9fc256"],["3a42c7e1"],["3a507ff2"]]],["sound_speed",[[35,10,1000],[1,5,0]],[["409789994bd47912"],["409649335a53a3bf"],["44bc4cc9"],["44b2499b"]]],["sigma0",[[35,10],[1,5]],[["403ad31baaf1ae40"],["3fe89cc576454800"],["41d698c0"],["3f44dc00"]]],["sigma1",[[35,10],[1,5]],[["403f47f9db0eae80"],["401684d20faec200"],["41fa4000"],["40b42700"]]],["sigma2",[[35,10],[1,5]],[["4041d1c7bd385160"],["4024c331dacf6a80"],["420e8e40"],["41261900"]]],["sigma3",[[35,10],[1,5]],[["4043f33819674b00"],["402e0d01bf4869c0"],["421f99c0"],["41706880"]]],["sigma4",[[35,10],[1,5]],[["40460899991c1ee0"],["40339061953fe020"],["423044e0"],["419c8340"]]],["enthalpy",[[35,10,1000],[1,5,0]],[["40e83c8944401cf7"],["40d37dd5bf0c17ed"],["4741e44c"],["469beeac"]]],["internal_energy",[[35,10,1000],[1,5,0]],[["40e3742b8f7a7460"],["40d36485ee1e02f0"],["471ba15e"],["469b242e"]]],["kappa",[[35,10,1000],[1,5,0]],[["3dfd5d4e944efd6d"],["3e00e0801d707df4"],["2feaea77"],["30070402"]]],["alpha_on_beta",[[35,10,1000],[1,5,0]],[["3fd00c2dd913e1b3"],["3f9296788bd5c807"],["3e80616f"],["3c94b3c0"]]],["specvol_anom_standard",[[35,10,1000],[1,5,0]],[["3eb82fd4da17c000"],["3efbdc63cdb9fe80"],["35c18000"],["37dee360"]]],["dynamic_enthalpy",[[35,10,1000],[1,5,0]],[["40c2face14d01428"],["0000000000000000"],["4617d678"],["bb800000"]]],["sa_from_rho",[[1030,10,1000],[1001,5,0]],[["4040a9f669851014"],["3ff4a4b92fabc42f"],["42054fb3"],["3fa525c9"]]],["ct_maxdensity",[[1,1000],[0,0]],[["3ffcc9771bcb43e8"],["4010dbf38891d9da"],["3fe64bb9"],["4086df9c"]]],["t_freezing",[[35,1000],[1,0]],[["c00564185347e0ce"],["bfab815956f7b8d0"],["c02b20bf"],["bd5c0aca"]]],["ct_freezing",[[35,1000],[1,0]],[["c005872afe03097a"],["bfa3ffb6b11e5d0e"],["c02c3957"],["bd1ffdb5"]]],["t_freezing_dsa",[[35,1000],[1,0]],[["bfad4070480f9d9d"],["bfac3a6f74001256"],["bd6a0380"],["bd61d37b"]]],["t_freezing_dp",[[35,1000],[1,0]],[["be74f0290e4154f5"],["be73f1a25bae4f16"],["b3a7815b"],["b39f8d0e"]]],["latentheat_melting",[[35,1000],[1,0]],[["411405c088ed0adf"],["411457e925a44eb9"],["48a02e04"],["48a2bf4a"]]],["sa_freezing_from_t",[[-3,1000],[-1,0]],[["404453c10c685daf"],["40329e43a3c013c1"],["42229e0a"],["4194f21d"]]],["melting_ice_sa_ct_ratio",[[35,10,1000,-10],[1,5,0,-10]],[["3fd6bd297deac503"],["3f85dd2ebe4f967a"],["3eb5e94c"],["3c2ee975"]]],["melting_ice_equilibrium_sa_ct_ratio",[[35,1000],[1,0]],[["3fdb491fa1c878f3"],["3f8886f9ca893996"],["3eda48fd"],["3c4437ce"]]],["melting_ice_into_seawater",[[35,10,1000,0.01,-10],[1,5,0,0,-10]],[["4041533333333333","4022079fcdb52023"],["3ff0000000000000","4014000000000000"],["420a999a","41103cff"],["3f800000","40a00000"]]],["ct_freezing_first_derivatives",[[35,1000],[1,0]],[["bfae1a75d09b9a77","be758d6c433d02ed"],["bfac6e2af4d33298","be73dce3b96e11b1"],["bd70d3ad","b3ac6b75"],["bd637158","b39ee71a"]]],["sa_freezing_from_ct",[[-3,1000],[-1,0]],[["4044196dbc03d20d"],["4032eaa271dd5075"],["4220cb6b"],["41975515"]]],["pressure_freezing_ct",[[35,-3],[1,-1]],[["409595fbe9156e93"],["409399929164cbc2"],["44acafe0"],["449ccc89"]]],["pot_enthalpy_ice_freezing",[[35,1000],[1,0]],[["c114b73263dcf678"],["c1145a8320679470"],["c8a5b992"],["c8a2d419"]]],["n_squared",[[35,15,0,34.97,14.8,10,9.81],[34,10,0,34.1,8,500,9.81]],[["3ef4ff7a95cf7ed5"],["3ee05165f32c2061"],["37a7fda9"],["37028b15"]]],["n_squared_profile",[[[35,34.97,34.9],[15,14.8,14],[0,10,100],9.81,[0,0],[0,0]],[[34,34.1],[10,8],[0,500],9.81,[0],[0]]],[[["3ef4ff7a95cf7ed5","3eea82223b596557"],["4014000000000000","404b800000000000"]],[["3ee05165f32c2061"],["406f400000000000"]],[["37a7fda9","3754112d"],["40a00000","425c0000"]],[["37028b15"],["437a0000"]]]],["turner_angle",[[35,15,0,34.97,14.8,10],[34,10,0,34.1,8,500]],[["405228354e71ed04"],["403fab304a4c7102"],["4291412f"],["41fd59ea"]]],["stability_ratio",[[35,15,0,34.97,14.8,10],[34,10,0,34.1,8,500]],[["3ffe91862f29d6d5"],["c010e147f07ebd60"],["3ff48eb0"],["c0870ac7"]]],["turner_profile",[[[35,34.97,34.9],[15,14.8,14],[0,10,100],[0,0],[0,0],[0,0]],[[34,34.1],[10,8],[0,500],[0],[0],[0]]],[[["405228354e71ed04","404f23e34fffc415"],["3ffe91862f29d6d5","4009b74ff7da981b"],["4014000000000000","404b800000000000"]],[["403fab304a4c7102"],["c010e147f07ebd60"],["406f400000000000"]],[["4291412f","42791f07"],["3ff48eb0","404dbabd"],["40a00000","425c0000"]],[["41fd59ea"],["c0870ac7"],["437a0000"]]]],["grav",[[45,-1000],[0,0]],[["40239de8b653038f"],["40238f8705425f20"],["411cef45"],["411c7c38"]]]]
