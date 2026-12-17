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

# Number in the function list of the native replay file, and the shape of its flat arguments.
my %number = (
    julian_day                        => 0,
    unix_to_julian_day                => 1,
    spa_geocentric                    => 2,
    spa_topocentric                   => 3,
    solar_position                    => 4,
    isotropic_sky_diffuse             => 14,
    ground_diffuse                    => 15,
    beam_component                    => 16,
    hay_davies_sky_diffuse            => 17,
    ashrae_iam                        => 18,
    martin_ruiz_iam                   => 19,
    physical_iam                      => 20,
    schlick_iam                       => 43,
    sapm_iam                          => 44,
    table_iam                         => 45,
    sun_rise_transit_set              => 46,
    hour_angle                        => 47,
    analytic_sun_position             => 48,
    sunset_hour_angle                 => 49,
    daily_extraterrestrial_horizontal => 50,
    reindl_sky_diffuse                => 51,
    klucher_sky_diffuse               => 52,
    king_sky_diffuse                  => 53,
);
my %base     = reverse %number;
my %only_f64 = map { $_ => 1 } qw(julian_day unix_to_julian_day spa_geocentric spa_topocentric
    solar_position sun_rise_transit_set);
my %fields = (
    spa_geocentric => [
        qw(heliocentric_longitude heliocentric_latitude radius_vector nutation_longitude
            nutation_obliquity true_obliquity apparent_longitude apparent_sidereal_time
            right_ascension declination equation_of_time)
    ],
    spa_topocentric =>
        [qw(hour_angle right_ascension declination elevation_uncorrected elevation zenith azimuth)],
    sun_rise_transit_set  => [qw(transit sunrise sunset)],
    analytic_sun_position => [qw(zenith azimuth)],
);
$fields{solar_position} = $fields{spa_topocentric};
my @site = qw(latitude longitude elevation pressure temperature atmospheric_refraction);

sub call_arguments {
    my ( $name, @flat ) = @_;
    my $make = sub {
        my @v = @_;
        return { map { $site[$_] => $v[$_] } 0 .. 5 };
    };
    if ( $name eq 'spa_topocentric' ) {
        my @geo = splice @flat, 0, 11;
        my %geo = map { $fields{spa_geocentric}[$_] => $geo[$_] } 0 .. 10;
        return ( \%geo, $make->(@flat) );
    }
    return ( @flat[ 0, 1 ], $make->( @flat[ 2 .. 7 ] ) )
        if $name =~ /\A(?:solar_position|sun_rise_transit_set)\z/xms;
    return ( $flat[0], [ @flat[ 1 .. 6 ] ] ) if $name eq 'sapm_iam';
    if ( $name eq 'table_iam' ) {
        my ( $aoi, @rest ) = @flat;
        my $half = @rest / 2;
        return ( $aoi, [ @rest[ 0 .. $half - 1 ] ], [ @rest[ $half .. $#rest ] ] );
    }
    return @flat;
}

sub native_replay {

    # The expected bits come from one run of the Rust core: the gate writes them to this file.
    my $results = $ENV{RICEMATH_SOLAR_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
    open my $input, '<', $results or croak "Cannot read native results: $!";
    my @lines = <$input>;
    close $input or croak "Cannot close native results: $!";
    my ( %seen, %count );
    for my $line (@lines) {
        my ( $tag, $precision, $number, $case, $args, $bits, $status ) = split /\t/xms, $line;
        next if $tag ne 'R' || $status;
        my $base = $base{ $number // q{} } // next;
        next if $precision eq 'f32' && $only_f64{$base};
        my $name = $base . ( $precision eq 'f32' ? '_f32' : q{} );
        next if ( $count{$name} // 0 ) >= 2 || $seen{"$name:$args"}++;
        my @args  = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
        my $value = Math::RiceMath::Solar->can($name)->( call_arguments( $base, @args ) );
        my @values
            = ref $value eq 'HASH' ? @{$value}{ @{ $fields{$base} } } : ($value);
        my @expected = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $bits;
        my $format   = $precision eq 'f32' ? 'f' : 'd';
        is( [ map { unpack 'H*', pack $format, $_ } @values ],
            [ map { unpack 'H*', pack $format, $_ } @expected ],
            "$name Rust bits: $case"
        );
        $count{$name}++;
    }
    my @all = map { ( $_, $only_f64{$_} ? () : "${_}_f32" ) } keys %number;
    is( \%count, { map { $_ => 2 } @all }, 'two distinct valid inputs per function and precision' );
    return;
}
native_replay();

my $nan = 9**9**9 - 9**9**9;
for my $case (
    [ time_julian_day => 'julian_day',            [ 2024, 13, 1 ], 'month',        1 ],
    [ iam             => 'schlick_iam',           [$nan],          'aoi',          0 ],
    [ position        => 'sunset_hour_angle',     [ $nan, 10 ],    'latitude',     0 ],
    [ spa_geocentric  => 'spa_geocentric',        [ $nan, 67 ],    'jd',           0 ],
    [ transposition   => 'isotropic_sky_diffuse', [ $nan, 100 ],   'surface_tilt', 0 ],
    )
{
    my ( $module, $name, $args, $field, $position ) = @{$case};
    my $error = dies { Math::RiceMath::Solar->can($name)->( @{$args} ) };
    isa_ok( $error, ['Math::RiceMath::Solar::Error::InvalidInput'], "$module error class" );
    is( [ map { $error->$_() } qw(status kind kind_name field position) ],
        [ 1 + 256 * ( $position + 1 ), 1, 'invalid_input', $field, $position ],
        "$module C detail fields"
    );
    ok( length $error->reason, "$module reason present" );
}
like( dies { Math::RiceMath::Solar::ashrae_iam(1) }, qr/Expected[ ]2[ ]arguments/xms, 'arity' );
like(
    dies { Math::RiceMath::Solar::table_iam( 1, 2, [1] ) },
    qr/array[ ]reference/xms,
    'array checked'
);

open my $module, '<', "$Bin/../lib/Math/RiceMath/Solar.pm" or croak "Cannot read POD: $!";
my $pod = do { local $/ = undef; <$module> };
close $module or croak "Cannot close POD: $!";
for my $name ( @Math::RiceMath::Solar::EXPORT_OK, @Math::RiceMath::Solar::EXPORT_PART3 ) {
    like( $pod, qr/^\h{4}[^\n]*\b\Q$name\E\b/xms, "$name has POD" );
}
done_testing;
1;
