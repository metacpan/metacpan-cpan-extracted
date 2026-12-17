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
my @rows = map { [ split /:/x ] } qw(
    0:homogeneous_void_fraction:1 1:homogeneous_density:1 2:mcadams_viscosity:1
    3:lockhart_martinelli_xtt:1 4:slip_void_fraction:1 10:martinelli_parameter
    11:chisholm_liquid_multiplier 12:chisholm_gas_multiplier 13:lockhart_martinelli_gradient
    14:equilibrium_quality 15:two_phase_froude_number 16:two_phase_weber_number
    19:superficial_gas_velocity:1 20:superficial_liquid_velocity:1 21:slip_quality:1
    22:slip_ratio:2 23:friedel_multiplier:1 31:chisholm_b_coefficient 32:chisholm_b_multiplier
    33:chisholm_b_gradient 34:drift_flux_quality:1 35:total_superficial_velocity:1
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
    my ( undef, $name, $phase ) = @{ $by_id{$id} };
    $name .= '_f32' if $precision eq 'f32';
    my @args = map { unpack 'd>', pack 'H*', $_ } split /\s+/x, $input;
    if ( defined $phase ) {
        my @properties = splice @args, $phase, 4;
        my %phases;
        @phases{qw(rho_liquid rho_gas mu_liquid mu_gas)} = @properties;
        splice @args, $phase, 0, \%phases;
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
        ok( !defined $error->found,   "$name absent numeric detail" );
        $errors{$id}++;
    }
}
my $module = $INC{'Math/RiceMath/FluidTwophase.pm'};
open my $pod, '<', $module or croak "cannot open POD: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod;
is( scalar @Math::RiceMath::FluidTwophase::EXPORT_OK, 94, 'all 47 pairs exported' );
for my $name ( map { ( $_->[1], $_->[1] . '_f32' ) } @rows ) {
    cmp_ok( $valid{$name} // 0, '>=', 2, "$name has two valid inputs" );
    like( $text, qr/^=head2 [ ] \Q$name\E $/mx, "$name has POD" );
}
for my $id ( 0, 10, 14, 15 ) {
    ok( $errors{$id}, "module error exercised for $id" );
}
{
    local $ENV{RICEMATH_FLUIDTWOPHASE_LIB}  = q{};
    local $ENV{RICEMATH_FLUID_TWOPHASE_LIB} = 'missing-part2-library';
    my $error = dies { Math::RiceMath::FluidTwophase::FFI::load() };
    isa_ok( $error, ['Math::RiceMath::FluidTwophase::Error::LibraryNotFound'] );
    like( "$error", qr/missing-part2-library.*target.release/x, 'both locations in message' );
    if ( -e '.git' || -e '../.git' ) {
        delete $ENV{RICEMATH_FLUID_TWOPHASE_LIB};
        ok( Math::RiceMath::FluidTwophase::FFI::load(), 'repository default library loads' );
    }
}
for my $kind ( 1 .. 5 ) {
    my @classes = qw(InvalidInput NoValue NullPointer Panic UnknownError);
    my $detail  = Math::RiceMath::FluidTwophase::FFI::Detail->new(
        code           => $kind,
        set            => 31,
        expected       => 42,
        found          => 43,
        index          => 44,
        expected_value => 1.5,
        found_value    => 2.5,
        field          => 'x',
        reason         => 'test'
    );
    my $error = dies { Math::RiceMath::FluidTwophase::Error->from_detail($detail) };
    isa_ok( $error, [ 'Math::RiceMath::FluidTwophase::Error::' . $classes[ $kind - 1 ] ] );
    my @names = qw(invalid_input no_value null_pointer panic unknown_error);
    is( $error->kind_name, $names[ $kind - 1 ], 'stable C kind name' );
    is( [   $error->expected,       $error->found, $error->index,
            $error->expected_value, $error->found_value
        ],
        [ 42, 43, 44, 1.5, 2.5 ],
        'set numeric fields'
    );
    like( "$error", qr/: \s x: \s test\z/x, 'readable string' );
}
done_testing;
1;
