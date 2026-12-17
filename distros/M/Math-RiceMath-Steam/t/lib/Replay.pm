package Replay;

use strict;
use warnings;
use Carp                  qw(croak);
use Scalar::Util          qw(blessed);
use Math::RiceMath::Steam ();

# Function numbers follow wasm/examples/fixture_results.rs. No current function
# has integer inputs; the second column lists their positions when present.
my @functions = map { [ $_, [] ] } qw(
    b23_pressure b23_temperature thermal_conductivity_background region1 region2
    saturation_pressure saturation_pressure_slope saturation_temperature_slope
    vaporization_enthalpy saturation_temperature region3 region3_pt
    saturated_liquid_region3 saturated_vapor_region3 region5 region5_thermal_coefficients
    region5_ph region5_ps region_of state_pt saturated_liquid saturated_vapor state_ph
    state_ps thermal_coefficients_pt quality_ph quality_ps wet_properties_px
    surface_tension viscosity
);
my @fields = qw(p t rho v u h s cp cv w);
my %calls;

for my $row (@functions) {
    for my $type (qw(f64 f32)) {
        my $name = $row->[0] . ( $type eq 'f32' ? '_f32' : q{} );
        $calls{"$row->[0]/$type"} = Math::RiceMath::Steam->can($name)
            or croak "Missing public sub $name";
    }
}

sub function_names {
    return map { $_->[0] } @functions;
}

sub value_of {
    my ($hex) = @_;
    croak "Bad result bits: $hex" if $hex !~ /\A[0-9a-f]{16}\z/xms;
    return unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $hex;
}

sub bits_of {
    my ( $value, $type ) = @_;
    if ( $type eq 'f32' ) {

        # Match the native protocol: f32 values are widened to f64 for printing.
        my $bits = unpack 'L<', pack 'f<', $value;
        $value = unpack 'f<', pack 'L<', $bits;
    }
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub difference {
    my ( $report, $text ) = @_;
    $report->{failures}++;
    push @{ $report->{differences} }, $text if @{ $report->{differences} } < 10;
    return;
}

sub result_of {
    my ( $call, $args, $type ) = @_;
    my $value;
    my $ok    = eval { $value = $call->( @{$args} ); 1; };
    my $error = $@;
    if ( !$ok ) {
        croak "Unexpected exception: $error"
            if !blessed($error) || !$error->isa('Math::RiceMath::Steam::Error');
        return ( $error->status, $error->field || '-', '-' );
    }
    my @values
        = ref $value eq 'HASH'  ? @{$value}{@fields}
        : ref $value eq 'ARRAY' ? @{$value}
        :                         ($value);
    return ( 0, '-', join q{,}, map { bits_of( $_, $type ) } @values );
}

sub check_row {
    my ( $report, $line ) = @_;
    my @columns = split /\t/xms, $line, -1;
    croak 'Expected eight columns in R line' if @columns != 8;
    my ( $tag, $type, $id, $label, $args, $bits, $status, $field ) = @columns;
    croak "Bad replay type: $type" if $type ne 'f64' && $type ne 'f32';
    croak "Bad function number: $id"
        if $id !~ /\A[0-9]+\z/xms || $id >= @functions;
    croak "Bad status: $status" if $status !~ /\A[0-9]+\z/xms;
    my ( $name, $integers ) = @{ $functions[$id] };
    my @args = $args eq '-' ? () : map { value_of($_) } split /,/xms, $args;
    $args[$_] = int $args[$_] for @{$integers};
    $report->{rows}++;
    $report->{seen}{"$name/$type"}++;
    my @got;
    my $ok = eval { @got = result_of( $calls{"$name/$type"}, \@args, $type ); 1; };

    if ( !$ok ) {
        difference( $report, "$label $name $type: $@" );
        return;
    }
    my @want = ( $status, $field, $bits );
    if ( join( qq{\t}, @got ) ne join( qq{\t}, @want ) ) {
        difference( $report, "$label $name $type: status/field/bits [@got], native [@want]" );
    }
    return;
}

sub replay {
    my ($path) = @_;
    my $report = { rows => 0, failures => 0, differences => [], seen => {}, end => undef };
    ## no critic (InputOutput::RequireBriefOpen) -- Stream every native result without buffering.
    open my $stream, '<', $path or croak "RICEMATH_STEAM_RESULTS $path: $!";
    while ( my $line = <$stream> ) {
        chomp $line;
        next                     if $line eq q{};
        croak 'Record after END' if defined $report->{end};
        if ( $line =~ /\AEND\x20([0-9]+)\z/xms ) {
            $report->{end} = 0 + $1;
        }
        elsif ( $line =~ /\AR\t/xms ) {
            check_row( $report, $line );
        }
        else {
            croak "Bad replay line: $line";
        }
    }
    close $stream or croak "RICEMATH_STEAM_RESULTS $path: $!";
    croak 'Missing END in RICEMATH_STEAM_RESULTS' if !defined $report->{end};
    return $report;
}

1;

__END__

=head1 NAME

Replay - Replay native fixture records through the public Perl binding

=head1 DESCRIPTION

Reads C<R> and C<END> records from the native fixture result generator.
Checks exact result bits, status codes and error field names, and retains
the first ten differences with the total row and difference counts.

=cut
