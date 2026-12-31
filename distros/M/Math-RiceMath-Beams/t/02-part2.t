#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test2::V0;
use Math::RiceMath::Beams      ();
use Math::RiceMath::Beams::FFI ();

# Expected bits below were emitted by one direct run of the Rust core in both precisions.
# Given two valid inputs per function, when called in either precision, then all Rust bits survive.
# Given a missing configured library, when first called, then the path and releases URL are named.
{
    local $ENV{RICEMATH_BEAMS_LIB} = "$Bin/no-library";
    my $error = dies { Math::RiceMath::Beams::influence_reaction_a( 8, 2 ); };
    isa_ok( $error, ['Math::RiceMath::Beams::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_BEAMS_LIB=.*no-library/xms, 'configured location' );
    like(
        "$error",
        qr{https://github[.]com/ricemath/ricemath-beams/releases}xms,
        'prebuilt archives'
    );
}

# The calls below need the C library: without it, this group skips with the reason.
my $no_library
    = eval { Math::RiceMath::Beams::FFI::find_library(); 1 }
    ? q{}
    : 'C library not installed: set RICEMATH_BEAMS_LIB';
subtest 'C library calls' => \&library_calls;

sub library_calls {
    plan( skip_all => $no_library ) if $no_library;
    my $native_bits = <DATA>;
    for my $line ( split /;/xms, $native_bits ) {
        my ( $type, $name, $case, $bits ) = split /\s+/xms, $line;
        my ( $l, $x, $a ) = ( 8 + 2 * $case, 2 + $case, 1 + 2 * $case );
        my $spans
            = [ { length => $l, w => 3, p => 2, a => 1 }, { length => 6, w => 2, p => 0, a => 0 } ];
        #<<< Test input and signature tables.
        my %inputs = (span => $l, section => $x, x => $x, load_x => $a, e => 2, i => 3,
            axles => [3, 5], spacings => [2], couples => [], spans => $spans,
            beam => {kind => 1, args => [$l, 3, 0, 0]});
        my %arguments = (
            influence_reaction_a => 'span load_x', influence_reaction_b => 'span load_x',
            influence_shear => 'span section load_x', influence_moment => 'span section load_x',
            influence_deflection => 'span section load_x e i', influence_slope => 'span section load_x e i',
            moving_max_moment_at => 'span section axles spacings', moving_max_moment => 'span axles spacings',
            search_extremes => 'beam e i couples', continuous_span_ends => 'spans',
            continuous_at => 'spans span x e i', continuous_extremes => 'spans e i');
        #>>>
        $inputs{span} = 1 if $name eq 'continuous_at';
        my $function = $name . ( $type eq 'f32' ? '_f32' : q{} );
        my $result
            = Math::RiceMath::Beams->can($function)
            ->( @inputs{ split /[ ]/xms, $arguments{$name} } );
        my @records = ref $result eq 'ARRAY' ? @{$result} : ($result);
        my @values;
        my @fields
            = $name =~ /moving/xms            ? qw(value section front)
            : $name eq 'continuous_at'        ? qw(shear moment slope deflection)
            : $name eq 'continuous_span_ends' ? qw(moment_left moment_right shear_left shear_right)
            :   qw(moment_value moment_x deflection_value deflection_x);
        for my $item (@records) { push @values, ref $item ? @{$item}{@fields} : $item; }
        my @want    = split /,/xms, $bits;
        my $format  = $type eq 'f32' ? 'f' : 'd';
        my $integer = $type eq 'f32' ? 'L' : 'Q';
        is( [ map { sprintf '%x', unpack $integer, pack $format, $_ } @values ],
            \@want, "$function case $case bits" );
    }

    # Given invalid arguments in every module, when invoked, then C fields and typed errors survive.
    for my $suffix ( q{}, '_f32' ) {
        #<<< Error cases: function, inputs, class, code, core field, numeric mask, reason.
        my @cases = (
            ['influence_reaction_a', [0, 0], 'InvalidInput', 257, 'span', 0, 'must be finite and greater than 0'],
            ['moving_max_moment', [8, [3, 5], []], 'LengthMismatch', 1026, 'spacings', 3, q{}],
            ['search_extremes', [{kind => 1, args => [0, 3, 0, 0]}, 2, 3, []], 'InvalidInput', 257, 'span', 0, 'must be finite and greater than 0'],
            ['continuous_at', [[], 0, 0, 2, 3], 'InvalidInput', 257, 'spans', 0, 'must contain at least one span']);
        #>>>
        for my $case (@cases) {
            my ( $name, $args, $class, $code, $field, $mask, $reason ) = @{$case};
            my $error = dies { Math::RiceMath::Beams->can( $name . $suffix )->( @{$args} ); };
            isa_ok( $error, ["Math::RiceMath::Beams::Error::$class"] );
            #<<< Full detail comparison.
            is([$error->status, $error->kind, $error->kind_name, $error->field, $error->reason, $error->position],
                [$code, $code & 255, $mask ? 'length_mismatch' : 'invalid_input', $field, $reason, ($code >> 8) - 1], "$name C detail");
            is([$error->expected, $error->found], $mask ? [1, 0] : [undef, undef], 'set retains a zero count');
            #>>>

        }
    }
    done_testing;
    return;
}

open my $pod, '<', "$Bin/../lib/Math/RiceMath/Beams.pm" or croak $OS_ERROR;
my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$pod> };
close $pod or croak $OS_ERROR;
for my $name (@Math::RiceMath::Beams::EXPORT_OK) {
    like( $text, qr/\b\Q$name\E\b/xms, "$name POD" );
}
is( scalar @Math::RiceMath::Beams::EXPORT_OK, 40, 'all functions exported' );
done_testing;
__DATA__
f64 influence_reaction_a 0 3fec000000000000;f64 influence_reaction_b 0 3fc0000000000000;f64 influence_shear 0 bfc0000000000000;f64 influence_moment 0 3fe8000000000000;f64 influence_deflection 0 bfe2000000000000;f64 influence_slope 0 bfc4000000000000;f64 moving_max_moment_at 0 4025000000000000,4000000000000000,4010000000000000;f64 moving_max_moment 0 402a480000000000,400d000000000000,4016800000000000;f64 search_extremes 0 4038000000000000,4010000000000000,c03aaaaaaaaaaaab,4010000000000000;f64 continuous_span_ends 0 0,c032224924924925,4026f76db6db6db7,c02d089249249249,c032224924924925,0,40220b6db6db6db7,c007d24924924924;f64 continuous_at 0 401416db6db6db6e,c0105b6db6db6db8,bfdbf7df7df7df7c,3ffd3cf3cf3cf3d0;f64 continuous_extremes 0 c032224924924925,4020000000000000,c0301c7cc114b351,400cbd3805a42c96,c032224924924925,0,3fff146c92121450,3ff83761e695d01d;f64 influence_reaction_a 1 3fe6666666666666;f64 influence_reaction_b 1 3fd3333333333333;f64 influence_shear 1 bfd3333333333333;f64 influence_moment 1 4000cccccccccccc;f64 influence_deflection 1 c003999999999999;f64 influence_slope 1 bfdddddddddddddd;f64 moving_max_moment_at 1 402dffffffffffff,4008000000000000,4014000000000000;f64 moving_max_moment 1 40311ccccccccccd,4012800000000000,401a800000000000;f64 search_extremes 1 4042c00000000000,4013ffffffffffff,c05046aaaaaaaaab,4013ffffffffffff;f64 continuous_span_ends 1 0,c03b6e6666666666,402c1d1eb851eb86,c031f170a3d70a3d,c03b6e6666666666,0,402524cccccccccc,bff6d9999999999c;f64 continuous_at 1 4012499999999999,c012dccccccccccc,bff2499999999999,4012a59999999998;f64 continuous_extremes 1 c03b6e6666666666,4024000000000000,c0438a406beb0b9e,401212859cd6f0c5,c03b6e6666666666,0,4015173d853ccb22,4000606b4a6f12e3;f32 influence_reaction_a 0 3f600000;f32 influence_reaction_b 0 3e000000;f32 influence_shear 0 be000000;f32 influence_moment 0 3f400000;f32 influence_deflection 0 bf100000;f32 influence_slope 0 be200000;f32 moving_max_moment_at 0 41280000,40000000,40800000;f32 moving_max_moment 0 41524000,40680000,40b40000;f32 search_extremes 0 41c00000,40800000,c1d55555,40800000;f32 continuous_span_ends 0 0,c1911249,4137bb6e,c1684492,c1911249,0,41105b6e,c03e9249;f32 continuous_at 0 40a0b6dc,c082db6c,bedfbf00,3fe9e7a4;f32 continuous_extremes 0 c1911249,41000000,c180e3e6,4065e9c0,c1911249,0,3ff8a368,3fc1bb0f;f32 influence_reaction_a 1 3f333333;f32 influence_reaction_b 1 3e99999a;f32 influence_shear 1 be99999a;f32 influence_moment 1 40066666;f32 influence_deflection 1 c01cccce;f32 influence_slope 1 beeeeeed;f32 moving_max_moment_at 1 41700000,40400000,40a00000;f32 moving_max_moment 1 4188e666,40940000,40d40000;f32 search_extremes 1 42160000,409fffff,c2823555,409fffff;f32 continuous_span_ends 1 0,c1db7333,4160e8f5,c18f8b85,c1db7333,0,41292666,bfb6cccc;f32 continuous_at 1 40924ccd,c096e666,bf924ccd,40952ccc;f32 continuous_extremes 1 c1db7333,41200000,c21c5204,4090942c,c1db7333,0,40a8b9ed,4003035a
