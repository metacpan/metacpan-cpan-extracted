package Replay;
use 5.020;
use strict;
use warnings;
use Carp                      qw(croak);
use Scalar::Util              qw(blessed);
use autodie                   qw(open close);
use Math::RiceMath::Stability ();

# Native FUNCTION_NAMES order. Every current argument is floating point,
# including the stepped-column mode ratios; integer positions are empty.
my @names = qw(
    euler_load stepped_column_factor euler_load_foundation euler_stress euler_slenderness
    secant_max_stress secant_yield_stress secant_max_stress_unequal secant_yield_stress_unequal
    k_braced k_sway g_for_k_braced g_for_k_sway stability_functions
    amplification_uniform_load amplification_point_load amplification_end_moments
    amplification_fixed_uniform_end amplification_fixed_uniform_mid amplification_fixed_point_load
    deflection_amplification_uniform_load deflection_amplification_point_load
    deflection_amplification_fixed_uniform_load deflection_amplification_fixed_point_load
    johnson_transition johnson_stress rankine_stress tangent_modulus tangent_modulus_stress
    ltb_moment ltb_length ltb_moment_monosymmetric plate_k_compression plate_k_biaxial
    plate_critical_stress plate_k_compression_clamped plate_k_compression_free_edge
    torsional_load flexural_torsional_symmetric flexural_torsional_load
);
my %functions = map {
    $_ => {
        f64      => Math::RiceMath::Stability->can($_),
        f32      => Math::RiceMath::Stability->can("${_}_f32"),
        integers => [],
    }
} @names;

sub function_names { return @names; }

sub decode_values {
    my ($text) = @_;
    return [] if $text eq '-';
    my @words = split /,/xms, $text, -1;
    my @values;
    for my $word (@words) {
        croak "invalid transport bits: $text" if $word !~ /\A[0-9a-f]{16}\z/xms;
        my $integer = unpack 'Q>', pack 'H*', $word;
        push @values, unpack 'd<', pack 'Q<', $integer;
    }
    return \@values;
}

sub encode_values {
    my ( $precision, @values ) = @_;
    return '-' if !@values;

    # The emitter widens f32 results to f64 before writing their transport bits.
    if ( $precision eq 'f32' ) {
        @values = map { unpack 'f<', pack 'L<', unpack 'L<', pack 'f<', $_ } @values;
    }
    return join q{,}, map { sprintf '%016x', unpack 'Q<', pack 'd<', $_ } @values;
}

sub decode_line {
    my ($line)  = @_;
    my @columns = split /\t/xms, $line, -1;
    croak 'expected eight R columns' if @columns != 8;
    my ( $tag, $precision, $id, $label, $args, $results, $status, $field ) = @columns;
    croak 'expected R tag'                if $tag ne 'R';
    croak "unknown precision: $precision" if $precision !~ /\Af(?:32|64)\z/xms;
    croak "invalid function ID: $id"      if $id        !~ /\A[0-9]+\z/xms || $id >= @names;
    croak "invalid status: $status"       if $status    !~ /\A[0-9]+\z/xms || $status == 100;
    decode_values($results);
    return {
        precision => $precision,
        name      => $names[$id],
        label     => $label,
        args      => decode_values($args),
        results   => $results,
        status    => 0 + $status,
        field     => $field,
    };
}

sub load_rows {
    my $filename = $ENV{RICEMATH_STABILITY_RESULTS};
    croak 'RICEMATH_STABILITY_RESULTS must name the native fixture_results.tsv'
        if !defined $filename || !length $filename;
    open my $input, '<', $filename;
    my @lines = <$input>;
    close $input;
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        croak 'data after END' if defined $end;
        if ( $line =~ /\AEND[ ]/xms ) {
            if ( $line =~ /\AEND[ ]([0-9]+)\z/xms ) {
                $end = 0 + $1;
            }
            else {
                croak "invalid END: $line";
            }
        }
        else {
            push @rows, decode_line($line);
        }
    }
    croak 'missing END count' if !defined $end;
    return ( \@rows, $end );
}

sub compare_case {
    my ($row)    = @_;
    my $entry    = $functions{ $row->{name} };
    my $function = $entry->{ $row->{precision} };
    croak "missing public function: $row->{name}" if !$function;
    my @args = @{ $row->{args} };
    for my $position ( @{ $entry->{integers} } ) {
        $args[$position] = int $args[$position];
    }
    my ( $actual, $status, $field ) = ( '-', 0, '-' );
    my ( $value, $error );
    eval { $value = $function->(@args); 1 } or $error = $@;
    if ( defined $error ) {
        croak $error if !blessed($error) || !$error->isa('Math::RiceMath::Stability::Error');
        $status = $error->status;
        $field  = $error->field || '-';
    }
    else {
        my @values = ref $value eq 'HASH' ? @{$value}{qw(k m)} : ($value);
        $actual = encode_values( $row->{precision}, @values );
    }
    return if $actual eq $row->{results} && $status == $row->{status} && $field eq $row->{field};
    return "$row->{precision} $row->{name} $row->{label}: "
        . "expected $row->{results}/$row->{status}/$row->{field}, got $actual/$status/$field";
}

1;
__END__
=head1 NAME

Replay - Native fixture transport and public Perl binding comparisons

=head1 DESCRIPTION

C<load_rows> reads C<RICEMATH_STABILITY_RESULTS>, validates R records and
requires a final END count. C<function_names> lists the native function order.
C<decode_line>, C<decode_values> and C<encode_values> handle transport bits.
C<compare_case> calls the public sub and returns a diagnostic on a difference
in result bits, status or error field. Unexpected exceptions are rethrown.

=cut
