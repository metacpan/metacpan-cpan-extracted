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
    daily_exposure_level noise_dose allowed_duration dose_to_twa sabine_absorption_area
    eyring_mean_coefficient room_constant critical_distance direct_reverberant_level
    schroeder_frequency rectangular_mode_frequency mode_count modal_density mean_free_path
    fitzroy_reverberation_time weighting_filter sos_response_db sos_filter weighted_band_levels
    weighted_total_level);

# Part 3 stems: the id table is shared with t/02-part2.t; this file proves the later ones.
my %later = map { $_ => 1 } qw(
    mass_law_normal mass_law_diffuse critical_frequency a_weighting c_weighting
    frequency_weighting absorption_area mean_absorption_coefficient
    sabine_reverberation_time eyring_reverberation_time millington_reverberation_time
    sabine_absorption_area eyring_mean_coefficient room_constant critical_distance
    direct_reverberant_level schroeder_frequency rectangular_mode_frequency mode_count
    modal_density mean_free_path fitzroy_reverberation_time weighting_filter
    sos_response_db sos_filter weighted_band_levels weighted_total_level
);

sub sos_rows {
    my ($flat) = @_;
    my @rest = @{$flat};
    return [ map { [ splice @rest, 0, 6 ] } 1 .. ( @rest / 6 ) ];
}

sub pad_rows {
    my ( $rows, $count ) = @_;
    my @rows = @{$rows};
    push @rows, [ 0, 0 ] while @rows < $count;
    splice @rows, $count;
    return \@rows;
}

sub filter_arguments {
    my ( $id, $a, $caps ) = @_;
    my @a = @{$a};
    return ( @a, [ map { [ (0) x 6 ] } 1 .. ( $caps->[0] // 3 ) ] ) if $id == 58;
    return ( sos_rows( [ splice @a, 2 ] ), @a )                     if $id == 59;
    my $n       = shift @a;
    my $coeff   = sos_rows( [ splice @a, 0, 6 * $n ] );
    my @initial = map { [ splice @a, 0, 2 ] } 1 .. $n;
    my $state   = pad_rows( \@initial, $caps->[1] // $n );
    return ( $coeff, $state, [@a], [ (0) x ( $caps->[0] // @a ) ] );
}

sub arguments {
    my ( $id, $a, $caps ) = @_;
    my @a = @{$a};
    return ( [ splice @a, 1, $a[0] ], [ splice @a, 1 ] ) if $id == 24 || $id == 25;
    if ( $id == 28 ) {
        my ( $volume, $speed, $attenuation, $n ) = splice @a, 0, 4;
        return ( $volume, [ splice @a, 0, $n ], [@a], $speed, $attenuation );
    }
    return ( [ @a[ 1 .. 3 ] ], [ @a[ 4 .. 6 ] ], $a[0] )        if $id == 53;
    return ( $a[0], [ @a[ 2 .. 4 ] ], [ @a[ 5 .. 7 ] ], $a[1] ) if $id == 57;
    return filter_arguments( $id, \@a, $caps ) if $id == 58 || $id == 59 || $id == 60;
    return ( @a[ 0 .. 2 ], [ @a[ 3 .. $#a ] ], [ (0) x ( @a - 3 ) ] ) if $id == 61;
    return ( @a[ 0 .. 2 ], [ @a[ 3 .. $#a ] ] )                       if $id == 62;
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
        next if !$later{ $names[$id] };
        my $name     = $names[$id] . ( $type eq 'f32' ? '_f32' : q{} );
        my $function = Math::RiceMath::Acoustics->can($name);
        next if !$function;
        my $key = "$name:$status";
        next if ( $seen{$key} // 0 ) >= 2;
        next if $inputs{"$key:$input"}++;
        $seen{$key}++;
        my @input = numbers($input);
        my @args  = arguments( $id, \@input, [ split /,/xms, $cap // q{} ] );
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
            my @want = ( 0 + $status, $kind, $kind_name, $field eq '-' ? q{} : $field, $position,
                undef );

            # The C call takes a length after each array, so position counts differ from
            # the Rust parameter list for the array functions: compare the rest.
            ( @actual[ 0, 4 ], @want[ 0, 4 ] ) = (0) x 4 if $id == 53 || $id == 57;
            is( \@actual, \@want, "$case detail" );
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
        = $id == 58 ? map { @{$_} } @{ $args[-1] }[ 0 .. $value - 1 ]
        : $id == 60 ? ( @{ $args[-1] }, map { @{$_} } @{ $args[1] } )
        : $id == 61 ? @{ $args[-1] }
        :             ($value);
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
    next if !$later{$stem};

    # The Rust fixtures hold no valid sos_filter case; its error cases still run above.
    my $need = $stem eq 'sos_filter' ? 0 : 2;
    ok( ( $seen->{"$name:0"} // 0 ) >= $need, "$name has $need valid Rust cases" );
    like( $text, qr/\b\Q$name\E\b/xms, "$name has POD" );
}
done_testing;
1;
