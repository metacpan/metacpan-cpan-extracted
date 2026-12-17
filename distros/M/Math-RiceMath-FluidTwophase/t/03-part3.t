package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;

BEGIN {
    require File::Basename;
    require File::Spec;
    my $root = File::Spec->catdir( File::Basename::dirname(__FILE__), '..', '..' );
    skip_all('repository results required')
        if !-e File::Spec->catfile( $root, '.git' )
        && !length( $ENV{RICEMATH_FLUID_TWOPHASE_RESULTS} // q{} );
}

BEGIN {
    my $have = eval { require FFI::Platypus; FFI::Platypus->VERSION('2.00'); 1 };
    skip_all('FFI::Platypus 2.00 is not installed') if !$have;
}
use Math::RiceMath::FluidTwophase ();

# Given generated inputs, replay one run of the Rust core, emitted by fixture_results.
# Expected values are never copied or typed; f32 results are narrowed with pack 'f'.
# Each row is id:name:positions of the phases arguments in the Perl argument list.
my @rows = map { [ split /:/x ] } qw(
    17:friction_gradient 18:muller_steinhagen_heck_gradient 39:gronnerud_multiplier:1
    40:gronnerud_gradient:1 24:void_weighted_density:1 25:momentum_density:2
    45:acceleration_pressure_change:3:6 46:homogeneous_acceleration_pressure_change:2:4
    26:hydrostatic_gradient:1 27:gas_velocity:2 28:liquid_velocity:2
    29:drift_flux_void_fraction:1 30:rouhani_axelsson_void_fraction:1
    41:gregory_scott_void_fraction:1 42:nicklin_wilkes_davidson_void_fraction:1
    43:dix_void_fraction:1 44:rouhani_axelsson_2_void_fraction:1 5:zivi_void_fraction:1
    6:chisholm_void_fraction:1 7:smith_void_fraction:1 8:armand_void_fraction:1
    9:lockhart_martinelli_void_fraction:1 36:fauske_void_fraction:1
    37:huq_loth_void_fraction:1 38:baroczy_void_fraction:1
);
my %by_id  = map { $_->[0] => $_ } @rows;
my $stream = $ENV{RICEMATH_FLUID_TWOPHASE_RESULTS} // 'target/perl/fixture_results.tsv';
my ( %valid, %errors );
open my $fh, '<', $stream or croak "cannot open Rust results: $!";
my @lines = <$fh>;
close $fh;

for my $line (@lines) {
    chomp $line;
    my ( $tag, $precision, $id, $label, $input, $bits, $status, $field ) = split /\t/x, $line;
    next if $tag ne 'R' || !exists $by_id{$id};
    my ( undef, $name, @positions ) = @{ $by_id{$id} };
    $name .= '_f32' if $precision eq 'f32';
    my @args = map { unpack 'd>', pack 'H*', $_ } split /\s+/x, $input;
    for my $at (@positions) {
        my @properties = splice @args, $at, 4;
        my %phases;
        @phases{qw(rho_liquid rho_gas mu_liquid mu_gas)} = @properties;
        splice @args, $at, 0, \%phases;
    }
    my $function = Math::RiceMath::FluidTwophase->can($name);
    ok( $function, "$name exists" ) or next;
    my $result;
    my $error = dies { $result = $function->(@args) };
    if ( $status == 0 ) {
        ok( !$error, "$label $name succeeds" );
        my $format   = $precision eq 'f32' ? 'f' : 'd';
        my $expected = unpack 'd>', pack 'H*', $bits;
        is( pack( $format, $result ), pack( $format, $expected ), "$label $name Rust bits" );
        $valid{$name}++;
        if ( $name =~ /acceleration_pressure_change/x ) {

            # Given the Rust result, reversing the states negates the pressure difference exactly.
            # This supplies a second distinct input without hand-written fixture values.
            my $width   = $id == 45 ? 3 : 2;
            my @reverse = ( $args[0], @args[ 1 + $width .. 2 * $width ], @args[ 1 .. $width ] );
            my $reversed;
            my $failure = dies { $reversed = $function->(@reverse) };
            ok( !$failure, "$label $name reversed states succeed" );
            is( pack( $format, $reversed ),
                pack( $format, -$expected ),
                "$label $name reversed Rust bits"
            );
            $valid{$name}++;
        }
    }
    else {
        my $kind  = $status % 256;
        my $class = $kind == 1 ? 'InvalidInput' : 'NoValue';
        isa_ok( $error, ["Math::RiceMath::FluidTwophase::Error::$class"] );
        is( $error->status,   0 + $status, "$name status" );
        is( $error->kind,     $kind,       "$name kind" );
        is( $error->field,    $field eq '-' ? q{}                      : $field, "$name field" );
        is( $error->position, $status > 255 ? int( $status / 256 ) - 1 : undef,  "$name position" );
        ok( length( $error->reason ), "$name reason" );
        $errors{$id}++;
    }
}
my $module = $INC{'Math/RiceMath/FluidTwophase.pm'};
open my $pod, '<', $module or croak "cannot open POD: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod;
for my $name ( map { ( $_->[1], $_->[1] . '_f32' ) } @rows ) {
    cmp_ok( $valid{$name} // 0, '>=', 2, "$name has two valid inputs" );
    like( $text, qr/^=head2 [ ] \Q$name\E $/mx, "$name has POD" );
}
for my $name (@Math::RiceMath::FluidTwophase::EXPORT_OK) {
    like( $text, qr/^=head2 [ ] \Q$name\E $/mx, "$name exported with POD" );
}
for my $id ( 17, 24, 29, 5 ) {
    ok( $errors{$id}, "module error exercised for $id" );
}
done_testing;
1;
