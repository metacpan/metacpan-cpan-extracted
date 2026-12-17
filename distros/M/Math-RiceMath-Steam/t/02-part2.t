package main;

use strict;
use warnings;
use Test2::V0;
use Carp                  qw(croak);
use Math::RiceMath::Steam ();

my $results = $ENV{RICEMATH_STEAM_RESULTS} // 'target/perl/fixture_results.tsv';
plan( skip_all => 'Rust fixture results are not available outside the repository' )
    if !-f $results;

my @names = qw(b23_pressure b23_temperature thermal_conductivity_background region1 region2
    saturation_pressure saturation_pressure_slope saturation_temperature_slope vaporization_enthalpy
    saturation_temperature region3 region3_pt saturated_liquid_region3 saturated_vapor_region3);
my @fields  = qw(p t rho v u h s cp cv w);
my @exports = sort map { ( $_, "${_}_f32" ) } @names;
is( [ sort @Math::RiceMath::Steam::EXPORT_OK ],
    [   sort @exports,
        map { ( $_, "${_}_f32" ) }
            qw(region5 region5_thermal_coefficients region5_ph region5_ps region_of state_pt saturated_liquid saturated_vapor state_ph state_ps thermal_coefficients_pt quality_ph quality_ps wet_properties_px surface_tension viscosity)
    ],
    'all 60 functions exported'
);

# Given an unloaded library, when resolving paths, then missing paths throw and the default loads.
{
    local $ENV{RICEMATH_STEAM_LIB} = 'missing-steam-library';
    my $error = dies { Math::RiceMath::Steam::FFI::load() };
    isa_ok( $error, ['Math::RiceMath::Steam::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_STEAM_LIB=missing-steam-library/xms, 'missing path is named' );
}
{
    local $ENV{RICEMATH_STEAM_LIB} = undef;
    delete $ENV{RICEMATH_STEAM_LIB};
    ok( Math::RiceMath::Steam::FFI::load(), 'repository fallback loads' );
}

# Given Rust fixture_results from one run of cargo run -p ricemath-steam-wasm
# --example fixture_results, when Perl calls each function, then every result bit agrees.
## no critic (InputOutput::RequireBriefOpen) -- Stream the Rust replay without buffering.
open my $fh, '<', $results or croak "Rust results $results: $!";
my %seen;
while ( my $line = <$fh> ) {
    chomp $line;
    my ( $tag, $type, $id, $case, $args, $bits, $status, $field ) = split /\t/xms, $line;
    next if $tag ne 'R' || $id > $#names;
    my $name = $names[$id] . ( $type eq 'f32' ? '_f32' : q{} );
    my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
    my $call = Math::RiceMath::Steam->can($name);
    ok( $call, "$name exists" ) or next;
    if ($status) {
        my $error = dies { $call->(@args) };
        my $class = ( $status % 256 ) == 1 ? 'InvalidInput' : 'OutOfRange';
        isa_ok( $error,
            [ "Math::RiceMath::Steam::Error::$class", 'Math::RiceMath::Steam::Error' ] );
        is( $error->status, $status, "$name status" );
        is( $error->field,  $field,  "$name field" );
        next;
    }
    my $value  = $call->(@args);
    my @got    = ref $value ? @{$value}{@fields} : ($value);
    my @want   = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $bits;
    my $format = $type eq 'f32' ? 'f' : 'd';
    is( [ map { unpack 'H*', pack $format, $_ } @got ],
        [ map { unpack 'H*', pack $format, $_ } @want ],
        "$name Rust bits $case"
    );
    $seen{$name}++;
}
close $fh or croak "Rust results: $!";
ok( ( $seen{$_} // 0 ) >= 2, "$_ has two valid inputs" ) for @exports;

# Given invalid inputs in every module, when called, then detail fields survive the exception.
for my $case (
    [ b23_pressure                    => 0 ],
    [ thermal_conductivity_background => -1, 300 ],
    [ region1                         =>  0, 300 ],
    [ region2                         =>  0, 700 ],
    [ saturation_pressure             => 0 ],
    [ region3                         => 0, 650 ]
    )
{
    my ( $name, @args ) = @{$case};
    my $error = dies { Math::RiceMath::Steam->can($name)->(@args) };
    isa_ok( $error, ['Math::RiceMath::Steam::Error::InvalidInput'] );
    is( $error->kind,      1,               "$name kind" );
    is( $error->kind_name, 'invalid_input', "$name kind name" );
    is( $error->position,  0,               "$name position" );
    is( $error->reason,
        $name eq 'thermal_conductivity_background'
        ? 'must be finite and at least 0'
        : 'must be finite and greater than 0',
        "$name reason"
    );
    is( $error->expected, undef, "$name absent numeric detail" );
    like( "$error", qr/invalid_input/xms, "$name string message" );
}

# Given synthetic C details, when converted, then errors preserve set fields.
for my $kind ( 1 .. 6 ) {
    my $detail = Math::RiceMath::Steam::FFI::Detail->new(
        code           => $kind,
        set            => 31,
        expected       => 7,
        found          => 8,
        index          => 9,
        expected_value => 1.5,
        found_value    => 2.5
    );
    my $error = dies { Math::RiceMath::Steam::Error->from_detail($detail) };
    isa_ok( $error,
        [ 'Math::RiceMath::Steam::Error::' . $Math::RiceMath::Steam::Error::KINDS[$kind] ] );
    is( [ map { $error->$_ } qw(expected found index expected_value found_value) ],
        [ 7, 8, 9, 1.5, 2.5 ],
        'set bits preserve numbers'
    );
    is( $error->position, undef, 'unnamed position' );
}
my $argument_error = dies { Math::RiceMath::Steam::region1( 3, 0 ) };
is( $argument_error->position, 1,   'second argument position' );
is( $argument_error->field,    't', 'second argument field' );
like( dies { Math::RiceMath::Steam::region1(3) }, qr/expects/xms, 'arity checked' );

# Given the public exports, when POD is read, then each name is documented.
open my $pod, '<', $INC{'Math/RiceMath/Steam.pm'} or croak "POD: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod or croak "POD: $!";
$text = ( split /__END__/xms, $text, 2 )[1];
like( $text, qr/\Q$_\E/xms, "$_ POD" ) for @exports;
done_testing;

1;
