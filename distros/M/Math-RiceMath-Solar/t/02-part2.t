package main;

use 5.020;
use strict;
use warnings;
use Test2::V0;
use Carp    qw(croak);
use FindBin qw($Bin);

plan( skip_all => 'repository checkout required' )
    if !defined $ENV{RICEMATH_SOLAR_RESULTS} && !-e "$Bin/../../.git";
use Math::RiceMath::Solar ();

my @names = qw(cos_angle_of_incidence relative_air_mass absolute_air_mass
    extraterrestrial_irradiance haurwitz_ghi ineichen_perez clearness_index
    erbs_diffuse_fraction erbs isotropic_sky_diffuse ground_diffuse beam_component
    hay_davies_sky_diffuse ashrae_iam martin_ruiz_iam physical_iam
    sandia_module_temperature sandia_cell_temperature faiman_temperature pvsyst_temperature
    ross_temperature noct_simple_temperature generic_linear_temperature boland_diffuse_fraction
    boland orgill_hollands_diffuse_fraction orgill_hollands closure_dni closure_ghi closure_dhi
    clearsky_index tracker_ideal_rotation tracker_rotation tracker_surface profile_angle
    masking_angle row_shaded_fraction masked_sky_view_factor);
my %wanted  = map      { $_ => 1 } @names[ 0 .. 8, 16 .. 37 ];
my @exports = sort map { ( $_, "${_}_f32" ) } keys %wanted;
is( [ sort @Math::RiceMath::Solar::EXPORT_OK ], \@exports, 'all 62 exports' );

sub native_replay {

    # Given the gate's native Rust run, compare bits, not rounded decimal values.
    my $results = $ENV{RICEMATH_SOLAR_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
    open my $input, '<', $results or croak "Cannot read native results: $!";
    my @lines = <$input>;
    close $input or croak "Cannot close native results: $!";
    my ( %seen, %count );
    for my $line (@lines) {
        my ( $tag, $precision, $number, $case, $args, $bits, $status ) = split /\t/xms, $line;
        next if $tag ne 'R' || $status || $number < 5;
        my $base = $names[ $number - 5 ];
        next if !defined $base || !$wanted{$base};
        my $name = $base . ( $precision eq 'f32' ? '_f32' : q{} );
        next if ( $count{$name} // 0 ) >= 2 || $seen{"$name:$args"}++;
        my @args  = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
        my $value = Math::RiceMath::Solar->can($name)->(@args);
        my @fields
            = $base eq 'tracker_surface' ? qw(surface_tilt surface_azimuth) : qw(ghi dni dhi);
        my @values   = ref $value eq 'HASH' ? @{$value}{@fields} : ($value);
        my @expected = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $bits;
        my $format   = $precision eq 'f32' ? 'f' : 'd';
        is( [ map { unpack 'H*', pack $format, $_ } @values ],
            [ map { unpack 'H*', pack $format, $_ } @expected ],
            "$name Rust bits: $case"
        );
        $count{$name}++;
    }
    is( \%count,
        { map { $_ => 2 } @exports },
        'two distinct valid inputs per function and precision'
    );
    return;
}
native_replay();

for my $case (
    [ ross_temperature  => [ -1, 20, 45 ],  'poa_global', 0 ],
    [ haurwitz_ghi      => [-1],            'zenith',     0 ],
    [ clearness_index   => [ 500, 30, -1 ], 'dni_extra',  2 ],
    [ absolute_air_mass => [ 1, -1 ],       'pressure',   1 ],
    )
{
    for my $suffix ( q{}, '_f32' ) {
        my ( $name, $args, $field, $position ) = @{$case};
        my $error = dies { Math::RiceMath::Solar->can("$name$suffix")->( @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::Solar::Error::InvalidInput'] );
        is( [ map { $error->$_() } qw(status kind kind_name field position) ],
            [ 1 + 256 * ( $position + 1 ), 1, 'invalid_input', $field, $position ],
            'C detail fields'
        );
        ok( length $error->reason, 'reason present' );
        like( "$error", qr/invalid_input/xms, 'string message' );
        is( $error->expected, undef, 'unset numeric detail' );
    }
}
like(
    dies { Math::RiceMath::Solar::relative_air_mass() },
    qr/Expected[ ]1[ ]arguments/xms,
    'arity checked'
);
my $no_value = dies { Math::RiceMath::Solar::relative_air_mass(91) };
isa_ok( $no_value, ['Math::RiceMath::Solar::Error::NoValue'] );
is( $no_value->position, undef,                                  'no argument for NoValue' );
is( $no_value->reason,   'the zenith angle is above 90 degrees', 'exact core reason' );
ok( lives { Math::RiceMath::Solar::relative_air_mass(30) }, 'success after error' );

open my $module, '<', "$Bin/../lib/Math/RiceMath/Solar.pm" or croak "Cannot read POD: $!";
my $pod = do { local $/ = undef; <$module> };
close $module or croak "Cannot close POD: $!";
for my $name (@exports) {
    like( $pod, qr/^\h{4}[^\n]*\b\Q$name\E\b/xms, "$name has POD" );
}
{
    local $ENV{RICEMATH_SOLAR_LIB} = "$Bin/nonexistent-library";
    my $missing = dies { Math::RiceMath::Solar::FFI::library() };
    isa_ok( $missing, ['Math::RiceMath::Solar::Error::LibraryNotFound'] );
    like( "$missing", qr/nonexistent-library/xms,    'override path in message' );
    like( "$missing", qr/libricemath_solar_capi/xms, 'platform filename in message' );
}
{
    local $ENV{RICEMATH_SOLAR_LIB} = undef;
    ok( -f Math::RiceMath::Solar::FFI::library(), 'repository default library exists' );
}
my $detail  = Math::RiceMath::Solar::FFI::Detail->new;
my @numbers = qw(expected found index expected_value found_value);
for my $index ( 0 .. 4 ) {
    $detail->set( 1 << $index );
    $detail->$_(7) for @numbers;
    my $error = Math::RiceMath::Solar::Error->from_detail( 1, $detail );
    is( [ map { $error->$_() } @numbers ],
        [ map { $_ == $index ? 7 : undef } 0 .. 4 ],
        'only marked numbers exposed'
    );
}
for my $kind ( 1 .. 5 ) {
    my @classes = qw(InvalidInput NoValue NullPointer Panic UnknownError);
    isa_ok(
        Math::RiceMath::Solar::Error->from_detail( $kind, $detail ),
        [ 'Math::RiceMath::Solar::Error::' . $classes[ $kind - 1 ] ]
    );
}
done_testing;
1;
