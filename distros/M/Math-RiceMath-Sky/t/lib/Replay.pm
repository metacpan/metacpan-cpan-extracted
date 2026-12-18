package Replay;

use strict;
use warnings;
use Carp                qw(croak);
use Scalar::Util        qw(blessed);
use Math::RiceMath::Sky ();

# name | integer argument positions (zero based) | result fields in native order.
# An empty result field list denotes a scalar. Calls use only the public API.
sub adapter {
    my ($line) = @_;
    my ( $name, $integers, $fields ) = split /[|]/msx, $line, -1;
    return (
        $name => [
            Math::RiceMath::Sky->can($name),
            [ split /,/msx,   $integers ],
            [ split /\s+/msx, $fields ]
        ]
    );
}

my %FUNCTIONS = map { adapter($_) } split /\n/msx, <<'FUNCTIONS';
julian_day|0,1|
calendar_date||year month day
delta_t||
tt_from_ut1||
ut1_from_tt||
mean_obliquity||
nutation||longitude obliquity
ecliptic_to_equatorial||right_ascension declination
equatorial_to_horizontal||azimuth altitude
greenwich_mean_sidereal_time||
greenwich_apparent_sidereal_time||
angular_separation||
sun_position||true_longitude apparent_longitude distance right_ascension declination
moon_position||longitude latitude distance parallax apparent_longitude right_ascension declination
geocentric_observer||rho_sin rho_cos
topocentric_equatorial||right_ascension declination
refraction_from_apparent||
refraction_from_true||
phase_angle||
illuminated_fraction||
bright_limb_angle||
moon_illumination||elongation phase_angle illuminated_fraction
next_moon_quarter||quarter jd_tt
sun_rise_set||rise transit set has_rise has_transit has_set
moon_rise_set||rise transit set has_rise has_transit has_set
twilight|4|rise transit set has_rise has_transit has_set
rise_transit_set||rise transit set has_rise has_transit has_set
equatorial_to_ecliptic||longitude latitude
horizontal_to_equatorial||hour_angle declination
parallactic_angle||
precess_equatorial||right_ascension declination
equatorial_to_galactic||longitude latitude
galactic_to_equatorial||right_ascension declination
day_of_week||
day_of_year|0,1,2|
gregorian_easter|0|month day
jd_from_unix||
unix_from_jd||
equation_of_time||
sun_hour_angle||
sun_horizontal||azimuth altitude
moon_topocentric||right_ascension declination
moon_horizontal||azimuth altitude
next_moon_apsis||perigee jd_tt distance
next_moon_node||ascending jd_tt
next_lunar_eclipse||kind jd_tt separation umbral_magnitude penumbral_magnitude
next_solar_eclipse||kind jd_tt axis_distance
next_solar_longitude||
equinox_solstice|0,1|
lunar_shadow_radii||umbra penumbra
FUNCTIONS

sub function_names { return keys %FUNCTIONS }

# Explicit little-endian integer/float pairs preserve bits on either byte order.
sub from_bits {
    my ( $text, $single ) = @_;
    return () if $text eq q{} || $text eq '-';
    my ( $integer, $float ) = $single ? ( 'L<', 'f<' ) : ( 'Q<', 'd<' );
    my ( $network, $hex )   = $single ? ( 'L>', 'H8' ) : ( 'Q>', 'H16' );
    return map { unpack $float, pack $integer, unpack $network, pack $hex, $_ }
        split /,/msx, $text;
}

sub bits_of {
    my ( $values, $single ) = @_;
    my ( $integer, $float, $format )
        = $single ? ( 'L<', 'f<', '%08x' ) : ( 'Q<', 'd<', '%016x' );
    return join q{,}, map { sprintf $format, unpack $integer, pack $float, $_ } @{$values};
}

sub load_rows {
    my ($input) = @_;
    my $owned = !defined $input;
    if ( !defined $input ) {
        my $path = $ENV{RICEMATH_SKY_RESULTS};
        croak 'RICEMATH_SKY_RESULTS must name the native fixture results file'
            if !defined $path || !length $path;
        open $input, '<', $path or croak "RICEMATH_SKY_RESULTS: $path: $!";
    }
    my @lines = <$input>;
    if ($owned) {
        close $input or croak "native fixture results: $!";
    }
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        croak 'native fixture line after END' if defined $end;
        if ( $line =~ /\AEND\ ([0-9]+)\z/msx ) {
            $end = 0 + $1;
            next;
        }
        my @fields = split /\t/msx, $line, -1;
        croak "invalid native fixture line: $line"
            if @fields != 7
            || $fields[0] ne 'R'
            || $fields[4] !~ /\A[0-9]+\z/msx;
        for my $column ( 3, 5 ) {
            croak "invalid native fixture bits: $line"
                if $fields[$column] !~ /\A(?:-|[0-9a-f]{16}(?:,[0-9a-f]{16})*)\z/msx;
        }
        push @rows, \@fields;
    }
    croak 'native fixture results must have exactly one END count' if !defined $end;
    return ( \@rows, $end );
}

sub replay_row {
    my ($row) = @_;
    my ( undef, $name, undef, $arguments, $code, $expected, $field ) = @{$row};
    my $adapter = $FUNCTIONS{$name};
    return 'unknown function' if !defined $adapter;
    my ( $call, $integers, $fields ) = @{$adapter};
    return 'missing public sub' if !defined $call;
    my @args = from_bits($arguments);
    for my $position ( @{$integers} ) {
        $args[$position] = int $args[$position];
    }
    if ( $name eq 'rise_transit_set' ) {
        my @state = splice @args, 4;
        push @args, sub { return @state };
    }
    my $result;
    my $ok    = eval { $result = $call->(@args); 1 };
    my $error = $@;
    if ( !$ok ) {
        return "unexpected exception: $error"
            if !blessed($error) || !$error->isa('Math::RiceMath::Sky::Error');
        return 'status ' . $error->status . " != $code" if $error->status != $code;
        my $actual = $error->field // q{};
        $actual = '-' if !length $actual;
        return "detail field $actual != $field" if $actual ne $field;
        return 'error result must be -'         if $expected ne '-';
        return;
    }
    return "success != status $code"        if $code != 0;
    return "success detail field != $field" if $field ne '-';
    my @values = @{$fields} ? @{$result}{ @{$fields} } : ($result);
    my $bits   = bits_of( \@values );
    return "result bits $bits != $expected" if $bits ne $expected;
    return;
}

1;

__END__

=head1 NAME

Replay - replay the native 50-function fixture stream through the public Perl API

=head1 DESCRIPTION

C<load_rows($handle)> reads an optional open native stream; without a handle it requires C<RICEMATH_SKY_RESULTS>, reads seven-column C<R> lines,
checks their syntax and returns the rows and the final C<END> count.
C<function_names()> lists the public functions expected in this stream.

C<replay_row($row)> returns a diagnostic on a status, result bit or detail field
mismatch, or undef on agreement. A constant callback carries each row's body
state through C<rise_transit_set>. Struct values follow the native result order.

C<from_bits($text, $single)> and C<bits_of(\@values, $single)> decode and encode
comma-separated float words. The optional flag selects binary32; the reference
stream uses binary64. Endianness is explicit and no decimal conversion is used.

=cut
