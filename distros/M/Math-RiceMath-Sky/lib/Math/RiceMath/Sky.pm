package Math::RiceMath::Sky;

use strict;
use warnings;

use Carp qw(croak);
use Exporter 'import';
use Math::RiceMath::Sky::Error;
use Math::RiceMath::Sky::FFI qw(ffi record_class fields_of);

our $VERSION = 'v0.1.2';

# Public function table: name, C symbol, argument names, result ('double' or a record layout).
my @TABLE = (
    [ mean_obliquity => 'rm_sky_mean_obliquity', 'jd_tt', 'double' ],
    [ nutation       => 'rm_sky_nutation',       'jd_tt', 'Nutation' ],
    [   ecliptic_to_equatorial => 'rm_sky_ecliptic_to_equatorial',
        'longitude latitude obliquity', 'Equatorial'
    ],
    [   equatorial_to_ecliptic => 'rm_sky_equatorial_to_ecliptic',
        'right_ascension declination obliquity', 'Ecliptic'
    ],
    [   equatorial_to_horizontal => 'rm_sky_equatorial_to_horizontal',
        'hour_angle declination latitude', 'Horizontal'
    ],
    [   horizontal_to_equatorial => 'rm_sky_horizontal_to_equatorial',
        'azimuth altitude latitude', 'HourAngleDeclination'
    ],
    [   parallactic_angle => 'rm_sky_parallactic_angle',
        'hour_angle declination latitude', 'double'
    ],
    [ greenwich_mean_sidereal_time => 'rm_sky_greenwich_mean_sidereal_time', 'jd_ut1', 'double' ],
    [   greenwich_apparent_sidereal_time => 'rm_sky_greenwich_apparent_sidereal_time',
        'jd_ut1 jd_tt', 'double'
    ],
    [ angular_separation => 'rm_sky_angular_separation', 'ra1 dec1 ra2 dec2', 'double' ],
    [   precess_equatorial => 'rm_sky_precess_equatorial',
        'right_ascension declination jd_tt_from jd_tt_to', 'Equatorial'
    ],
    [   equatorial_to_galactic => 'rm_sky_equatorial_to_galactic',
        'right_ascension declination', 'Galactic'
    ],
    [   galactic_to_equatorial => 'rm_sky_galactic_to_equatorial',
        'longitude latitude', 'Equatorial'
    ],
    [   phase_angle => 'rm_sky_phase_angle',
        'elongation sun_distance_km moon_distance_km', 'double'
    ],
    [ illuminated_fraction => 'rm_sky_illuminated_fraction', 'phase_angle', 'double' ],
    [   bright_limb_angle => 'rm_sky_bright_limb_angle',
        'sun_right_ascension sun_declination moon_right_ascension moon_declination',
        'double'
    ],
    [ geocentric_observer => 'rm_sky_geocentric_observer', 'latitude height_m', 'Observer' ],
    [   topocentric_equatorial => 'rm_sky_topocentric_equatorial',
        'right_ascension declination distance_km latitude height_m local_sidereal_time',
        'Equatorial'
    ],
    [   refraction_from_apparent => 'rm_sky_refraction_from_apparent',
        'altitude pressure_hpa temperature_c', 'double'
    ],
    [   refraction_from_true => 'rm_sky_refraction_from_true',
        'altitude pressure_hpa temperature_c', 'double'
    ],
    [   rise_transit_set => 'rm_sky_rise_transit_set',
        'jd_ut1_start delta_t latitude longitude body', 'DayEvents'
    ],

    # Part 3: name | ordered arguments (default double) | result.
    (   map { [ $_->[0], 'rm_sky_' . $_->[0], @{$_}[ 1 .. 2 ] ] }
            map { [ split /[|]/msx ] } split /\n/msx, <<'FUNCTIONS'
julian_day|year:sint32 month:uint32 day|double
calendar_date|jd|CalendarDate
delta_t|year|double
tt_from_ut1|jd_ut1 delta_t|double
ut1_from_tt|jd_tt delta_t|double
day_of_week|jd|uint32
day_of_year|year:sint32 month:uint32 day:uint32|uint32
gregorian_easter|year:sint32|MonthDay
jd_from_unix|seconds|double
unix_from_jd|jd|double
moon_position|jd_tt|MoonPosition
moon_topocentric|jd_ut1 delta_t latitude longitude height_m|Equatorial
moon_horizontal|jd_ut1 delta_t latitude longitude height_m|Horizontal
moon_rise_set|jd_ut1_start delta_t latitude longitude|DayEvents
sun_position|jd_tt|SunPosition
equation_of_time|jd_tt|double
sun_hour_angle|jd_ut1 delta_t longitude|double
sun_horizontal|jd_ut1 delta_t latitude longitude|Horizontal
moon_illumination|jd_tt|MoonIllumination
next_moon_quarter|jd_tt|MoonQuarter
next_moon_apsis|jd_tt|MoonApsis
next_moon_node|jd_tt|MoonNode
lunar_shadow_radii|jd_tt|ShadowRadii
next_lunar_eclipse|jd_tt|LunarEclipse
next_solar_eclipse|jd_tt|SolarEclipse
sun_rise_set|jd_ut1_start delta_t latitude longitude|DayEvents
twilight|jd_ut1_start delta_t latitude longitude kind:sint32|DayEvents
next_solar_longitude|jd_tt longitude|double
equinox_solstice|year:sint32 k:uint32|double
FUNCTIONS
    ),
);

my %SCALAR = ( double => 1, uint32 => 1 );

our @EXPORT_OK = map { $_->[0] } @TABLE;

sub _error_of {
    my ($detail) = @_;
    my $code     = $detail->code;
    my $kind     = $code & 255;
    my $name     = Math::RiceMath::Sky::Error->kind_name_of($kind);
    my $class    = 'Math::RiceMath::Sky::Error::' . join q{}, map {ucfirst} split /_/msx, $name;
    $class = 'Math::RiceMath::Sky::Error::UnknownError'
        if !$class->isa('Math::RiceMath::Sky::Error');
    my %f = (
        status    => $code,
        kind      => $kind,
        kind_name => $name,
        field     => ( split /\0/msx, $detail->field,  2 )[0],
        reason    => ( split /\0/msx, $detail->reason, 2 )[0],
        position  => $code >= 256 ? ( $code >> 8 ) - 1 : undef,
    );
    my $present = $detail->set;
    my @bits    = (
        [ 1,  'expected' ],
        [ 2,  'found' ],
        [ 4,  'index' ],
        [ 8,  'expected_value' ],
        [ 16, 'found_value' ]
    );

    for my $bit (@bits) {
        my $method = $bit->[1];
        $f{$method} = $detail->$method if $present & $bit->[0];
    }
    return ( $class, %f );
}

# A Perl code ref as the C callback: returns (ra, dec, standard_altitude). A die is kept,
# the closure writes NaN, and the call throws the kept exception again.
sub _body_closure {
    my ( $ffi, $body, $saved ) = @_;
    croak 'body must be a code ref' if ref $body ne 'CODE';
    return $ffi->closure(
        sub {
            my ( undef, $jd_tt, $out ) = @_;
            my @state;
            my $ok = eval { @state = $body->($jd_tt); 1 };
            if ( !$ok ) {
                ${$saved} = $@;
                @state = ( ( 'NaN' + 0 ) x 3 );
            }
            return 1 if @state != 3;
            my $packed = pack 'd3', @state[ 0 .. 2 ];
            require FFI::Platypus::Memory;
            require FFI::Platypus::Buffer;
            my ( $ptr, $size ) = FFI::Platypus::Buffer::scalar_to_buffer($packed);
            FFI::Platypus::Memory::memcpy( $out, $ptr, $size );
            return 0;
        }
    );
}

sub _make {
    my ( $name, $c_name, $arg_text, $result ) = @_;
    my @spec   = map { [ split /:/msx ] } split /\s+/msx, $arg_text;
    my @names  = map { $_->[0] } @spec;
    my $is_cb  = $names[-1] eq 'body';
    my @in     = map { $_->[1] // 'double' } grep { $_->[0] ne 'body' } @spec;
    my $scalar = exists $SCALAR{$result};
    my $easter = $name eq 'gregorian_easter';
    my $shadow = $name eq 'lunar_shadow_radii';
    my @out_ty
        = $easter ? ( 'uint32*', 'uint32*' )
        : $shadow ? ( 'double*', 'double*' )
        : $scalar ? $result . q{*}
        :           'rec_' . $result . q{*};
    my $function;
    return sub {
        croak "$name: expected " . scalar(@names) . ' arguments' if @_ != @names;
        my @args = @_;
        my $ffi  = ffi();
        $function
            //= $ffi->function( $c_name =>
                [ @in, ( $is_cb ? ( 'body_fn', 'opaque' ) : () ), @out_ty, 'rec_Detail*' ] =>
                'int' );
        my ( $saved, @cb );
        if ($is_cb) {
            my $body = pop @args;
            @cb = ( _body_closure( $ffi, $body, \$saved ), undef );
        }
        my $detail = record_class('Detail')->new;
        my $out    = $scalar ? 0 : record_class($result)->new;
        my ( $month, $day )      = ( 0, 0 );
        my ( $umbra, $penumbra ) = ( 0, 0 );
        my @outputs
            = $easter ? ( \$month, \$day )
            : $shadow ? ( \$umbra, \$penumbra )
            : ( $scalar ? \$out : $out );
        my $code = $function->( @args, @cb, @outputs, $detail );
        die $saved           if defined $saved;    ## no critic (ErrorHandling::RequireCarping) -- preserve callback exception
        _throw_args($detail) if $code != 0;
        return { month => $month, day      => $day }      if $easter;
        return { umbra => $umbra, penumbra => $penumbra } if $shadow;
        return $out if $scalar;
        return { map { $_ => $out->$_ } fields_of($result) };
    };
}

sub _throw_args {
    my ($detail) = @_;
    my ( $class, %f ) = _error_of($detail);
    die $class->new(%f);    ## no critic (ErrorHandling::RequireCarping) -- throw structured exception
}

for my $row (@TABLE) {
    my $code = _make( @{$row} );
    no strict 'refs';       ## no critic (TestingAndDebugging::ProhibitNoStrict) -- table install
    *{ $row->[0] } = $code;
}

1;

__END__

=head1 NAME

Math::RiceMath::Sky - astronomy calculations for time, coordinates, the Sun and Moon, and sky events

=head1 VERSION

This document describes version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Sky qw(julian_day mean_obliquity sun_position);
    my $jd = julian_day(2024, 3, 20.0);
    my $tt = $jd + 69.0 / 86400;
    printf "UT1 start: %.1f\n", $jd;
    printf "Mean obliquity: %.6f rad\n", mean_obliquity($tt);
    my $sun = sun_position($tt);
    printf "Sun distance: %.6f au\n", $sun->{distance};

=head1 DESCRIPTION

This module calculates calendar dates, time scales and sky coordinates. It calculates Sun and Moon positions, illumination, rise and set times, twilight, lunar events, eclipses and seasons. It calls the verified Rust core through the C<ricemath-sky-capi> C shared library with L<FFI::Platypus>. It reads no ephemeris file and needs no network for calculations.

Get a prebuilt C library from L<https://github.com/ricemath/ricemath-sky/releases>. Set C<RICEMATH_SKY_LIB> to its absolute path if needed. Results are numbers or hash references. Hash keys match the C result fields.

=head1 INSTALLATION

Use Perl 5.20 or later and L<FFI::Platypus> 2.00 or later. First install the prebuilt C<ricemath-sky-capi> shared library from L<https://github.com/ricemath/ricemath-sky/releases>. Put it in a system library path, or set C<RICEMATH_SKY_LIB> to its absolute path. Then install the Perl module:

    cpanm Math::RiceMath::Sky

The Perl distribution does not contain the C library. Library names are C<libricemath_sky_capi.so> on Linux, C<libricemath_sky_capi.dylib> on macOS, and C<ricemath_sky_capi.dll> or C<libricemath_sky_capi.dll> on Windows. A missing library throws C<Math::RiceMath::Sky::Error::LibraryNotFound>.

=head1 EXPORTS

Nothing is exported by default. C<@EXPORT_OK> contains the 50 functions below. Name the functions on the import line:

    use Math::RiceMath::Sky qw(julian_day sun_position);

You can also call a function by its full name, such as C<Math::RiceMath::Sky::julian_day(2024, 3, 20.0)>.

=head1 FUNCTIONS

Arguments are positional. Give the exact number of arguments. All real inputs must be finite. Angles are radians. Longitude is positive east. Right ascension, azimuth and sidereal time are in C<[0, 2*pi)>. Azimuth starts at north and increases towards east. Latitude-type coordinates are in C<[-pi/2, pi/2]>. TT and UT1 Julian days are not UTC. Delta T is TT minus UT1, in seconds. J2000.0 is Julian day 2451545.0. The model range is within 365250 days of it.

Each function throws C<Math::RiceMath::Sky::Error::InvalidInput> if an input breaks its limits. Each can also throw the loader or C boundary errors in L</ERRORS>. A wrong argument count throws an ordinary Perl exception. The short error names below are subclasses of C<Math::RiceMath::Sky::Error>. Examples assume that you import the named function.

=head2 angular_separation

Tells you how far apart two points on the sky are, as an angle. Call: C<angular_separation( $ra1, $dec1, $ra2, $dec2 )>. C<ra1> (number, rad): right ascensions of the two points, in radians. Any finite number. C<ra2> (number, rad): right ascensions of the two points, in radians. Any finite number. C<dec1> (number, rad): declinations of the two points, in radians. From -pi/2 to pi/2. C<dec2> (number, rad): declinations of the two points, in radians. From -pi/2 to pi/2. Returns a number: the angle between the two points, in radians, from 0 to pi. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.6f rad\n", angular_separation( 1.0, 0.2, 1.1, 0.3 );

=head2 ecliptic_to_equatorial

Changes a place on the sky from ecliptic coordinates to right ascension and declination. Call: C<ecliptic_to_equatorial( $longitude, $latitude, $obliquity )>. C<longitude> (number, rad): ecliptic longitude, in radians. Any finite number. C<latitude> (number, rad): ecliptic latitude, in radians. From -pi/2 to pi/2. C<obliquity> (number, rad): tilt of the axis, in radians. From -pi/2 to pi/2. Use C<mean_obliquity>. Returns a hash reference with C<right_ascension> (0 up to 2 pi) and C<declination>, in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $e = ecliptic_to_equatorial( 1.0, 0.1, 0.409 );
    printf "%.6f %.6f rad\n", @{$e}{qw(right_ascension declination)};

=head2 equatorial_to_horizontal

Tells you where in your own sky a body is: its compass direction and its height above the horizon. Call: C<equatorial_to_horizontal( $hour_angle, $declination, $latitude )>. C<hour_angle> (number, rad): hour angle of the body, in radians. Any finite number. C<declination> (number, rad): declination of the body, in radians. From -pi/2 to pi/2. C<latitude> (number, rad): latitude of the observer, in radians. From -pi/2 to pi/2. Returns a hash reference with C<azimuth> (0 up to 2 pi, from the north to the east) and C<altitude>, in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $h = equatorial_to_horizontal( 0.5, 0.2, 0.9 );
    printf "%.6f %.6f rad\n", @{$h}{qw(azimuth altitude)};

=head2 greenwich_apparent_sidereal_time

Tells you the star time at Greenwich with the wobble of the axis included. Call: C<greenwich_apparent_sidereal_time( $jd_ut1, $jd_tt )>. C<jd_ut1> (number, days): Julian day in UT1, in days. Within 365250 days of J2000.0. C<jd_tt> (number, days): the same instant in TT, in days. Within 365250 days of J2000.0. Returns a number: the apparent sidereal time at Greenwich, in radians, from 0 up to 2 pi. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.6f rad\n", greenwich_apparent_sidereal_time( 2460389.5, 2460389.5 + 69.0 / 86400 );

=head2 greenwich_mean_sidereal_time

Tells you which part of the sky is on the meridian at Greenwich, in star time. Call: C<greenwich_mean_sidereal_time( $jd_ut1 )>. C<jd_ut1> (number, days): Julian day in UT1, in days. Within 365250 days of J2000.0. Returns a number: the mean sidereal time at Greenwich, in radians, from 0 up to 2 pi. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.6f rad\n", greenwich_mean_sidereal_time(2460389.5);

=head2 mean_obliquity

Tells you the tilt of the Earth's axis at a given time. Call: C<mean_obliquity( $jd_tt )>. C<jd_tt> (number, days): Julian day in TT, in days. Within 365250 days of J2000.0. Returns a number: the mean tilt of the axis, in radians. It is about 0.409 radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.6f rad\n", mean_obliquity(2460389.5);

=head2 nutation

Tells you how much the Earth's axis wobbles at a given time. Call: C<nutation( $jd_tt )>. C<jd_tt> (number, days): Julian day in TT, in days. Within 365250 days of J2000.0. Returns a hash reference with C<longitude> and C<obliquity>, both small angles in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $n = nutation(2460389.5);
    printf "%.8f %.8f rad\n", @{$n}{qw(longitude obliquity)};

=head2 bright_limb_angle

Tells you which way the lit edge of the Moon points in the sky. Call: C<bright_limb_angle( $sun_right_ascension, $sun_declination, $moon_right_ascension, $moon_declination )>. C<sun_right_ascension> (number, rad): right ascension of the Sun, in radians. Any finite number. C<sun_declination> (number, rad): declination of the Sun, in radians. From -pi/2 to pi/2. C<moon_right_ascension> (number, rad): right ascension of the Moon, in radians. Any finite number. C<moon_declination> (number, rad): declination of the Moon, in radians. From -pi/2 to pi/2. Returns a number: the angle of the lit edge, in radians. It is measured from the north point of the Moon to the east. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.6f rad\n", bright_limb_angle( 1.0, 0.2, 1.5, 0.1 );

=head2 illuminated_fraction

Tells you how much of the Moon's face is lit, from 0 (dark) to 1 (fully lit). Call: C<illuminated_fraction( $phase_angle )>. C<phase_angle> (number, rad): phase angle, in radians. From 0 to pi. Returns a number: the lit fraction, from 0 to 1. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.6f\n", illuminated_fraction(1.0);

=head2 phase_angle

Tells you the angle Sun-Moon-Earth, seen from the Moon. Call: C<phase_angle( $elongation, $sun_distance_km, $moon_distance_km )>. C<elongation> (number, rad): angle between the Sun and the Moon in the sky, in radians. From 0 to pi. C<sun_distance_km> (number, km): distance from the Earth to the Sun, in kilometres. Above 0. C<moon_distance_km> (number, km): distance from the Earth to the Moon, in kilometres. Above 0. Returns a number: the phase angle, in radians, from 0 to pi. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.6f rad\n", phase_angle( 1.0, 149597870.7, 384400.0 );

=head2 moon_position

Tells you where the Moon is on the sky at a given time, and how far away it is. Call: C<moon_position( $jd_tt )>. C<jd_tt> (number, days): Julian day in TT, in days. Within 365250 days of J2000.0. Returns a hash reference with ecliptic C<longitude>, C<latitude> and C<apparent_longitude>, C<right_ascension>, C<declination>, C<parallax> (all in radians) and C<distance> (in kilometres). The error is about 10 arcseconds. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $m = moon_position(2460389.5);
    printf "%.1f km\n", $m->{distance};

=head2 moon_rise_set

Tells you when the Moon rises, when it is highest and when it sets on a given day at a given place. Call: C<moon_rise_set( $jd_ut1_start, $delta_t, $latitude, $longitude )>. C<jd_ut1_start> (number, days): start of the day, as a UT1 Julian day. Within 365250 days of J2000.0. C<delta_t> (number, s): TT minus UT1, in seconds. At most 1000000 in size. C<latitude> (number, rad): geodetic latitude, in radians. From -pi/2 to pi/2. C<longitude> (number, rad): longitude, in radians. East is positive. At most 2 pi in size. Returns a hash reference with C<rise>, C<transit> and C<set> (UT1 Julian days, in days) and the flags C<has_rise>, C<has_transit> and C<has_set> (1 or 0). A missing event has flag 0 and the time NaN. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits. C<NoValue> reports an invalid body state.

    my $e = moon_rise_set( 2460389.5, 69.0, 0.9, 0.0 );
    printf "%d %d %d\n", @{$e}{qw(has_rise has_transit has_set)};

=head2 geocentric_observer

Tells you where an observer stands, as seen from the centre of the Earth. Call: C<geocentric_observer( $latitude, $height_m )>. C<latitude> (number, rad): geodetic latitude, in radians. From -pi/2 to pi/2. C<height_m> (number, m): height above the reference ellipsoid, in metres. From -10000 to 100000. Returns a hash reference with C<rho_sin> and C<rho_cos>. They are lengths in units of the equatorial radius of the Earth. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $o = geocentric_observer( 0.9, 100.0 );
    printf "%.6f %.6f\n", @{$o}{qw(rho_sin rho_cos)};

=head2 topocentric_equatorial

Tells you where a near body, such as the Moon, appears from your place, and not from the centre of the Earth. Call: C<topocentric_equatorial( $right_ascension, $declination, $distance_km, $latitude, $height_m, $local_sidereal_time )>. C<right_ascension> (number, rad): right ascension seen from the centre of the Earth, in radians. Any finite number. C<declination> (number, rad): declination seen from the centre of the Earth, in radians. From -pi/2 to pi/2. C<distance_km> (number, km): distance of the body, in kilometres. It must be above 0. C<latitude> (number, rad): geodetic latitude of the observer, in radians. From -pi/2 to pi/2. C<height_m> (number, m): height of the observer, in metres. From -10000 to 100000. C<local_sidereal_time> (number, rad): sidereal time at the observer, in radians. Any finite number. Returns a hash reference with the new C<right_ascension> and C<declination>, in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $t = topocentric_equatorial( 1.0, 0.2, 384400.0, 0.9, 100.0, 0.5 );
    printf "%.6f %.6f rad\n", @{$t}{qw(right_ascension declination)};

=head2 moon_illumination

Tells you how lit the Moon is at a given time. Call: C<moon_illumination( $jd_tt )>. C<jd_tt> (number, days): Julian day in TT, in days. Within 365250 days of J2000.0. Returns a hash reference with C<elongation>, C<phase_angle> (both in radians) and C<illuminated_fraction> (from 0 to 1). Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $m = moon_illumination(2460389.5);
    printf "%.6f\n", $m->{illuminated_fraction};

=head2 next_moon_quarter

Tells you the next new Moon, first quarter, full Moon or last quarter after a given time, and when it happens. Call: C<next_moon_quarter( $jd_tt )>. C<jd_tt> (number, days): Julian day in TT, in days. Within 365250 days of J2000.0. The search needs up to ten more days inside that range. Returns a hash reference with C<quarter> (integer: 0 new, 1 first quarter, 2 full, 3 last quarter) and C<jd_tt> (TT Julian day, in days). Throws C<InvalidInput> for non-finite inputs or inputs outside these limits. C<NoConvergence> reports no crossing in ten days. Sampled times must stay in the model range.

    my $q = next_moon_quarter(2460389.5);
    printf "%d %.4f\n", @{$q}{qw(quarter jd_tt)};

=head2 refraction_from_apparent

Tells you how much the air lifts a body that you see at a given height. Call: C<refraction_from_apparent( $altitude, $pressure_hpa, $temperature_c )>. C<altitude> (number, rad): the height that you see above the horizon, in radians. From -2 degrees to pi/2. C<pressure_hpa> (number, hPa): air pressure, in hectopascals. Zero or more. C<temperature_c> (number, deg C): air temperature, in degrees Celsius. Above -273. Returns a number: the lift by the air, in radians. Subtract it from apparent altitude to get true altitude. The correction is clipped to zero at the zenith. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.6f rad\n", refraction_from_apparent( 0.1, 1010.0, 10.0 );

=head2 refraction_from_true

Tells you how much the air lifts a body at a given true height. Call: C<refraction_from_true( $altitude, $pressure_hpa, $temperature_c )>. C<altitude> (number, rad): the true height above the horizon, in radians. From -2 degrees to pi/2. C<pressure_hpa> (number, hPa): air pressure, in hectopascals. Zero or more. C<temperature_c> (number, deg C): air temperature, in degrees Celsius. Above -273. Returns a number: the lift by the air, in radians. Add it to true altitude to get apparent altitude. The correction is clipped to zero at the zenith. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.6f rad\n", refraction_from_true( 0.1, 1010.0, 10.0 );

=head2 rise_transit_set

Finds when any body rises, crosses the meridian and sets in one day at one place. Call: C<rise_transit_set( $jd_ut1_start, $delta_t, $latitude, $longitude, $body )>. C<jd_ut1_start> (number, days): start of the day, as a UT1 Julian day. Within 365250 days of J2000.0. C<delta_t> (number, s): TT minus UT1, in seconds. At most 1000000 in size. C<latitude> (number, rad): geodetic latitude, in radians. From -pi/2 to pi/2. C<longitude> (number, rad): longitude, in radians. East is positive. At most 2 pi in size. C<body> (code reference): Function that gets a TT Julian day and returns the list C<(right_ascension, declination, standard_altitude)> in radians. It must return three finite numbers, with a declination of at most pi/2 in size. Returns a hash reference with C<rise>, C<transit> and C<set> (UT1 Julian days, in days) and the flags C<has_rise>, C<has_transit> and C<has_set> (1 or 0). An event that does not happen that day has flag 0 and the time NaN. This is not an error. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits. A malformed body list fails the search. Callback exceptions are thrown again unchanged after C returns. C<NoValue> reports an invalid body state.

    my $body = sub { return ( 0.5, 0.2, -0.0145 ) }; my $e = rise_transit_set( 2460389.5, 69.0, 0.9, 0.0, $body );
    printf "%d %d %d\n", @{$e}{qw(has_rise has_transit has_set)};

=head2 sun_position

Tells you where the Sun is on the sky at a given time. Call: C<sun_position( $jd_tt )>. C<jd_tt> (number, days): Julian day in TT, in days. Within 365250 days of J2000.0. Returns a hash reference with C<true_longitude>, C<apparent_longitude>, C<distance> (in astronomical units), C<right_ascension> and C<declination>. Angles are in radians. The error is about 0.01 degree. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $s = sun_position(2460389.5);
    printf "%.6f au\n", $s->{distance};

=head2 sun_rise_set

Tells you when the Sun rises, when it is highest and when it sets on a given day at a given place. Call: C<sun_rise_set( $jd_ut1_start, $delta_t, $latitude, $longitude )>. C<jd_ut1_start> (number, days): start of the day, as a UT1 Julian day. Within 365250 days of J2000.0. C<delta_t> (number, s): TT minus UT1, in seconds. At most 1000000 in size. C<latitude> (number, rad): geodetic latitude, in radians. From -pi/2 to pi/2. C<longitude> (number, rad): longitude, in radians. East is positive. At most 2 pi in size. Returns a hash reference with C<rise>, C<transit> and C<set> (UT1 Julian days, in days) and the flags C<has_rise>, C<has_transit> and C<has_set> (1 or 0). Near the poles, in polar day or night, C<rise> and C<set> can have flag 0 and the time NaN. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits. C<NoValue> reports an invalid body state.

    my $e = sun_rise_set( 2460389.5, 69.0, 0.9, 0.0 );
    printf "%.6f\n", $e->{rise};

=head2 twilight

Tells you when the sky becomes light in the morning and dark in the evening. Call: C<twilight( $jd_ut1_start, $delta_t, $latitude, $longitude, $kind )>. C<jd_ut1_start> (number, days): start of the day, as a UT1 Julian day. Within 365250 days of J2000.0. C<delta_t> (number, s): TT minus UT1, in seconds. At most 1000000 in size. C<latitude> (number, rad): geodetic latitude, in radians. From -pi/2 to pi/2. C<longitude> (number, rad): longitude, in radians. East is positive. At most 2 pi in size. C<kind> (integer): Kind of twilight. 0 civil (Sun 6 degrees below the horizon), 1 nautical (12 degrees) or 2 astronomical (18 degrees). Returns a hash reference with the same keys as C<sun_rise_set>. C<rise> is dawn, C<transit> is solar noon and C<set> is dusk. A missing event has flag 0 and the time NaN. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits. C<NoValue> reports an invalid body state.

    my $e = twilight( 2460389.5, 69.0, 0.9, 0.0, 0 );
    printf "%.6f %.6f\n", @{$e}{qw(rise set)};

=head2 calendar_date

Turns a Julian day number back into a calendar date. Call: C<calendar_date( $jd )>. C<jd> (number, days): Julian day, in days. It must give a year from -9999 to 9999. Returns a hash reference with C<year>, C<month> and C<day>. The day has the fraction of the day. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $d = calendar_date(2460389.5);
    printf "%d-%02d-%.1f\n", @{$d}{qw(year month day)};

=head2 delta_t

Tells you how much the Earth's turning differs from a perfect clock in a given year. Call: C<delta_t( $year )>. C<year> (number, years): year with a fraction (2026.5 is the middle of 2026). From -9999 to 9999. Returns a number: Delta T, in seconds (TT minus UT1). Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.2f s\n", delta_t(2024.0);

=head2 julian_day

Turns a calendar date into a Julian day number. Call: C<julian_day( $year, $month, $day )>. C<year> (integer): whole number, from -9999 to 9999. Year 0 is 1 BC. C<month> (integer): whole number, from 1 to 12. C<day> (number, days): day of the month, with the fraction of the day after the decimal point (0.5 is noon). From 1 up to, but not including, the number of days in the month plus 1. Returns a number: the Julian day, as a number of days. It has the same time scale as the date that you gave. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.1f\n", julian_day( 2024, 3, 20.0 );

=head2 tt_from_ut1

Changes a time on the Earth-turning scale (UT1) to the smooth scale (TT). Call: C<tt_from_ut1( $jd_ut1, $delta_t )>. C<jd_ut1> (number, days): Julian day in UT1, in days. Any finite number. C<delta_t> (number, s): TT minus UT1, in seconds. At most 1000000 in size. Returns a number: the Julian day in TT, in days. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.8f\n", tt_from_ut1( 2460389.5, 69.0 );

=head2 ut1_from_tt

Changes a time on the smooth scale (TT) to the Earth-turning scale (UT1). Call: C<ut1_from_tt( $jd_tt, $delta_t )>. C<jd_tt> (number, days): Julian day in TT, in days. Any finite number. C<delta_t> (number, s): TT minus UT1, in seconds. At most 1000000 in size. Returns a number: the Julian day in UT1, in days. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    printf "%.8f\n", ut1_from_tt( 2460389.5, 69.0 );

=head2 day_of_week

Finds the weekday. Call: C<day_of_week($jd)>. Julian day in calendar years -9999 through 9999. Returns an integer from 0 (Sunday) through 6 (Saturday). Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    print day_of_week(2460389.5), "\n";

=head2 day_of_year

Finds the ordinal day of a Gregorian date. Call: C<day_of_year($year, $month, $day)>. Integer year -9999 through 9999, month 1 through 12, and a valid integer day of that month. Returns an integer from 1 through 366. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    print day_of_year(2024, 3, 20), "\n";

=head2 gregorian_easter

Finds Gregorian Easter Sunday. Call: C<gregorian_easter($year)>. Integer year 1583 through 9999. Returns a hash reference with integer C<month> and C<day>. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $value = gregorian_easter(2024);
    print $value->{month}, "\n";

=head2 jd_from_unix

Converts Unix seconds to a Julian day. Call: C<jd_from_unix($seconds)>. Seconds since 1970-01-01 midnight, excluding leap seconds. The result must be in calendar years -9999 through 9999. This is not TT. Returns a number in Julian days. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    print jd_from_unix(0), "\n";

=head2 unix_from_jd

Converts a Julian day to Unix seconds. Call: C<unix_from_jd($jd)>. Julian day on the Unix calendar scale, excluding leap seconds, in calendar years -9999 through 9999. This is not TT. Returns a number in seconds since 1970-01-01 midnight. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    print unix_from_jd(2440587.5), "\n";

=head2 equatorial_to_ecliptic

Converts equatorial coordinates to ecliptic coordinates. Call: C<equatorial_to_ecliptic($right_ascension, $declination, $obliquity)>. Right ascension is any finite angle. Declination and obliquity are in C<[-pi/2, pi/2]>. Returns a hash reference with C<longitude> in C<[0, 2*pi)> and C<latitude>, in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $value = equatorial_to_ecliptic(1.0, 0.1, 0.409);
    print $value->{longitude}, "\n";

=head2 horizontal_to_equatorial

Converts a local direction to hour angle and declination. Call: C<horizontal_to_equatorial($azimuth, $altitude, $latitude)>. Azimuth is any finite angle. Altitude and geodetic latitude are in C<[-pi/2, pi/2]>. Returns a hash reference with C<hour_angle> in C<[0, 2*pi)> and C<declination>, in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $value = horizontal_to_equatorial(1.0, 0.5, 0.9);
    print $value->{hour_angle}, "\n";

=head2 parallactic_angle

Finds the angle between the celestial and local vertical directions. Call: C<parallactic_angle($hour_angle, $declination, $latitude)>. Hour angle is any finite angle, positive westward. Declination and geodetic latitude are in C<[-pi/2, pi/2]>. Returns a number in radians from atan2, in C<[-pi, pi]>. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    print parallactic_angle(0.5, 0.2, 0.9), "\n";

=head2 precess_equatorial

Moves mean equatorial coordinates between epochs. Call: C<precess_equatorial($right_ascension, $declination, $jd_tt_from, $jd_tt_to)>. Right ascension is finite. Declination is in C<[-pi/2, pi/2]>. Both TT epochs must be in the model range. Returns a hash reference with C<right_ascension> and C<declination>, in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $value = precess_equatorial(1.0, 0.1, 2451545.0, 2455197.5);
    print $value->{right_ascension}, "\n";

=head2 equatorial_to_galactic

Converts J2000 equatorial coordinates to Galactic coordinates. Call: C<equatorial_to_galactic($right_ascension, $declination)>. Right ascension is finite. Declination is in C<[-pi/2, pi/2]>. Returns a hash reference with C<longitude> in C<[0, 2*pi)> and C<latitude>, in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $value = equatorial_to_galactic(1.0, 0.1);
    print $value->{longitude}, "\n";

=head2 galactic_to_equatorial

Converts Galactic coordinates to J2000 equatorial coordinates. Call: C<galactic_to_equatorial($longitude, $latitude)>. Longitude is finite. Latitude is in C<[-pi/2, pi/2]>. Returns a hash reference with C<right_ascension> and C<declination>, in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $value = galactic_to_equatorial(1.0, 0.1);
    print $value->{right_ascension}, "\n";

=head2 equation_of_time

Finds apparent minus mean solar time. Call: C<equation_of_time($jd_tt)>. TT Julian day in the model range. Returns a number in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    print equation_of_time(2460389.5), "\n";

=head2 sun_hour_angle

Finds the westward Sun hour angle. Call: C<sun_hour_angle($jd_ut1, $delta_t, $longitude)>. UT1 Julian day and converted TT must be in the model range. Delta T has magnitude at most 1000000 seconds. East longitude is any finite angle. Returns a number in radians in C<[0, 2*pi)>. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    print sun_hour_angle(2460389.5, 69.0, 0.0), "\n";

=head2 sun_horizontal

Finds the Sun direction above a local horizon without refraction. Call: C<sun_horizontal($jd_ut1, $delta_t, $latitude, $longitude)>. UT1 Julian day and converted TT must be in the model range. Delta T has magnitude at most 1000000 seconds. Latitude is in C<[-pi/2, pi/2]>. East longitude is any finite angle. Returns a hash reference with C<azimuth> and C<altitude>, in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $value = sun_horizontal(2460389.5, 69.0, 0.9, 0.0);
    print $value->{altitude}, "\n";

=head2 moon_topocentric

Finds the Moon direction from an observer on Earth. Call: C<moon_topocentric($jd_ut1, $delta_t, $latitude, $longitude, $height_m)>. UT1 Julian day and converted TT must be in the model range. Delta T has magnitude at most 1000000 seconds. Latitude is in C<[-pi/2, pi/2]>. East longitude is finite. Ellipsoid height is -10000 through 100000 metres. Returns a hash reference with C<right_ascension> and C<declination>, in radians, without refraction. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $value = moon_topocentric(2460389.5, 69.0, 0.9, 0.0, 100.0);
    print $value->{right_ascension}, "\n";

=head2 moon_horizontal

Finds the Moon direction above a local horizon without refraction. Call: C<moon_horizontal($jd_ut1, $delta_t, $latitude, $longitude, $height_m)>. Inputs and limits are those of L</moon_topocentric>. Returns a hash reference with C<azimuth> and C<altitude>, in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $value = moon_horizontal(2460389.5, 69.0, 0.9, 0.0, 100.0);
    print $value->{altitude}, "\n";

=head2 next_moon_apsis

Finds the next lunar perigee or apogee. Call: C<next_moon_apsis($jd_tt)>. TT Julian day in the model range. Leave room for up to 20 days of scanning and distance samples on both sides of a time. Returns a hash reference with C<perigee> (1 for perigee, 0 for apogee), C<jd_tt> (TT days), and C<distance> (km). Throws C<InvalidInput> for non-finite inputs or inputs outside these limits. Throws C<NoConvergence> if the search finds no bracket or event.

    my $value = next_moon_apsis(2451545.0);
    print $value->{jd_tt}, "\n";

=head2 next_moon_node

Finds the next lunar crossing of the ecliptic. Call: C<next_moon_node($jd_tt)>. TT Julian day in the model range. Leave room for up to 16 days of scanning. Returns a hash reference with C<ascending> (1 northward, 0 southward) and C<jd_tt> (TT days). Throws C<InvalidInput> for non-finite inputs or inputs outside these limits. Throws C<NoConvergence> if the search finds no bracket or event.

    my $value = next_moon_node(2451545.0);
    print $value->{jd_tt}, "\n";

=head2 lunar_shadow_radii

Finds the Earth shadow radii at the lunar distance. Call: C<lunar_shadow_radii($jd_tt)>. TT Julian day in the model range. Returns a hash reference with C<umbra> and C<penumbra>, in radians. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits.

    my $value = lunar_shadow_radii(2451545.0);
    print $value->{umbra}, "\n";

=head2 next_lunar_eclipse

Finds greatest eclipse for the next lunar eclipse. Call: C<next_lunar_eclipse($jd_tt)>. TT Julian day in the model range. All samples must stay in range. The search checks at most eight subsequent full Moons. Returns a hash reference with C<kind> (0 penumbral, 1 partial, 2 total), C<jd_tt> (TT days), C<separation> (rad), C<umbral_magnitude> and C<penumbral_magnitude> (lunar diameters). Throws C<InvalidInput> for non-finite inputs or inputs outside these limits. Throws C<NoConvergence> if the search finds no bracket or event.

    my $value = next_lunar_eclipse(2451545.0);
    print $value->{jd_tt}, "\n";

=head2 next_solar_eclipse

Finds greatest eclipse for the next solar eclipse. Call: C<next_solar_eclipse($jd_tt)>. TT Julian day in the model range. All samples must stay in range. The search checks at most eight subsequent new Moons. Returns a hash reference with C<kind> (0 partial, 1 annular, 2 total), C<jd_tt> (TT days), and C<axis_distance> (Earth equatorial radii). Throws C<InvalidInput> for non-finite inputs or inputs outside these limits. Throws C<NoConvergence> if the search finds no bracket or event.

    my $value = next_solar_eclipse(2451545.0);
    print $value->{jd_tt}, "\n";

=head2 next_solar_longitude

Finds the first later crossing of an apparent solar longitude. Call: C<next_solar_longitude($jd_tt, $longitude)>. TT Julian day in the model range. Longitude is any finite angle and wraps by full turns. Leave room for up to 370 daily samples within the range. Returns a number in TT Julian days, strictly after the start. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits. Throws C<NoConvergence> if the search finds no bracket or event.

    print next_solar_longitude(2451545.0, 0.0), "\n";

=head2 equinox_solstice

Finds a seasonal event in a Gregorian year. Call: C<equinox_solstice($year, $k)>. Integer year -9999 through 9999. Integer C<k> is 0 March, 1 June, 2 September, or 3 December. The solar search must stay in the model range. Returns a number in TT Julian days. Throws C<InvalidInput> for non-finite inputs or inputs outside these limits. Throws C<NoConvergence> if the search finds no bracket or event.

    print equinox_solstice(2024, 0), "\n";

=head1 ERRORS

Failed native calls throw objects under C<Math::RiceMath::Sky::Error::>. The classes are:

=over 4

=item C<Math::RiceMath::Sky::Error::InvalidInput>

An input is not finite or is outside its limits. Check C<field> and C<reason>.

=item C<Math::RiceMath::Sky::Error::NoValue>

The calculation has no finite value, such as an invalid body state. An absent rise or set is a successful result, not this error.

=item C<Math::RiceMath::Sky::Error::NoConvergence>

A search did not find a bracket or event within its step limit.

=item C<Math::RiceMath::Sky::Error::NullPointer>

The C boundary received a null output or callback pointer. The Perl binding supplies these pointers.

=item C<Math::RiceMath::Sky::Error::Panic>

The C boundary caught an internal Rust panic. Report it as a bug.

=item C<Math::RiceMath::Sky::Error::UnknownError>

The C boundary reported an error kind it does not know. Report it as a bug.

=item C<Math::RiceMath::Sky::Error::LibraryNotFound>

The loader cannot find the shared library. Check C<RICEMATH_SKY_LIB>.

=back

All classes inherit the methods of L<Math::RiceMath::Sky::Error>. C<new(%fields)> creates an object. C<throw(%fields)> throws one. C<status> is the C status code. C<kind> is its low byte. C<kind_name> is its text name. C<field> names the core input. C<reason> explains the error. C<position> is the zero-based C argument position, or C<undef>. C<message> gives the text used for string conversion. C<kind_name_of($kind)> is a class method that gives a kind name. C<expected>, C<found> and C<index> are optional integers. C<expected_value> and C<found_value> are optional floating-point values. These five methods return C<undef> unless their presence bits are set. Current core errors supply no optional numeric values. Loader errors have C<kind_name> and C<reason>, without a C status or position. Details belong to each call. There is no global error state.

Catch an error with C<eval>. Save C<$@> immediately:

    my $ok = eval { julian_day(2024, 13, 1); 1 };
    my $error = $@;
    if (!$ok && ref $error && $error->isa('Math::RiceMath::Sky::Error::InvalidInput')) {
        printf "%s: %s\n", $error->field, $error->reason;
    }

A wrong argument count or a non-code C<body> throws an ordinary Perl exception. A C<rise_transit_set> callback exception is thrown again unchanged after C returns. The callback gets a TT Julian day and must return three finite numbers: C<(right_ascension, declination, standard_altitude)> in radians. Declination has magnitude at most pi/2. No callback state is retained.

=head1 NUMBER TYPES AND ACCURACY

Real inputs and outputs use C double precision (64 bits), through Perl numbers. There are no single-precision functions. Give finite numeric values only. The binding passes scalars to FFI::Platypus. It does not parse decimal strings with extra precision or check integer types before the FFI conversion. Use numeric scalars for real values. Do not use arbitrary text as a number. Give exact whole numbers for C<year>, C<month>, C<kind> and C<k> where required. C<delta_t> accepts a fractional year. C<day_of_year> needs an integer C<day>. C<julian_day> accepts a fractional C<day>. Integer inputs use signed or unsigned 32-bit C types. Stay within the documented domains before conversion. Integer result codes and flags are whole numbers. Flags are 0 or 1.

Day-event hashes contain C<rise>, C<transit> and C<set> in UT1 Julian days. They also contain C<has_rise>, C<has_transit> and C<has_set>. An absent event has flag 0 and NaN for its time. Check the flag before use. This includes polar day and night. Transit is upper transit. Searches sample hourly over one UT1 day. They can miss two crossings in one hour. All sampled model times, including converted TT times, must stay in range. Use a measured delta T when available. The C<delta_t> function is a fixed estimate.

The Perl module gives the same numbers as the Rust core, bit for bit. The 27 core functions were compared with mpmath reference values at 40 digits in 3484 cases. These include 262 error cases and 140 cases without an event. The Sun model is correct to about 0.01 degree. The Moon model is correct to about 10 arcseconds. These are model accuracy statements, not a measured comparison with a real ephemeris or an independent astronomy package.

=head1 SEE ALSO

L<Math::RiceMath::Sky::Error>, L<Math::RiceMath::Sky::FFI>, L<FFI::Platypus>, L<Math::RiceMath>, L<https://github.com/ricemath/ricemath-sky/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report faults or ask questions at L<https://github.com/ricemath/ricemath-sky/issues>. See the CPAN module page at L<https://metacpan.org/pod/Math::RiceMath::Sky>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See the F<LICENSE> file in this distribution. The author's home page is L<https://justanyone.com>.

=cut
