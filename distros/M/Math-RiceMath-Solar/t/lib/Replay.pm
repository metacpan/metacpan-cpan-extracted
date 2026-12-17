package Replay;

use 5.020;
use strict;
use warnings;
use Carp                  qw(croak);
use Scalar::Util          qw(blessed);
use Math::RiceMath::Solar ();

# Native function numbers are the indices of this public-sub table.
my @names = qw(
    julian_day unix_to_julian_day spa_geocentric spa_topocentric solar_position
    cos_angle_of_incidence relative_air_mass absolute_air_mass extraterrestrial_irradiance
    haurwitz_ghi ineichen_perez clearness_index erbs_diffuse_fraction erbs
    isotropic_sky_diffuse ground_diffuse beam_component hay_davies_sky_diffuse
    ashrae_iam martin_ruiz_iam physical_iam sandia_module_temperature sandia_cell_temperature
    faiman_temperature pvsyst_temperature ross_temperature noct_simple_temperature
    generic_linear_temperature boland_diffuse_fraction boland orgill_hollands_diffuse_fraction
    orgill_hollands closure_dni closure_ghi closure_dhi clearsky_index tracker_ideal_rotation
    tracker_rotation tracker_surface profile_angle masking_angle row_shaded_fraction
    masked_sky_view_factor schlick_iam sapm_iam table_iam sun_rise_transit_set hour_angle
    analytic_sun_position sunset_hour_angle daily_extraterrestrial_horizontal
    reindl_sky_diffuse klucher_sky_diffuse king_sky_diffuse
);
my %integers = ( julian_day => [ 0, 1 ], tracker_rotation => [6] );
my %table    = map { $_ => [ $_, $integers{$_} // [] ] } @names;
my %fields   = (
    spa_geocentric => [
        qw(heliocentric_longitude heliocentric_latitude radius_vector nutation_longitude
            nutation_obliquity true_obliquity apparent_longitude apparent_sidereal_time
            right_ascension declination equation_of_time)
    ],
    spa_topocentric =>
        [qw(hour_angle right_ascension declination elevation_uncorrected elevation zenith azimuth)],
    sun_rise_transit_set  => [qw(transit sunrise sunset)],
    analytic_sun_position => [qw(zenith azimuth)],
    tracker_surface       => [qw(surface_tilt surface_azimuth)],
);
$fields{solar_position} = $fields{spa_topocentric};
$fields{$_} = [qw(ghi dni dhi)] for qw(ineichen_perez erbs boland orgill_hollands);
my @site = qw(latitude longitude elevation pressure temperature atmospheric_refraction);

sub function_names { return [ sort @names ] }

sub c_status {
    my ( $name, $status ) = @_;

    # The reference counts logical arrays; C counts the intervening angles_len too.
    return $status + 256 if $name eq 'table_iam' && ( $status >> 8 ) == 3;
    return $status;
}

sub numbers {
    my ($text) = @_;
    return () if $text eq '-';
    my @values;
    for my $hex ( split /,/xms, $text ) {
        croak 'Invalid native float bits' if $hex !~ /\A[0-9a-f]{16}\z/xms;
        push @values, unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $hex;
    }
    return @values;
}

sub result_bits {
    my ( $precision, @values ) = @_;
    return '-' if !@values;
    if ( $precision eq 'f32' ) {

        # Match the native protocol: round to f32, then widen to f64 for the wire bits.
        @values = map { unpack 'f<', pack 'L<', unpack 'L<', pack 'f<', $_ } @values;
    }
    return join q{,}, map { sprintf '%016x', unpack 'Q<', pack 'd<', $_ } @values;
}

sub call_arguments {
    my ( $name, @flat ) = @_;
    $flat[$_] = int $flat[$_] for @{ $table{$name}[1] };
    if ( $name eq 'spa_topocentric' ) {
        my @geo = splice @flat, 0, 11;
        return ( { map { $fields{spa_geocentric}[$_] => $geo[$_] } 0 .. 10 },
            { map { $site[$_] => $flat[$_] } 0 .. 5 } );
    }
    if ( $name eq 'solar_position' || $name eq 'sun_rise_transit_set' ) {
        return ( @flat[ 0, 1 ], { map { $site[$_] => $flat[ $_ + 2 ] } 0 .. 5 } );
    }
    return ( $flat[0], [ @flat[ 1 .. 6 ] ] ) if $name eq 'sapm_iam';
    if ( $name eq 'table_iam' ) {
        my ( $aoi, @rest ) = @flat;
        my $half = @rest / 2;
        return ( $aoi, [ @rest[ 0 .. $half - 1 ] ], [ @rest[ $half .. $#rest ] ] );
    }
    return @flat;
}

sub outcome {
    my ( $precision, $name, $args ) = @_;
    my $public = $table{$name}[0] . ( $precision eq 'f32' ? '_f32' : q{} );
    my $call   = Math::RiceMath::Solar->can($public) // croak "Missing public sub $public";
    my ( $bits, $status, $kind, $field ) = ( '-', 0, 0, '-' );
    my $ok = eval {
        my $value  = $call->( call_arguments( $name, numbers($args) ) );
        my @values = ref $value eq 'HASH' ? @{$value}{ @{ $fields{$name} } } : ($value);
        $bits = result_bits( $precision, @values );
        1;
    };
    if ( !$ok ) {
        my $error = $@;
        croak $error if !blessed($error) || !$error->isa('Math::RiceMath::Solar::Error');
        $status = $error->status;
        $kind   = $error->kind;
        $field  = length $error->field ? $error->field : '-';
    }
    return join q{/}, $bits, $status, $kind, $field;
}

sub replay {
    my ($path) = @_;
    open my $input, '<', $path or croak "Cannot read RICEMATH_SOLAR_RESULTS: $!";
    my @lines = <$input>;
    close $input or croak "Cannot close RICEMATH_SOLAR_RESULTS: $!";
    my ( $count, $differences, $translated, $end ) = ( 0, 0, 0, undef );
    my ( %seen, @examples );
    for my $line (@lines) {
        chomp $line;
        croak 'Data after END' if defined $end;
        if ( $line =~ /\AEND[ ](\d+)\z/xms ) {
            $end = 0 + $1;
            next;
        }
        my @columns = split /\t/xms, $line, -1;
        croak 'Expected eight native record columns' if @columns != 8;
        my ( $tag, $precision, $number, $case, $args, $bits, $status, $field ) = @columns;
        croak 'Invalid native record'
            if $tag ne 'R'
            || $precision !~ /\Af(?:32|64)\z/xms
            || $number    !~ /\A\d+\z/xms
            || $number >= @names
            || $status !~ /\A\d+\z/xms;
        my $name     = $names[$number];
        my $c_status = c_status( $name, $status );
        $translated++ if $c_status != $status;
        my $actual   = outcome( $precision, $name, $args );
        my $expected = join q{/}, $bits, $c_status, $status & 255, $field;

        if ( $actual ne $expected ) {
            push @examples, "$precision $name $case: $actual != $expected" if $differences < 10;
            $differences++;
        }
        $seen{$name} = 1;
        $count++;
    }
    croak 'Missing END record' if !defined $end;
    return {
        count       => $count,
        end         => $end,
        differences => $differences,
        translated  => $translated,
        examples    => \@examples,
        seen        => [ sort keys %seen ]
    };
}

1;

__END__

=head1 NAME

Replay - Test helper for native solar fixture results

=cut
