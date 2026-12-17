package main;
use strict;
use warnings;
use Test2::V0;
use FindBin                  ();
use Carp                     qw(croak);
use Math::RiceMath::AstroObs ();

sub repository_results_unavailable {
    return !-e "$FindBin::Bin/../../.git" && !$ENV{RICEMATH_ASTRO_OBS_RESULTS};
}
plan skip_all => 'repository checkout required' if repository_results_unavailable();

my %names = qw(
    15 magnitude_from_flux_ratio
    16 flux_ratio_from_magnitude
    17 magnitude_sum
    18 distance_modulus
    19 distance_from_modulus
    20 absolute_magnitude
    21 magnitude_per_pixel
    22 count_rate
    44 magnitude_total
    45 surface_brightness
    46 apparent_magnitude
    47 magnitude_error_from_snr
    29 plate_scale
    30 angular_size
    31 size_from_angle
    32 focal_plane_angle
    33 focal_plane_offset
    34 diffraction_limit
    3 refraction_from_apparent
    4 refraction_from_true
    5 differential_refraction
    6 refraction_tan_series
    48 refraction_shell_from_apparent
    49 refraction_shell_from_true
    35 signal_to_noise
    36 exposure_time
    37 limiting_source_rate
    50 signal_to_noise_ccd
    51 exposure_time_ccd
    52 limiting_source_rate_ccd
);

# Given Rust core results, when each binding runs, then both lanes retain its bits.
# Reference bits come from one native Rust core run: the gate fixture_results example.
open my $results, '<', $ENV{RICEMATH_ASTRO_OBS_RESULTS}
    or croak 'Run tools/gate.sh for Rust results';
my @lines = <$results>;
close $results or croak 'Cannot close Rust results';
my %seen;
for my $line (@lines) {
    chomp $line;
    my ( $tag, $lane, $number, $case, $args, $values, $status ) = split /\t/xms, $line;
    next if $tag ne 'R' || !exists $names{$number} || $status;
    my $name     = $names{$number} . ( $lane eq 'f32' ? '_f32' : q{} );
    my $function = Math::RiceMath::AstroObs->can($name);
    ok( $function, "$name exists" ) or next;
    my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
    @args = ( [@args] ) if $number == 44;
    my $got    = $function->(@args);
    my $want   = unpack 'd>', pack 'H*', $values;
    my $format = $lane eq 'f32' ? 'f' : 'd';
    is( unpack( 'H*', pack $format, $got ),
        unpack( 'H*', pack $format, $want ),
        "$name $case Rust bits"
    );
    $seen{$name}{$args} = 1;
}
for my $base ( values %names ) {
    for my $suffix ( q{}, '_f32' ) {
        my $name = $base . $suffix;
        cmp_ok( scalar keys %{ $seen{$name} // {} },
            '>=', 2, "$name has two distinct valid inputs" );
    }
}

# Given invalid inputs, when each module runs, then C error fields survive the FFI.
for my $case (
    [ magnitude_from_flux_ratio => [0], 'ratio',        257, 'must be finite and greater than 0' ],
    [ plate_scale               => [0], 'focal_length', 257, 'must be finite and greater than 0' ],
    [ refraction_from_true      => [ 0.5, 0.5 ], 'index', 513, 'must be finite and at least 1' ],
    [ signal_to_noise           => [ 1, -1, 0, 0, 1, 1 ], 'sky_rate',   513, 'must be at least 0' ],
    [ magnitude_total           => [ [] ],                'magnitudes', 257, 'must not be empty' ],
    )
{
    my ( $base, $args, $field, $status, $reason ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $name  = $base . $suffix;
        my $error = dies { Math::RiceMath::AstroObs->can($name)->( @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::AstroObs::Error::InvalidInput'] );
        is( [ map { $error->$_() } qw(status kind kind_name field reason position set) ],
            [ $status, 1, 'invalid_input', $field, $reason, ( $status >> 8 ) - 1, 0 ],
            "$name C detail fields"
        );
        is( [ map { $error->$_() } qw(expected found index expected_value found_value) ],
            [ (undef) x 5 ],
            "$name numeric details unset"
        );
    }
}
for my $suffix ( q{}, '_f32' ) {
    my $function = Math::RiceMath::AstroObs->can( 'magnitude_total' . $suffix );
    like( dies { $function->() },  qr/Expected\s1\sarguments/xms,      'array arity checked' );
    like( dies { $function->(1) }, qr/Expected\sarray\sreferences/xms, 'array type checked' );
}

# Given optional exports, when their POD is checked, then every name is documented.
open my $pod, '<', "$FindBin::Bin/../lib/Math/RiceMath/AstroObs.pm" or croak 'Cannot read POD';
my $text = do { local $/ = undef; <$pod> };
close $pod or croak 'Cannot close POD';
for my $name (@Math::RiceMath::AstroObs::EXPORT_OK) {
    like( $text, qr/^=item [^\n]*\b\Q$name\E\b/mxs, "$name has POD" );
}
done_testing;
1;
