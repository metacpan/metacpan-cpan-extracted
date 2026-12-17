package main;
use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use FindBin qw($Bin);
use Test2::V0;
use Math::RiceMath::Acoustics ();

plan( skip_all => 'repository checkout required' )
    if !-e "$Bin/../../.git" && !length( $ENV{RICEMATH_ACOUSTICS_RESULTS} // q{} );

# One run of the Rust core emits these bits via the gate's fixture_results example.
my @names = qw(db_from_power_ratio db_from_amplitude_ratio power_ratio_from_db
    amplitude_ratio_from_db db_sum db_mean db_difference speed_of_sound_air air_density
    characteristic_impedance_air wavelength mass_law_normal mass_law_diffuse critical_frequency
    exact_centre_frequency band_edges band_index a_weighting c_weighting frequency_weighting
    equivalent_level exposure_level exposure_level_from_leq exceedance_level absorption_area
    mean_absorption_coefficient sabine_reverberation_time eyring_reverberation_time
    millington_reverberation_time schroeder_decay decay_time decay_time_between clarity definition
    centre_time molar_mass_humid_air heat_capacity_ratio_humid_air speed_of_sound_humid_air
    humid_air_density band_filter exponential_mean_squares max_time_weighted_level peak_level
    daily_exposure_level noise_dose allowed_duration dose_to_twa);

# Part 3 stems stay in the id table above. t/03-part3.t proves their Rust bits.
my %later = map { $_ => 1 } qw(
    mass_law_normal mass_law_diffuse critical_frequency a_weighting c_weighting
    frequency_weighting absorption_area mean_absorption_coefficient
    sabine_reverberation_time eyring_reverberation_time millington_reverberation_time
    sabine_absorption_area eyring_mean_coefficient room_constant critical_distance
    direct_reverberant_level schroeder_frequency rectangular_mode_frequency mode_count
    modal_density mean_free_path fitzroy_reverberation_time weighting_filter
    sos_response_db sos_filter weighted_band_levels weighted_total_level
);

sub arguments {
    my ( $id, $a, $capacity ) = @_;
    my @a = @{$a};
    return ( [@a] ) if $id == 4 || $id == 5;
    return ( [ splice @a, 1 ], @a ) if $id == 20 || $id == 23 || $id == 42;
    return ( [ splice @a, 2 ], @a )                          if $id == 21;
    return ( [@a], [ (0) x @a ] )                            if $id == 29;
    return ( [ splice @a, 2 ], @a, [ (0) x ( @{$a} - 2 ) ] ) if $id == 30;
    return ( [ splice @a, 3 ], @a, [ (0) x ( @{$a} - 3 ) ] ) if $id == 31;
    return ( [ splice @a, 2 ], @a )                          if $id == 32 || $id == 33;
    return ( [ splice @a, 1 ], @a )                          if $id == 34;
    return ( @a, [ map { [ (0) x 6 ] } 1 .. $capacity ] )    if $id == 39;
    return ( [ splice @a, 2 ], @a, [ (0) x ( $capacity // ( @{$a} - 2 ) ) ] ) if $id == 40;
    return ( [ splice @a, 3 ], @a )                                           if $id == 41;

    if ( $id == 43 || $id == 44 ) {
        my @scalars = splice @a, 0, $id == 43 ? 1 : 4;
        my $n       = shift @a;
        return ( [ splice @a, 0, $n ], [@a], @scalars );
    }
    return @a;
}

sub numbers {
    my ($text) = @_;
    return map { unpack 'd>', pack 'H*', $_ } split /,/xms, $text;
}

sub replay {
    my $results = $ENV{RICEMATH_ACOUSTICS_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
    open my $file, '<', $results or croak "Cannot open Rust results: $!";
    my @lines = <$file>;
    close $file or croak "Cannot close Rust results: $!";
    my ( %seen, %inputs );
    for my $line (@lines) {
        chomp $line;
        my ( $tag, $type, $id, $case, $input, $expected, $status, $field, $cap ) = split /\t/xms,
            $line;
        next if $tag ne 'R' || $id > $#names;
        next if $later{ $names[$id] };
        my $name     = $names[$id] . ( $type eq 'f32' ? '_f32' : q{} );
        my $function = Math::RiceMath::Acoustics->can($name);
        next if !$function;
        my $key = "$name:$status";
        next if ( $seen{$key} // 0 ) >= 2;
        next if $inputs{"$key:$input"}++;
        $seen{$key}++;
        my @input = numbers($input);
        my @args  = arguments( $id, \@input, length( $cap // q{} ) ? $cap : undef );
        my ( $value, $error );
        {
            local $@ = q{};
            eval { $value = $function->(@args); 1 } or $error = $@;
        }
        if ($status) {
            my $kind   = $status & 255;
            my $suffix = $kind == 1 ? 'InvalidInput' : 'NoValue';
            isa_ok( $error, [ 'Math::RiceMath::Acoustics::Error::' . $suffix ] );
            my @actual    = map { $error->$_ } qw(status kind kind_name field position expected);
            my $position  = $status >= 256 ? int( $status / 256 ) - 1 : undef;
            my $kind_name = $kind == 1     ? 'invalid_input'          : 'no_value';
            is( \@actual,
                [ 0 + $status, $kind, $kind_name, $field eq '-' ? q{} : $field, $position, undef ],
                "$case detail"
            );
            like( "$error", qr/\Q@{[$error->reason]}\E/xms, "$case message includes reason" );
            ok( length( $error->reason ), "$case reason" );
            next;
        }
        ok( !$error, "$case $name succeeds" ) or next;
        check_bits( [ $id, $case, $name, $type, $value, \@args, $expected ] );
    }
    return \%seen;
}

sub check_bits {
    my ($row) = @_;
    my ( $id, $case, $name, $type, $value, $args, $expected ) = @{$row};
    my @args = @{$args};
    my @actual
        = $id == 15              ? @{$value}{qw(lower centre upper)}
        : $id == 29 || $id == 40 ? @{ $args[-1] }
        : $id == 39              ? map { @{$_} } @{ $args[-1] }[ 0 .. $value - 1 ]
        :                          ($value);
    my @expected = numbers($expected);
    my $pack     = $type eq 'f32' ? 'f*' : 'd*';
    is( unpack( 'H*', pack( $pack, @actual ) ),
        unpack( 'H*', pack( $pack, @expected ) ),
        "$case $name Rust bits"
    );
    return;
}
is( scalar @Math::RiceMath::Acoustics::EXPORT_OK, 126, 'all function twins exported' );
my $seen = replay();
open my $pod, '<', "$Bin/../lib/Math/RiceMath/Acoustics.pm" or croak "Cannot open POD: $!";
my $text = do { local $/ = undef; <$pod> };
$text =~ s/.*__END__//xms;
close $pod or croak "Cannot close POD: $!";
for my $name (@Math::RiceMath::Acoustics::EXPORT_OK) {
    ( my $stem = $name ) =~ s/_f32\z//xms;
    next if $later{$stem};
    ok( ( $seen->{"$name:0"} // 0 ) >= 2, "$name has two valid Rust cases" );
    like( $text, qr/\b\Q$name\E\b/xms, "$name has POD" );
}
done_testing;
1;
