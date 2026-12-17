package main;
use strict;
use warnings;
use Test2::V0;
use FindBin                      ();
use Carp                         qw(croak);
use Math::RiceMath::FluidNetwork ();
my $native_available = eval { Math::RiceMath::FluidNetwork::library_path() };
plan skip_all => 'native library is not installed' if !defined $native_available;

#<<<
# Given the C library, when each function of this row runs for two valid inputs, then the bits agree with
# the Rust core. The expected bits (double, then float) come from one run of the Rust core functions
# through the C library built by the gate; they are not computed here.
my $tank  = { elevation => 10, init_level => 2, min_level => 0.5, max_level => 5, diameter => 6 };
my $tank2 = { elevation => 0, init_level => 1, min_level => 0, max_level => 3, diameter => 4 };
my $pipe  = { start => 0, end => 1, length => 100, diameter => 0.3, roughness => 130, minor_loss => 0, open => 1 };
my $curve = [ [ 0, 0 ], [ 1, 10 ], [ 2, 25 ], [ 3, 45 ] ];
my $net   = { junctions => [ { elevation => 0, demand => 0.001 } ], reservoirs => [ { head => 30 } ], tanks => [],
    pipes => [ { start => 1, end => 0, length => 100, diameter => 0.3, roughness => 130, minor_loss => 0, open => 1 } ] };
my $net2  = { junctions => [ { elevation => 0, demand => 0 } ], reservoirs => [ { head => 30 } ],
    tanks => [$tank], pipes => [ { %{ $net->{pipes}[0] } }, { %{ $net->{pipes}[0] }, start => 0, end => 2 } ] };
sub fn { my ( $name, $s ) = @_; return Math::RiceMath::FluidNetwork->can( $name . $s ) // croak "no $name"; }
sub pump { my ($s) = @_; return fn( 'pump_curve_one_point', $s )->( 0.02, 30 ); }
sub eps {
    my ( $s, $model, $sizes ) = @_; my ( $work, $heads, $flows, $levels ) = @{$sizes};
    my @r = ( [ (0) x $work ], [ (0) x $heads ], [ (0) x $flows ], [ (0) x $levels ] );
    fn( 'eps_run', $s )->( { %{$model}, law => { kind => 0, viscosity => 1e-6 }, pattern => [ 1, 1.5 ], pattern_step => 3600,
        hydraulic_step => 3600, steps => 2 }, { tolerance => $s ? 0.001 : 1e-8, max_iterations => 100 }, { work => $r[0] },
        { heads => $r[1], flows => $r[2], levels => $r[3] } );
    return [ @{ $r[1] }, @{ $r[2] }, @{ $r[3] } ];
}
my $law = { kind => 0, viscosity => 1e-6 };
my @cases = (
    [ manning_loss => sub { $_[0]->( 0.05, 100, 0.3, 0.013 ) } ], [ manning_loss => sub { $_[0]->( 0.02, 50, 0.2, 0.012 ) } ],
    [ minor_loss => sub { $_[0]->( 0.05, 0.3, 2.5 ) } ], [ minor_loss => sub { $_[0]->( 0.1, 0.25, 1.2 ) } ],
    [ pipe_loss => sub { $_[0]->( $law, $pipe, 0.05 ) } ],
    [ pipe_loss => sub { $_[0]->( { kind => 2, viscosity => 1e-6 }, { %{$pipe}, roughness => 0.013 }, 0.02 ) } ],
    [ pump_curve_one_point => sub { $_[0]->( 0.02, 30 ) } ], [ pump_curve_one_point => sub { $_[0]->( 0.05, 45 ) } ],
    [ pump_curve_three_points => sub { $_[0]->( [ [ 0, 40 ], [ 0.03, 35 ], [ 0.06, 25 ] ] ) } ],
    [ pump_curve_three_points => sub { $_[0]->( [ [ 0, 60 ], [ 0.05, 50 ], [ 0.1, 30 ] ] ) } ],
    [ pump_gain => sub { $_[0]->( pump( $_[1] ), 1, 0.01 ) } ], [ pump_gain => sub { $_[0]->( pump( $_[1] ), 0.9, 0.02 ) } ],
    [ pump_flow_at_head => sub { $_[0]->( pump( $_[1] ), 1, 20 ) } ], [ pump_flow_at_head => sub { $_[0]->( pump( $_[1] ), 0.9, 25 ) } ],
    [ tank_area => sub { $_[0]->($tank) } ], [ tank_area => sub { $_[0]->($tank2) } ],
    [ tank_volume => sub { $_[0]->( $tank, 2 ) } ], [ tank_volume => sub { $_[0]->( $tank2, 1.5 ) } ],
    [ tank_step => sub { $_[0]->( $tank, 2, 0.01, 60 ) } ], [ tank_step => sub { $_[0]->( $tank2, 1, -0.005, 120 ) } ],
    [ pattern_factor => sub { $_[0]->( [ 0.8, 1.2, 1 ], 3600, 5000 ) } ], [ pattern_factor => sub { $_[0]->( [ 0.8, 1.2, 1 ], 3600, 100 ) } ],
    [ curve_tank_volume => sub { $_[0]->( $curve, 1.5 ) } ], [ curve_tank_volume => sub { $_[0]->( $curve, 2.5 ) } ],
    [ curve_tank_level => sub { $_[0]->( $curve, 20 ) } ], [ curve_tank_level => sub { $_[0]->( $curve, 30 ) } ],
    [ tank_fill_time => sub { $_[0]->( $tank, 2, 0.01 ) } ], [ tank_fill_time => sub { $_[0]->( $tank2, 1, 0.02 ) } ],
    [ curve_tank_fill_time => sub { $_[0]->( $curve, 1.5, 0.01 ) } ], [ curve_tank_fill_time => sub { $_[0]->( $curve, 0.5, 0.02 ) } ],
    [ curve_tank_step => sub { $_[0]->( $curve, 1.5, 0.01, 60 ) } ], [ curve_tank_step => sub { $_[0]->( $curve, 2, -0.01, 120 ) } ],
    [ eps_run => sub { eps( $_[1], $net, [ 4, 2, 2, 0 ] ) } ], [ eps_run => sub { eps( $_[1], $net2, [ 8, 2, 4, 3 ] ) } ],
);
my %want = (
    'manning_loss:0' => '3fd11c4353750cf64025635428525035',
    'manning_loss:0_f32' => '3e88e21a412b1aa0',
    'manning_loss:1' => '3fc446fad3a65e8c402faee7eab3f3ba',
    'manning_loss:1_f32' => '3e2237d5417d773e',
    'minor_loss:0' => '3fb053b1ae9f4e264004689e1a4721af',
    'minor_loss:0_f32' => '3d829d8d402344ef',
    'minor_loss:1' => '3fd0402aa25ed3c6401450354af688b6',
    'minor_loss:1_f32' => '3e82015640a281ab',
    'pipe_loss:0' => '3fc6cf73c62ea041401a66a0126a1d07',
    'pipe_loss:0_f32' => '3e367b9d40d334ff',
    'pipe_loss:1' => '3fa5e6bc93c9065b40111c4353750cf7',
    'pipe_loss:1_f32' => '3d2f35e54088e21b',
    'pump_curve_one_point:0' => '404400000000000040d86a00000000004000000000000000',
    'pump_curve_one_point:0_f32' => '4220000046c3500040000000',
    'pump_curve_one_point:1' => '404e00000000000040b77000000000004000000000000000',
    'pump_curve_one_point:1_f32' => '4270000045bb800040000000',
    'pump_curve_three_points:0' => '4044000000000000409440d8152364dc3ff95c01a39fbd68',
    'pump_curve_three_points:0_f32' => '4220000044a206c03fcae00d',
    'pump_curve_three_points:1' => '404e000000000000409206b3f1e0eadf3ff95c01a39fbd68',
    'pump_curve_three_points:1_f32' => '427000004490359f3fcae00d',
    'pump_gain:0' => '4042c00000000000c07f400000000000',
    'pump_gain:0_f32' => '42160000c3fa0000',
    'pump_gain:1' => '4036666666666668c08f400000000000',
    'pump_gain:1_f32' => '41b33332c47a0000',
    'pump_flow_at_head:0' => '3f9cf68d4fff04ddbf472ba43fff3717',
    'pump_flow_at_head:0_f32' => '3ce7b46aba395d22',
    'pump_flow_at_head:1' => '3f919e188d88327fbf530bc784403693',
    'pump_flow_at_head:1_f32' => '3c8cf0c3ba985e3e',
    'tank_area:0' => '403c463abeccb2bb',
    'tank_area:0_f32' => '41e231d6',
    'tank_area:1' => '402921fb54442d18',
    'tank_area:1_f32' => '41490fdb',
    'tank_volume:0' => '404c463abeccb2bb',
    'tank_volume:0_f32' => '426231d6',
    'tank_volume:1' => '4032d97c7f3321d2',
    'tank_volume:1_f32' => '4196cbe4',
    'tank_step:0' => '40002b75bca5f2bd',
    'tank_step:0_f32' => '40015bae',
    'tank_step:1' => '3fee78dc5e2a775d',
    'tank_step:1_f32' => '3f73c6e3',
    'pattern_factor:0' => '3ff3333333333333',
    'pattern_factor:0_f32' => '3f99999a',
    'pattern_factor:1' => '3fe999999999999a',
    'pattern_factor:1_f32' => '3f4ccccd',
    'curve_tank_volume:0' => '4031800000000000',
    'curve_tank_volume:0_f32' => '418c0000',
    'curve_tank_volume:1' => '4041800000000000',
    'curve_tank_volume:1_f32' => '420c0000',
    'curve_tank_level:0' => '3ffaaaaaaaaaaaaa',
    'curve_tank_level:0_f32' => '3fd55556',
    'curve_tank_level:1' => '4002000000000000',
    'curve_tank_level:1_f32' => '40100000',
    'tank_fill_time:0' => '40c091266bcbf0b9',
    'tank_fill_time:0_f32' => '46048933',
    'tank_fill_time:1' => '4093a28c59d5433b',
    'tank_fill_time:1_f32' => '449d1463',
    'curve_tank_fill_time:0' => '40a57c0000000000',
    'curve_tank_fill_time:0_f32' => '452be000',
    'curve_tank_fill_time:1' => '409f400000000000',
    'curve_tank_fill_time:1_f32' => '44fa0000',
    'curve_tank_step:0' => '3ff8a3d70a3d70a4',
    'curve_tank_step:0_f32' => '3fc51eb9',
    'curve_tank_step:1' => '3ffeb851eb851eb8',
    'curve_tank_step:1_f32' => '3ff5c290',
    'eps_run:0' => '403dfff7a8fbaa7b403dffee5446435e3f50624dd2f214a03f589374bc6aacc2',
    'eps_run:0_f32' => '41efffbd41efff733a835e983ac45528',
    'eps_run:1' => '403500000000000140368000000000003fda9a8fc34652363fda9a8fc346523a3fd81bfcd8e771883fd81bfcd8e77188400000000000000040140000000000004014000000000000',
    'eps_run:1_f32' => '41a8000041b400003ed4d4803ed4d47f3ec0dfe83ec0dfe84000000040a0000040a00000',
);
my %index;
for my $case (@cases) {
    my ( $name, $run ) = @{$case}; my $i = $index{$name}++;
    for my $s ( q{}, '_f32' ) {
        my $got = $run->( fn( $name, $s ), $s ); my $pack = $s ? 'f>*' : 'd>*';
        my $hex = unpack 'H*', pack $pack, ref $got ? @{$got} : $got;
        is( $hex, $want{"$name:$i$s"}, "$name$s input $i Rust bits" );
    }
}
my $bad_tank = { %{$tank}, diameter => 0 };
my $eps_model = { %{$net}, law => $law, pattern => [1], pattern_step => 3600, hydraulic_step => 3600, steps => 2 };
my @errors = (
    [ manning_loss => [ 0.05, 100, 0, 0.013 ] ], [ minor_loss => [ 0.05, 0, 2.5 ] ],
    [ pipe_loss => [ $law, { %{$pipe}, diameter => 0 }, 0.05 ] ], [ pump_curve_one_point => [ 0, 30 ] ],
    [ tank_area => [$bad_tank] ], [ curve_tank_level => [ [ [ 0, 0 ] ], 1 ] ],
    [ eps_run => [ $eps_model,
        { tolerance => 1e-8, max_iterations => 100 }, { work => [ (0) x 4 ] }, { heads => [0], flows => [ 0, 0 ], levels => [] } ] ],
);
# Given invalid module inputs, when either precision runs, then C detail fields survive.
my $positive = 'must be finite and greater than 0';
my %detail = (
    manning_loss => [ 769, 'diameter', $positive ], minor_loss => [ 513, 'diameter', $positive ],
    pipe_loss => [ 513, 'pipe', $positive ], pump_curve_one_point => [ 257, 'flow', $positive ],
    tank_area => [ 257, 'diameter', $positive ],
    curve_tank_level => [ 257, 'curve', 'must contain at least two points' ],
    eps_run => [ 1025, 'heads', 'wrong length' ],
);
for my $entry (@errors) {
    my ( $name, $args ) = @{$entry};
    for my $s ( q{}, '_f32' ) {
        my $error = dies { fn( $name, $s )->( @{$args} ) };
        isa_ok( $error, 'Math::RiceMath::FluidNetwork::Error::InvalidInput' );
        is( [ $error->status, $error->field, $error->reason ], $detail{$name}, "$name$s C detail" );
        is( $error->kind, 1, "$name$s kind code" );
        is( $error->kind_name, 'invalid_input', "$name$s kind name" );
        is( $error->position, int( $detail{$name}[0] / 256 ) - 1, "$name$s argument position" );
        for my $field (qw(expected found index expected_value found_value)) {
            is( $error->$field, undef, "$name$s unset $field" );
        }
    }
}
# Given POD, when exports are inspected, then every public name is documented.
open my $pod, '<', "$FindBin::Bin/../lib/Math/RiceMath/FluidNetwork.pm" or croak "POD: $!";
my $text = do { local $/ = undef; <$pod> }; close $pod or croak "POD: $!";
is( scalar @Math::RiceMath::FluidNetwork::EXPORT_OK, 68, '68 exports' );
for my $name (@Math::RiceMath::FluidNetwork::EXPORT_OK) { like( $text, qr/\b\Q$name\E\b/msx, "$name POD" ); }
#>>>
done_testing;
1;
