package Replay;
use strict;
use warnings;
use Carp                     qw(croak);
use Math::RiceMath::AstroObs ();
use Exporter 'import';
our @EXPORT_OK = qw(ENV_NAME NAMES read_rows compare_row bits_of value_of);

sub ENV_NAME { return 'RICEMATH_ASTRO_OBS_RESULTS' }

# Native function-number order. Only the Langley list length is an integer argument.
my @layout = (
    [ airmass_plane_parallel         => [] ],
    [ airmass_spherical              => [] ],
    [ airmass_exponential            => [] ],
    [ refraction_from_apparent       => [] ],
    [ refraction_from_true           => [] ],
    [ differential_refraction        => [] ],
    [ refraction_tan_series          => [] ],
    [ zenith_distance                => [] ],
    [ parallactic_angle              => [] ],
    [ hour_angle_at_zenith_distance  => [] ],
    [ observed_magnitude             => [] ],
    [ extra_atmospheric_magnitude    => [] ],
    [ transmission                   => [] ],
    [ extinction_from_optical_depth  => [] ],
    [ optical_depth_from_extinction  => [] ],
    [ magnitude_from_flux_ratio      => [] ],
    [ flux_ratio_from_magnitude      => [] ],
    [ magnitude_sum                  => [] ],
    [ distance_modulus               => [] ],
    [ distance_from_modulus          => [] ],
    [ absolute_magnitude             => [] ],
    [ magnitude_per_pixel            => [] ],
    [ count_rate                     => [] ],
    [ ab_magnitude                   => [] ],
    [ flux_density_from_ab           => [] ],
    [ st_magnitude                   => [] ],
    [ flux_density_from_st           => [] ],
    [ flux_nu_from_lambda            => [] ],
    [ flux_lambda_from_nu            => [] ],
    [ plate_scale                    => [] ],
    [ angular_size                   => [] ],
    [ size_from_angle                => [] ],
    [ focal_plane_angle              => [] ],
    [ focal_plane_offset             => [] ],
    [ diffraction_limit              => [] ],
    [ signal_to_noise                => [] ],
    [ exposure_time                  => [] ],
    [ limiting_source_rate           => [] ],
    [ langley_fit                    => [0] ],
    [ optical_depth_power_law        => [] ],
    [ angstrom_exponent              => [] ],
    [ rayleigh_optical_depth         => [] ],
    [ zenith_distance_rate           => [] ],
    [ parallactic_angle_rate         => [] ],
    [ magnitude_total                => [] ],
    [ surface_brightness             => [] ],
    [ apparent_magnitude             => [] ],
    [ magnitude_error_from_snr       => [] ],
    [ refraction_shell_from_apparent => [] ],
    [ refraction_shell_from_true     => [] ],
    [ signal_to_noise_ccd            => [] ],
    [ exposure_time_ccd              => [] ],
    [ limiting_source_rate_ccd       => [] ],
);
my @names = map { $_->[0] } @layout;

sub NAMES { return @names }

# The bits of a double as 16 lower-case hex digits, keeping the sign of zero.
sub bits_of {
    my ($value) = @_;
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub value_of {
    my ($hex) = @_;
    return unpack 'd>', pack 'H16', $hex;
}

sub _split {
    my ($list) = @_;
    return $list eq q{-} ? () : split /,/xms, $list;
}

sub read_rows {
    my $path = $ENV{ +ENV_NAME };
    croak ENV_NAME . ' must name the Rust fixture_results.tsv file'
        if !defined $path || $path eq q{};
    open my $fh, '<', $path or croak "Cannot read $path";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $path";
    chomp @lines;
    my $end_line = pop @lines;
    my $count;

    if ( defined $end_line && $end_line =~ /\AEND\s(\d+)\z/xms ) {
        $count = $1;
    }
    else {
        croak 'native result stream must end with END <count>';
    }
    my @rows;
    for my $line (@lines) {
        my ( $tag, $lane, $number, $case, $args, $results, $status, $field ) = split /\t/xms, $line;
        croak "bad line: $line"
            if !defined $field
            || $tag ne 'R'
            || $lane   !~ /\Af(?:32|64)\z/xms
            || $number !~ /\A\d+\z/xms
            || $number >= @names;
        push @rows,
            {
            lane   => $lane,
            name   => $names[$number],
            number => $number,
            case   => $case,
            args   => [ map { value_of($_) } _split($args) ],
            bits   => [ _split($results) ],
            status => $status + 0,
            field  => $field,
            };
    }
    return ( \@rows, $count );
}

# Calls the public sub for one row; returns undef for equal outcomes, else a description.
sub compare_row {
    my ($row) = @_;
    my @args  = @{ $row->{args} };
    my $name  = $row->{name};
    my $function
        = Math::RiceMath::AstroObs->can( $name . ( $row->{lane} eq 'f32' ? '_f32' : q{} ) );
    return "$row->{case} $row->{lane} $name: no public sub" if !$function;
    my %layout = map { $_->[0] => $_->[1] } @layout;
    for my $position ( @{ $layout{$name} } ) {
        $args[$position] = int $args[$position];
    }
    if ( $name eq 'langley_fit' ) {
        my $length = shift @args;
        @args = ( [ @args[ 0 .. $length - 1 ] ], [ @args[ $length .. $#args ] ] );
    }
    elsif ( $name eq 'magnitude_total' ) {
        @args = ( [@args] );
    }
    my @got;
    my $result = eval { $function->(@args) };
    if ( my $error = $@ ) {
        croak $error if !( ref $error && $error->isa('Math::RiceMath::AstroObs::Error') );
        my $field = $error->field;
        @got = ( $error->status, q{}, ( defined $field && $field ne q{} ) ? $field : q{-} );
    }
    else {
        my @values = ref $result ? ( $result->{slope}, $result->{intercept} ) : ($result);
        @got = ( 0, join( q{,}, map { bits_of($_) } @values ), q{-} );
    }
    my @want = ( $row->{status}, join( q{,}, @{ $row->{bits} } ), $row->{field} );
    return if join( "\t", @got ) eq join( "\t", @want );
    return "$row->{case} $row->{lane} $name: Perl (@got), Rust (@want)";
}

1;
__END__

=head1 NAME

Replay - helpers that replay the native fixture result stream through the Perl dist

=head1 DESCRIPTION

Reads the file named by RICEMATH_ASTRO_OBS_RESULTS, decodes each R line and
compares status, result bits and detail field with the public subs.

=cut
